import SnapXCore
import AppKit
import Carbon.HIToolbox
import Foundation
import QuartzCore

@MainActor
final class SelectionOverlayWindowController: NSWindowController {
    let screen: NSScreen

    convenience init(
        screen: NSScreen,
        mode: CaptureSelectionMode,
        hotKeyHint: String,
        frozenImage: CGImage?,
        frozenWindowInfo: [[String: Any]]?,
        desktopTopEdge: CGFloat? = nil,
        isEdgeSnappingEnabled: Bool = false,
        edgeSnappingRange: CGFloat = CGFloat(EdgeSnapRange.defaultValue),
        captureHandler: @escaping (ScreenshotCaptureRequest) -> Void,
        cancelHandler: @escaping () -> Void
    ) {
        self.init(
            screen: screen,
            mode: mode,
            hotKeyHint: hotKeyHint,
            frozenImage: frozenImage,
            frozenWindows: frozenWindowInfo?.compactMap(WindowCaptureInfoSnapshot.init(windowInfo:)),
            desktopTopEdge: desktopTopEdge,
            isEdgeSnappingEnabled: isEdgeSnappingEnabled,
            edgeSnappingRange: edgeSnappingRange,
            captureHandler: captureHandler,
            cancelHandler: cancelHandler
        )
    }

    init(
        screen: NSScreen,
        mode: CaptureSelectionMode,
        hotKeyHint: String,
        frozenImage: CGImage?,
        frozenWindows: [WindowCaptureInfoSnapshot]?,
        desktopTopEdge: CGFloat? = nil,
        isEdgeSnappingEnabled: Bool = false,
        edgeSnappingRange: CGFloat = CGFloat(EdgeSnapRange.defaultValue),
        isOpticalLoupeEnabled: Bool = true,
        captureHandler: @escaping (ScreenshotCaptureRequest) -> Void,
        cancelHandler: @escaping () -> Void
    ) {
        self.screen = screen

        let hasFrozenBackdrop = frozenImage != nil
        let window = SelectionOverlayWindow(
            contentRect: screen.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false,
            screen: screen
        )

        window.backgroundColor = hasFrozenBackdrop ? .black : .clear
        window.isOpaque = hasFrozenBackdrop
        window.hasShadow = false
        window.ignoresMouseEvents = false
        window.acceptsMouseMovedEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.isReleasedWhenClosed = false
        window.setFrame(screen.frame, display: false)

        let contentView = SelectionOverlayCanvasView(
            frame: CGRect(origin: .zero, size: screen.frame.size),
            screen: screen,
            mode: mode,
            hotKeyHint: hotKeyHint,
            frozenImage: frozenImage,
            frozenWindows: frozenWindows,
            desktopTopEdge: desktopTopEdge,
            isEdgeSnappingEnabled: isEdgeSnappingEnabled,
            edgeSnappingRange: edgeSnappingRange,
            isOpticalLoupeEnabled: isOpticalLoupeEnabled,
            captureHandler: captureHandler,
            cancelHandler: cancelHandler
        )
        window.contentView = contentView

        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func freeze(_ image: CGImage) {
        window?.isOpaque = true
        window?.backgroundColor = .black
        (window?.contentView as? SelectionOverlayCanvasView)?.freeze(image)
    }

    override func close() {
        (window?.contentView as? SelectionOverlayCanvasView)?.tearDown()
        super.close()
    }

    func takeWindowForTransition() -> NSWindow? {
        (window?.contentView as? SelectionOverlayCanvasView)?.stopEdgeAnalysis()
        let retainedWindow = window
        window = nil
        return retainedWindow
    }
}

private final class SelectionOverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class SelectionOverlayCanvasView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private let dragActivationDistance: CGFloat = 4
    private let screen: NSScreen
    private let mode: CaptureSelectionMode
    private let isEdgeSnappingEnabled: Bool
    private let edgeSnappingRange: CGFloat
    private let edgeAnalysis = EdgeSnapAnalysis()
    private let displayBounds: CGRect
    private let targetResolver: WindowTargetResolver
    private let chromeController: SelectionChromeLayerController
    private let backdropView: PassthroughImageView
    private let loupeView = OpticalLoupeView(frame: .zero)
    private let captureHandler: (ScreenshotCaptureRequest) -> Void
    private let cancelHandler: () -> Void
    private let pointerState: () -> (location: CGPoint, buttons: Int)
    private var hasFinished = false

    private var bypassSnapping = false
    private var isSpaceHeld = false
    private var translation: (CGRect, CGPoint)?
    private var pressTarget: HighlightedCaptureTarget?
    private var pointerPoint: CGPoint?
    private var startingAnchor: SnapAnchor?
    private var confirmedSnapResult: EdgeSnapResult?
    private var frozenImage: CGImage?
    private var trackingArea: NSTrackingArea?
    private var dragStartPoint: CGPoint?
    private var dragCurrentPoint: CGPoint?
    private var isAreaSelectionActive = false
    private var highlightedTarget: HighlightedCaptureTarget?
    private var isPointerInsideScreen = false
    private var liveAnalysisStarted = false

    private var usesAreaSelection: Bool {
        mode == .framed || mode == .ocr
    }

    init(
        frame frameRect: CGRect,
        screen: NSScreen,
        mode: CaptureSelectionMode,
        hotKeyHint: String,
        frozenImage: CGImage?,
        frozenWindows: [WindowCaptureInfoSnapshot]?,
        desktopTopEdge: CGFloat? = nil,
        isEdgeSnappingEnabled: Bool = false,
        edgeSnappingRange: CGFloat = CGFloat(EdgeSnapRange.defaultValue),
        isOpticalLoupeEnabled: Bool = true,
        pointerState: @escaping () -> (location: CGPoint, buttons: Int) = {
            (NSEvent.mouseLocation, NSEvent.pressedMouseButtons)
        },
        captureHandler: @escaping (ScreenshotCaptureRequest) -> Void,
        cancelHandler: @escaping () -> Void
    ) {
        self.screen = screen
        self.mode = mode
        self.pointerState = pointerState
        self.isEdgeSnappingEnabled = isEdgeSnappingEnabled && (mode == .framed || mode == .ocr)
        self.edgeSnappingRange = CGFloat(EdgeSnapRange.normalized(Double(edgeSnappingRange)))
        self.frozenImage = frozenImage
        self.captureHandler = captureHandler
        self.cancelHandler = cancelHandler
        self.loupeView.isEnabled = isOpticalLoupeEnabled && (mode == .framed || mode == .ocr)
        let displayBounds = CGDisplayBounds(screen.displayID)
        self.displayBounds = displayBounds

        let resolvedTopEdge = desktopTopEdge ?? ScreenGeometry.desktopTopEdge() ?? screen.frame.maxY
        self.targetResolver = WindowTargetResolver(
            screen: screen,
            displayBounds: displayBounds,
            desktopTopEdge: resolvedTopEdge,
            frozenWindows: frozenWindows
        )
        self.chromeController = SelectionChromeLayerController(
            size: frameRect.size,
            mode: mode,
            hotKeyHint: hotKeyHint,
            canSample: frozenImage != nil && isOpticalLoupeEnabled
        )

        let backdrop = PassthroughImageView(frame: CGRect(origin: .zero, size: frameRect.size))
        backdrop.autoresizingMask = [.width, .height]
        backdrop.imageScaling = .scaleAxesIndependently
        backdrop.imageAlignment = .alignCenter
        if let frozenImage {
            backdrop.image = NSImage(cgImage: frozenImage, size: frameRect.size)
            backdrop.isHidden = false
        } else {
            backdrop.isHidden = true
        }
        self.backdropView = backdrop

        super.init(frame: frameRect)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(mode.instructionTitle)
        backdropView.setAccessibilityElement(false)
        addSubview(backdropView)
        // A separate action keeps the meter and loupe accessible as siblings.
        let confirmation = ConfirmationButton(frame: bounds)
        confirmation.autoresizingMask = [.width, .height]
        confirmation.setAccessibilityElement(true)
        confirmation.setAccessibilityRole(.button)
        confirmation.setAccessibilityHelp("按回车确认当前高亮目标，按 Esc 取消")
        addSubview(confirmation)
        chromeController.attach(to: self)
        loupeView.layer?.zPosition = 2
        addSubview(loupeView)

        edgeAnalysis.onUpdate = { [weak self] in
            self?.updateStartingAnchor()
            self?.updateChrome()
        }

        updateChrome()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func stopEdgeAnalysis() {
        liveAnalysisStarted = false
        edgeAnalysis.stop()
    }

    func tearDown() {
        hasFinished = true
        stopEdgeAnalysis()
        frozenImage = nil
        loupeView.clearSample()
        targetResolver.reset()
        backdropView.image = nil
    }

    func freeze(_ image: CGImage) {
        hasFinished = true
        stopEdgeAnalysis()
        frozenImage = image
        backdropView.image = NSImage(cgImage: image, size: bounds.size)
        backdropView.isHidden = false
        updateChrome()
    }

    override func layout() {
        super.layout()
        updateChrome()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        chromeController.invalidate()
        updateChrome()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        chromeController.invalidate()
        updateChrome()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        if window == nil {
            stopEdgeAnalysis()
            loupeView.clearSample()
            return
        } else if isEdgeSnappingEnabled {
            if let image = frozenImage {
                edgeAnalysis.start(size: bounds.size, continuous: false, image: { image })
            } else if screen.frame.contains(NSEvent.mouseLocation) {
                startLiveEdgeAnalysis()
            }
        }
        refreshHoverState()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseDown(with event: NSEvent) {
        guard !hasFinished else { return }
        let point = clampedPoint(for: event)
        switch mode {
        case .framed, .ocr:
            isPointerInsideScreen = true
            startLiveEdgeAnalysis()
            confirmedSnapResult = nil
            bypassSnapping = event.modifierFlags.contains(.option)
            translation = nil
            dragStartPoint = point
            dragCurrentPoint = point
            pointerPoint = point
            startingAnchor = nil
            updateStartingAnchor()
            isAreaSelectionActive = false
            updateHighlightedTarget(at: point, forceRedraw: true)
            pressTarget = highlightedTarget

        case .display:
            dragStartPoint = point
            isPointerInsideScreen = true
            updateChrome()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard usesAreaSelection, let start = dragStartPoint else { return }
        let point = clampedPoint(for: event)
        let nextBypass = event.modifierFlags.contains(.option)
        // Analysis, frame, appearance and modifier changes refresh the chrome separately.
        // Never merge a space-drag transition or a change of snapping policy.
        if isAreaSelectionActive, !isSpaceHeld, translation == nil,
           dragCurrentPoint == point, pointerPoint == point, nextBypass == bypassSnapping {
            return
        }
        pointerPoint = point
        bypassSnapping = nextBypass

        // Hold Space while dragging to translate the selection rectangle (native macOS ⌘⇧4 & Snipaste muscle memory).
        if isAreaSelectionActive, isSpaceHeld, let current = dragCurrentPoint {
            if translation == nil, let rect = snapResult?.rect { translation = (rect, current) }
            if let (rect, anchor) = translation {
                let moved = ImageGeometry.translate(rect, delta: CGSize(width: point.x - anchor.x, height: point.y - anchor.y), within: bounds)
                startingAnchor = nil
                let forwardX = start.x <= current.x, forwardY = start.y <= current.y
                dragStartPoint = CGPoint(x: forwardX ? moved.minX : moved.maxX, y: forwardY ? moved.minY : moved.maxY)
                dragCurrentPoint = CGPoint(x: forwardX ? moved.maxX : moved.minX, y: forwardY ? moved.maxY : moved.minY)
                updateChrome()
                return
            }
        }
        translation = nil
        dragCurrentPoint = point
        if !isAreaSelectionActive,
           hypot(point.x - start.x, point.y - start.y) >= dragActivationDistance {
            isAreaSelectionActive = true
        }
        updateChrome()
    }

    override func mouseMoved(with event: NSEvent) {
        guard !hasFinished else { return }
        // Enter can arrive during another screen's drag, before it is safe to
        // change the key window. Retry on the first ordinary move after release.
        if window?.isKeyWindow == false { focusPointerScreen() }
        let nextBypass = event.modifierFlags.contains(.option)
        let bypassChanged = bypassSnapping != nextBypass
        bypassSnapping = nextBypass
        let point = clampedPoint(for: event)
        pointerPoint = point

        switch mode {
        case .framed, .ocr:
            let entered = !isPointerInsideScreen
            if entered {
                isPointerInsideScreen = true
                startLiveEdgeAnalysis()
            }
            updateHighlightedTarget(at: point, forceRedraw: entered || bypassChanged)

        case .display:
            if !isPointerInsideScreen {
                isPointerInsideScreen = true
                updateChrome()
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard !hasFinished, dragStartPoint != nil else { return }
        let point = clampedPoint(for: event)

        switch mode {
        case .framed, .ocr:
            bypassSnapping = event.modifierFlags.contains(.option)
            if !isSpaceHeld && translation == nil {
                dragCurrentPoint = point
            }
            let shouldTreatAsAreaSelection: Bool
            if let dragStartPoint {
                shouldTreatAsAreaSelection = isAreaSelectionActive
                    || hypot(point.x - dragStartPoint.x, point.y - dragStartPoint.y) >= dragActivationDistance
            } else {
                shouldTreatAsAreaSelection = isAreaSelectionActive
            }

            if shouldTreatAsAreaSelection, !isAreaSelectionActive {
                isAreaSelectionActive = true
            }

            let resolvedSnap = snapResult
            let rect = resolvedSnap?.rect

            defer {
                dragStartPoint = nil
                pressTarget = nil
                if !isPointerInsideScreen && liveAnalysisStarted { stopEdgeAnalysis() }
                dragCurrentPoint = nil
                isAreaSelectionActive = false
                isSpaceHeld = false
                translation = nil
                startingAnchor = nil
                loupeView.isHidden = true
                updateChrome()
            }

            if shouldTreatAsAreaSelection {
                guard let rect, rect.width >= 8, rect.height >= 8 else {
                    NSSound.beep()
                    return
                }
                confirmAreaSelection(rect, edges: resolvedSnap?.edges ?? [])
                return
            }

            targetResolver.invalidateLiveTargets()
            updateHighlightedTarget(at: point)
            guard let highlightedTarget, highlightedTarget == pressTarget else {
                NSSound.beep()
                return
            }
            submit(highlightedTarget.captureRequest)

        case .display:
            dragStartPoint = nil
            guard bounds.contains(event.locationInWindow) else {
                refreshHoverState()
                return
            }
            isPointerInsideScreen = true
            guard let request = displayRequest else {
                cancelHandler()
                return
            }
            submit(request)
        }
    }

    override func flagsChanged(with event: NSEvent) {
        let nextBypass = event.modifierFlags.contains(.option)
        guard nextBypass != bypassSnapping else { return }
        bypassSnapping = nextBypass
        updateChrome()
    }

    static func isSampleKey(_ code: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        code == UInt16(kVK_ANSI_C) && shortcutModifiers(modifiers).subtracting(.shift).isEmpty
    }

    private nonisolated static func shortcutModifiers(_ flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        flags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad])
    }

    nonisolated static func isCancellationKey(_ code: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        code == UInt16(kVK_Escape) && shortcutModifiers(modifiers).isEmpty
    }

    static func isConfirmationKey(_ code: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        (code == UInt16(kVK_Return) || code == UInt16(kVK_ANSI_KeypadEnter)) && shortcutModifiers(modifiers).isEmpty
    }

    private func focusPointerScreen() {
        guard let window = window as? SelectionOverlayWindow, window.isVisible,
              !window.isKeyWindow,
              NSApp.keyWindow == nil || NSApp.keyWindow is SelectionOverlayWindow else { return }
        let pointer = pointerState()
        guard pointer.buttons == 0, screen.frame.contains(pointer.location) else { return }
        window.makeKey()
        window.makeFirstResponder(self)
    }

    // The key window and tracking areas can both lag a fast display crossing.
    // Recheck the physical pointer without ever forwarding a key to another screen.
    private var activePointer: (point: CGPoint, buttons: Int)? {
        guard !hasFinished, isPointerInsideScreen, screen.displayID != 0, !isHiddenOrHasHiddenAncestor,
              let window, window.isVisible, window.isKeyWindow else { return nil }
        let pointer = pointerState()
        guard screen.frame.contains(pointer.location) else { return nil }
        return (ScreenGeometry.screenLocalFlippedPoint(fromCocoaGlobalPoint: pointer.location, in: screen.frame),
                pointer.buttons)
    }

    private var displayRequest: ScreenshotCaptureRequest? {
        targetResolver.makeScreenSelection(with: CGRect(origin: .zero, size: screen.frame.size)).map {
            .display($0)
        }
    }

    private func confirmationRequest(revalidate: Bool) -> ScreenshotCaptureRequest? {
        guard dragStartPoint == nil, !isSpaceHeld, let pointer = activePointer, pointer.buttons == 0 else { return nil }
        if mode == .display { return displayRequest }
        guard let highlightedTarget, highlightedTargetRect != nil else { return nil }
        if revalidate {
            // A live window may have moved or vanished since the last mouse event.
            // Refresh the highlight, but require a new press to accept a different target.
            targetResolver.invalidateLiveTargets()
            updateHighlightedTarget(at: pointer.point)
            guard highlightedTarget == self.highlightedTarget else { return nil }
        }
        return highlightedTarget.highlightRect.contains(pointer.point) ? highlightedTarget.captureRequest : nil
    }

    private func confirmHighlightedTarget() -> Bool {
        guard let request = confirmationRequest(revalidate: true) else { return false }
        submit(request)
        return true
    }

    private func submit(_ request: ScreenshotCaptureRequest) {
        hasFinished = true
        loupeView.clearSample()
        captureHandler(request)
    }

    private final class ConfirmationButton: NSView {
        private var canvas: SelectionOverlayCanvasView? { superview as? SelectionOverlayCanvasView }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func accessibilityLabel() -> String? {
            guard let canvas else { return nil }
            if canvas.mode == .display { return "截取整个屏幕，\(canvas.screen.localizedName)" }
            guard let target = canvas.highlightedTarget else { return "暂无高亮目标" }
            return canvas.mode == .ocr ? "提字与扫码，\(target.displayName)" : "截取，\(target.displayName)"
        }

        override func accessibilityFrame() -> NSRect {
            guard let canvas, let window = canvas.window else { return .zero }
            return window.convertToScreen(canvas.convert(canvas.highlightedTargetRect ?? canvas.bounds, to: nil))
        }

        override func isAccessibilityEnabled() -> Bool {
            canvas?.confirmationRequest(revalidate: false) != nil
        }

        override func accessibilityPerformPress() -> Bool {
            canvas?.confirmHighlightedTarget() ?? false
        }
    }

    override func keyDown(with event: NSEvent) {
        if Self.isCancellationKey(event.keyCode, modifiers: event.modifierFlags) {
            cancelHandler()
            return
        }
        if Self.isConfirmationKey(event.keyCode, modifiers: event.modifierFlags) {
            if !event.isARepeat { _ = confirmHighlightedTarget() }
            return
        }
        if event.keyCode == UInt16(kVK_Space), Self.shortcutModifiers(event.modifierFlags).isEmpty {
            isSpaceHeld = true
            return
        }
        if Self.isSampleKey(event.keyCode, modifiers: event.modifierFlags), !event.isARepeat,
           activePointer != nil, !loupeView.isHidden,
           let sample = loupeView.currentSample {
            let useP3 = event.modifierFlags.contains(.shift)
            let copied = useP3 ? sample.displayP3CSSString : sample.hexString
            guard PasteboardHelper.copyText(copied) else { NSSound.beep(); return }
            cancelHandler()
            FloatingToastHUD.shared.show(message: "已复制色值 \(copied)", symbol: "eyedropper.halffull")
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Space), isSpaceHeld {
            isSpaceHeld = false
            if Self.shortcutModifiers(event.modifierFlags).isEmpty { return }
        }
        super.keyUp(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        cancelHandler()
    }

    override func mouseEntered(with event: NSEvent) {
        guard !hasFinished else { return }
        focusPointerScreen()
        isPointerInsideScreen = true
        startLiveEdgeAnalysis()
        let point = clampedPoint(for: event)
        pointerPoint = point
        switch mode {
        case .framed, .ocr:
            updateHighlightedTarget(at: point, forceRedraw: true)
        case .display:
            updateChrome()
        }
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInsideScreen = false
        if dragStartPoint == nil { isSpaceHeld = false }
        if liveAnalysisStarted && dragStartPoint == nil { stopEdgeAnalysis() }
        loupeView.isHidden = true
        loupeView.resetHysteresis()
        if usesAreaSelection {
            highlightedTarget = nil
            NSCursor.arrow.set()
        }
        updateChrome()
    }

    var snapResult: EdgeSnapResult? {
        if let confirmedSnapResult { return confirmedSnapResult }
        guard let raw = rawAreaSelectionRect else { return nil }
        guard translation == nil, isEdgeSnappingEnabled, let map = edgeAnalysis.map,
              let start = dragStartPoint, let end = dragCurrentPoint else {
            return EdgeSnapResult(rect: raw, edges: [])
        }
        return EdgeSnapper.snap(
            from: start,
            to: end,
            map: map,
            anchor: startingAnchor,
            bypass: bypassSnapping,
            tolerance: edgeSnappingRange
        )
    }

    var anchorPreviewPoint: CGPoint? {
        resolveAnchorPreviewPoint(using: snapResult)
    }

    private var rawAreaSelectionRect: CGRect? {
        guard isAreaSelectionActive, let dragStartPoint, let dragCurrentPoint else { return nil }
        return CGRect(
            x: min(dragStartPoint.x, dragCurrentPoint.x),
            y: min(dragStartPoint.y, dragCurrentPoint.y),
            width: abs(dragCurrentPoint.x - dragStartPoint.x),
            height: abs(dragCurrentPoint.y - dragStartPoint.y)
        ).integral
    }

    private var highlightedTargetRect: CGRect? {
        guard let highlightedTarget else { return nil }
        let clipped = highlightedTarget.highlightRect.intersection(bounds)
        guard !clipped.isNull, !clipped.isEmpty else { return nil }
        return clipped.integral
    }

    private func updateChrome() {
        let activeSnapResult = usesAreaSelection ? snapResult : nil
        let previewPoint = confirmedSnapResult == nil ? resolveAnchorPreviewPoint(using: activeSnapResult) : nil
        chromeController.render(
            in: bounds,
            appearance: effectiveAppearance,
            activeSnapResult: activeSnapResult,
            highlightedTarget: highlightedTarget,
            highlightedTargetRect: highlightedTargetRect,
            isPointerInsideScreen: isPointerInsideScreen,
            snappingHint: snappingHint(for: activeSnapResult),
            anchorPreviewPoint: previewPoint,
            bitmap: frozenImage.map { CGSize(width: $0.width, height: $0.height) }
        )
        updateLoupe()
    }

    private func updateLoupe() {
        if !hasFinished, isPointerInsideScreen, usesAreaSelection, confirmedSnapResult == nil, let pt = pointerPoint {
            loupeView.update(at: pt, in: bounds, frozenImage: frozenImage)
        } else {
            loupeView.clearSample()
        }
        chromeController.positionReadouts(avoiding: loupeView.isHidden ? nil : loupeView.frame)
    }

    private func startLiveEdgeAnalysis() {
        guard isEdgeSnappingEnabled, frozenImage == nil, !liveAnalysisStarted, let window else { return }
        let displayID = screen.displayID
        guard displayID != 0 else { return }
        let windowID = CGWindowID(window.windowNumber)
        liveAnalysisStarted = true
        edgeAnalysis.start(size: bounds.size, continuous: true) {
            await ScreenCaptureBridge.captureDisplayBelowWindow(displayID, belowWindowID: windowID)
        }
    }

    private func updateStartingAnchor() {
        guard translation == nil, isEdgeSnappingEnabled, let point = dragStartPoint, let map = edgeAnalysis.map else { return }
        let candidate = EdgeSnapper.anchor(at: point, in: map, tolerance: edgeSnappingRange)
        if startingAnchor == nil {
            startingAnchor = candidate
        } else {
            if startingAnchor?.vertical == nil { startingAnchor?.vertical = candidate.vertical }
            if startingAnchor?.horizontal == nil { startingAnchor?.horizontal = candidate.horizontal }
        }
    }

    private func resolveAnchorPreviewPoint(using activeSnapResult: EdgeSnapResult?) -> CGPoint? {
        guard isEdgeSnappingEnabled, !bypassSnapping, isPointerInsideScreen else { return nil }
        if let result = activeSnapResult, result.roundedRegion != nil,
           let start = dragStartPoint, let end = dragCurrentPoint {
            return CGPoint(
                x: end.x >= start.x ? result.rect.minX : result.rect.maxX,
                y: end.y >= start.y ? result.rect.minY : result.rect.maxY
            )
        }
        if let startingAnchor, startingAnchor.isSnapped { return startingAnchor.previewPoint }
        guard let point = pointerPoint, let map = edgeAnalysis.map else { return nil }
        let candidate = EdgeSnapper.anchor(at: point, in: map, tolerance: edgeSnappingRange)
        return candidate.isSnapped ? candidate.previewPoint : nil
    }

    private func snappingHint(for activeSnapResult: EdgeSnapResult?) -> String {
        guard isEdgeSnappingEnabled else { return "" }
        if bypassSnapping { return " · 自由框选" }
        if edgeAnalysis.isAnalyzing { return " · 边缘识别中 · ⌥ 自由框选" }
        if edgeAnalysis.map == nil { return " · 暂无可用边缘 · 自由框选" }
        if activeSnapResult?.roundedRegion != nil { return " · 圆角贴合 · ⌥ 自由框选" }
        return " · ⌥ 自由框选"
    }

    private func clampedPoint(for event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
    }

    private func refreshHoverState() {
        let mouseLocation = pointerState().location
        let isInsideCurrentScreen = screen.frame.contains(mouseLocation)

        switch mode {
        case .framed, .ocr:
            let wasInside = isPointerInsideScreen
            isPointerInsideScreen = isInsideCurrentScreen
            if isInsideCurrentScreen {
                let local = ScreenGeometry.screenLocalFlippedPoint(
                    fromCocoaGlobalPoint: mouseLocation,
                    in: screen.frame
                )
                pointerPoint = local
                updateHighlightedTarget(at: local, forceRedraw: !wasInside)
            } else if highlightedTarget != nil || wasInside {
                highlightedTarget = nil
                loupeView.isHidden = true
                updateChrome()
            }

        case .display:
            if isPointerInsideScreen != isInsideCurrentScreen {
                isPointerInsideScreen = isInsideCurrentScreen
                updateChrome()
            }
        }
    }

    private func updateHighlightedTarget(at point: CGPoint, forceRedraw: Bool = false) {
        pointerPoint = point
        let nextTarget = targetResolver.target(at: point, in: bounds)
        let targetChanged = nextTarget != highlightedTarget
        if targetChanged {
            highlightedTarget = nextTarget
        }

        // updateChrome already positions and samples the loupe. Do it once
        // even when the pointer also crosses a window or snapping boundary.
        if forceRedraw || targetChanged ||
            (isEdgeSnappingEnabled && edgeAnalysis.map != nil &&
             resolveAnchorPreviewPoint(using: nil) != chromeController.lastRenderedAnchorPreview) {
            updateChrome()
        } else {
            updateLoupe()
        }
    }

    private func confirmAreaSelection(_ rect: CGRect, edges: [SnapEdge]) {
        guard let displaySelection = targetResolver.makeScreenSelection(with: rect) else {
            cancelHandler()
            return
        }
        confirmedSnapResult = EdgeSnapResult(rect: rect, edges: edges)
        submit(.area(displaySelection))
    }
}
