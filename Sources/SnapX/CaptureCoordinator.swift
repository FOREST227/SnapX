import SnapXCore
import AppKit
import CoreGraphics
import Foundation
import os

enum CaptureTimingMode: String, CaseIterable, Identifiable, Codable {
    case freezeFirst = "freezeFirst"
    case liveSelect = "liveSelect"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .freezeFirst:
            "触发时冻结"
        case .liveSelect:
            "选区确认时冻结"
        }
    }

    var description: String {
        switch self {
        case .freezeFirst:
            "按下快捷键就固定画面，再框选。适合弹窗、菜单等临时内容。"
        case .liveSelect:
            "实时框选，松开鼠标或单击确认后固定画面，再进入编辑。"
        }
    }

    var icon: String {
        switch self {
        case .freezeFirst:
            "snow"
        case .liveSelect:
            "cursorarrow.and.square.on.square.dashed"
        }
    }
}

enum CaptureSelectionMode {
    case framed
    case display
    case ocr

    var instructionTitle: String {
        switch self {
        case .framed:
            "框选截图"
        case .display:
            "移动鼠标选择屏幕"
        case .ocr:
            "静默提字 / 识别二维码"
        }
    }

    func instructionCaption(hotKeyHint: String, canSample: Bool = true) -> String {
        let colorHint = canSample ? " · C 复制色值" : ""
        return switch self {
        case .framed:
            "单击选窗口 · 拖动框选\(colorHint) · Esc 取消"
        case .display:
            "单击选择屏幕 · 右键或 Esc 取消"
        case .ocr:
            "拖动或单击窗口提字\(colorHint) · Esc 取消"
        }
    }
}

struct ScreenSelection: Equatable {
    let displayID: CGDirectDisplayID
    let rect: CGRect
    let scaleFactor: CGFloat
    var logicalSize: CGSize? = nil
}

struct WindowCaptureSelection: Equatable {
    let windowID: CGWindowID
    let bounds: CGRect
    let ownerName: String
    let windowName: String?

    func clipped(to displayBounds: CGRect) -> WindowCaptureSelection? {
        let visible = bounds.intersection(displayBounds)
        guard !visible.isNull, !visible.isEmpty else { return nil }
        return WindowCaptureSelection(windowID: windowID, bounds: visible, ownerName: ownerName, windowName: windowName)
    }

    func screenSelection(displayID: CGDirectDisplayID, displayBounds: CGRect, scaleFactor: CGFloat) -> ScreenSelection? {
        guard let visible = clipped(to: displayBounds) else { return nil }
        return ScreenSelection(
            displayID: displayID,
            rect: visible.bounds.offsetBy(dx: -displayBounds.minX, dy: -displayBounds.minY),
            scaleFactor: scaleFactor, logicalSize: displayBounds.size
        )
    }

    @MainActor
    func preferredSelection(available: Set<CGDirectDisplayID>? = nil) -> ScreenSelection? {
        let screens = NSScreen.screens.filter { $0.displayID != 0 && (available?.contains($0.displayID) ?? true) }
        let candidates = screens.map { ($0.displayID, CGDisplayBounds($0.displayID)) }
        guard let id = ImageGeometry.preferredDisplay(for: bounds, among: candidates),
              let screen = screens.first(where: { $0.displayID == id }) else { return nil }
        return screenSelection(displayID: id, displayBounds: CGDisplayBounds(id), scaleFactor: screen.backingScaleFactor)
    }

    var displayName: String {
        guard let windowName else { return ownerName }

        let trimmedName = windowName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return ownerName }

        return "\(ownerName) • \(trimmedName)"
    }
}

enum ScreenshotCaptureRequest: Equatable {
    case area(ScreenSelection)
    case display(ScreenSelection)
    case window(WindowCaptureSelection)
}

@MainActor
final class CaptureCoordinator {
    var framedHotKeyHint = "⌘⇧S"
    var isEdgeSnappingEnabled = false
    var edgeSnappingRange = CGFloat(EdgeSnapRange.defaultValue)
    var captureTimingMode: CaptureTimingMode = .freezeFirst
    var postCaptureLandingMode: PostCaptureLandingMode = .directAnnotate
    var quickAccessDismissDuration: QuickAccessDismissDuration = .fiveSeconds
    var isOpticalLoupeEnabled = true

    private let history: ScreenshotHistory
    private let pinnedWindowManager: PinnedWindowManager
    private var overlayWindowControllers: [SelectionOverlayWindowController] = []
    private var screenshotEditorWindowController: ScreenshotEditorWindowController?
    private var quickAccessController: QuickAccessOverlayWindowController?
    private var restoreTextWindow: (@MainActor () -> Void)?
    private var activeSelectionMode: CaptureSelectionMode = .framed
    private var cursorIsPushed = false
    private var frozenScreenImages: [CGDirectDisplayID: CGImage] = [:]
    private var activeCaptureTimingMode: CaptureTimingMode?
    private let captureLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.wuqicheng.SnapX",
        category: "CaptureTiming"
    )
    private var session = CaptureSession()
    private var work: Task<Void, Never>?
    private var silentOCR: Task<Void, Never>?
    private var escapeMonitor: Any?
    private var globalEscape: Any?
    private var screenObserver: NSObjectProtocol?
    private var activeLanding: PostCaptureLandingMode = .directAnnotate
    private struct ScreenSignature: Equatable {
        let frame: CGRect
        let scale: CGFloat
        @MainActor init(_ screen: NSScreen) {
            frame = screen.frame
            scale = screen.backingScaleFactor
        }
    }
    private var activeScreens: [CGDirectDisplayID: ScreenSignature] = [:]
    private let captureDisplayImage: @MainActor (CGDirectDisplayID) async -> CGImage?
    private let captureBelowWindow: @MainActor (CGDirectDisplayID, CGWindowID) async -> CGImage?

    init(
        pinnedWindowManager: PinnedWindowManager? = nil,
        history: ScreenshotHistory = .sessionOnly(),
        captureDisplayImage: (@MainActor (CGDirectDisplayID) async -> CGImage?)? = nil,
        captureBelowWindow: (@MainActor (CGDirectDisplayID, CGWindowID) async -> CGImage?)? = nil
    ) {
        self.history = history
        self.pinnedWindowManager = pinnedWindowManager ?? PinnedWindowManager()
        self.captureDisplayImage = captureDisplayImage ?? { await ScreenCaptureBridge.captureDisplay($0) }
        self.captureBelowWindow = captureBelowWindow ?? { displayID, windowID in
            await ScreenCaptureBridge.captureDisplayBelowWindow(displayID, belowWindowID: windowID)
        }
    }

    func prepareCapture(displayIDs: [CGDirectDisplayID]) async -> Bool {
        activeCaptureTimingMode = captureTimingMode
        frozenScreenImages = [:]
        if activeCaptureTimingMode == .freezeFirst {
            return await freezeDisplays(displayIDs)
        }
        return true
    }

    private func acquire(_ id: CGDirectDisplayID, excluding window: CGWindowID?) async -> CGImage? {
        if let window { return await captureBelowWindow(id, window) }
        return await captureDisplayImage(id)
    }

    func freezeDisplays(_ displayIDs: [CGDirectDisplayID], belowWindows: [CGDirectDisplayID: CGWindowID] = [:]) async -> Bool {
        guard !Task.isCancelled, let first = displayIDs.first, first != 0 else { return false }
        let token = session.id
        // Keep one acquisition on the calling task. Both backends suspend
        // asynchronously, so a pair still captures concurrently.
        if displayIDs.count == 1 {
            guard let frame = await acquire(first, excluding: belowWindows[first]),
                  !Task.isCancelled, session.id == token else { return false }
            frozenScreenImages = [first: frame]
            return true
        }
        if displayIDs.count == 2 {
            let second = displayIDs[1]
            guard second != 0, second != first else { return false }
            async let other = acquire(second, excluding: belowWindows[second])
            guard let a = await acquire(first, excluding: belowWindows[first]),
                  let b = await other, !Task.isCancelled, session.id == token else { return false }
            frozenScreenImages = [first: a, second: b]
            return true
        }
        guard !displayIDs.contains(0), Set(displayIDs).count == displayIDs.count else { return false }
        let frames = await withTaskGroup(of: (CGDirectDisplayID, CGImage?).self) { group in
            for id in displayIDs {
                group.addTask { [captureDisplayImage, captureBelowWindow] in
                    if let window = belowWindows[id] { return (id, await captureBelowWindow(id, window)) }
                    return (id, await captureDisplayImage(id))
                }
            }
            var result = [CGDirectDisplayID: CGImage]()
            for await (id, frame) in group {
                guard let frame else { group.cancelAll(); continue }
                result[id] = frame
            }
            return result
        }
        guard !Task.isCancelled, session.id == token, frames.count == displayIDs.count else { return false }
        frozenScreenImages = frames
        return true
    }

    func imageForCapture(request: ScreenshotCaptureRequest) async -> NSImage? {
        guard activeCaptureTimingMode != nil else { return nil }
        if activeCaptureTimingMode == .liveSelect && frozenScreenImages.isEmpty {
            // The confirmation frame is the sole source for the crop, backdrop and later recrops.
            let displayIDs: [CGDirectDisplayID]
            switch request {
            case let .area(selection), let .display(selection):
                displayIDs = [selection.displayID]
            case let .window(selection):
                guard let target = selection.preferredSelection() else { return nil }
                displayIDs = [target.displayID]
            }
            let belowWindows = Dictionary(uniqueKeysWithValues: overlayWindowControllers.compactMap { controller -> (CGDirectDisplayID, CGWindowID)? in
                guard let window = controller.window else { return nil }
                return (controller.screen.displayID, CGWindowID(window.windowNumber))
            })
            guard await freezeDisplays(displayIDs, belowWindows: belowWindows) else { return nil }
        }
        return ScreenshotCapturer.cropFromFrozen(request: request, frozenImages: frozenScreenImages)
    }

    private lazy var captureSound: NSSound? = {
        guard let url = Bundle.main.url(forResource: "capture", withExtension: "wav") else { return nil }
        return NSSound(contentsOf: url, byReference: true)
    }()
    private lazy var selectCaptureSound: NSSound? = {
        guard let url = Bundle.main.url(forResource: "select_capture", withExtension: "wav") else { return nil }
        return NSSound(contentsOf: url, byReference: true)
    }()

    func beginFramedSelectionMode() {
        beginSelectionMode(for: .framed)
    }

    func beginDisplaySelectionMode() {
        beginSelectionMode(for: .display)
    }

    func beginOCRSelectionMode() {
        beginSelectionMode(for: .ocr)
    }

    /// Opens the editor on an arbitrary image (e.g. "再标注" from a pinned window or Quick Access card).
    func presentEditorForExistingImage(_ image: NSImage, sourceRect: CGRect? = nil, onFinish: ((Bool) -> Void)? = nil) {
        presentCapturedImage(image, sourceRect: sourceRect, cropInfo: nil, existingWindow: nil, onFinish: onFinish)
    }

    private func dismissTransientOverlaysBeforeCapture() {
        // A rapid recapture can replace an editor before the original OCR panel has returned.
        if restoreTextWindow == nil { restoreTextWindow = RecognizedTextPresenter.suspendForCapture() }
        pinnedWindowManager.setCaptureActive(true)
        if let qa = quickAccessController {
            quickAccessController = nil
            qa.dismissImmediately()
        }
        FloatingToastHUD.shared.hideImmediately()
        if let editor = screenshotEditorWindowController {
            screenshotEditorWindowController = nil
            editor.close()
        }
        CATransaction.flush()
    }

    private func beginSelectionMode(for mode: CaptureSelectionMode) {
        guard let ticket = session.start() else { return }
        activeLanding = postCaptureLandingMode
        silentOCR?.cancel()
        OutputCoordinator.shared.invalidate()
        let started = CACurrentMediaTime()
        // Synchronously clear any transient SnapX HUDs so rapid ⌘⇧S never captures SnapX's own UI.
        dismissTransientOverlaysBeforeCapture()
        globalEscape = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard SelectionOverlayCanvasView.isCancellationKey(event.keyCode, modifiers: event.modifierFlags) else { return }
            Task { @MainActor in
                guard self?.session.id == ticket else { return }
                self?.cancelSelectionMode()
            }
        }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard SelectionOverlayCanvasView.isCancellationKey(event.keyCode, modifiers: event.modifierFlags),
                  self?.session.id == ticket else { return event }
            self?.cancelSelectionMode()
            return nil
        }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard self?.session.id == ticket else { return }
                self?.cancelSelectionMode()
            }
        }
        work = Task { [weak self] in
            await self?.prepareOverlays(mode, ticket: ticket, started: started)
        }
    }

    private func prepareOverlays(_ mode: CaptureSelectionMode, ticket: UUID, started: CFTimeInterval) async {
        guard session.id == ticket, !Task.isCancelled else { return }
        activeSelectionMode = mode

        // Freeze pixels and window geometry concurrently before any overlay takes focus.
        let screens = NSScreen.screens
        let desktopTopEdge = ScreenGeometry.desktopTopEdge(screens: screens)
        let ids = screens.map(\.displayID)
        guard Set(ids).count == ids.count, !ids.isEmpty else { cancelSelectionMode(); return }
        activeScreens = Dictionary(uniqueKeysWithValues: screens.map { ($0.displayID, ScreenSignature($0)) })
        let freeze = captureTimingMode == .freezeFirst
        async let list = freeze ? ScreenCaptureBridge.windowList() : nil
        let ready = await prepareCapture(displayIDs: ids)
        let frozenWindows = await list
        guard session.id == ticket, !Task.isCancelled else { return }
        guard ready, !freeze || frozenWindows != nil, sameTopology, session.select(ticket) else {
            cancelSelectionMode()
            FloatingToastHUD.shared.show(message: "无法固定当前屏幕，请检查权限或重试", symbol: "exclamationmark.triangle", isWarning: true)
            return
        }

        if let globalEscape { NSEvent.removeMonitor(globalEscape); self.globalEscape = nil }
        pushCrosshairCursor()

        // Present the screen containing the pointer first so the user sees the overlay immediately.
        let mouseLocation = NSEvent.mouseLocation
        let targetScreen = screens.first { $0.frame.contains(mouseLocation) } ?? screens.first
        let orderedScreens = screens.sorted { lhs, rhs in
            (lhs === targetScreen) && (rhs !== targetScreen)
        }

        NSApp.activate(ignoringOtherApps: true)

        overlayWindowControllers = orderedScreens.map { screen in
            let displayID = screen.displayID
            let frozenImage = frozenScreenImages[displayID]

            let controller = SelectionOverlayWindowController(
                screen: screen,
                mode: mode,
                hotKeyHint: framedHotKeyHint,
                frozenImage: frozenImage,
                frozenWindows: frozenWindows,
                desktopTopEdge: desktopTopEdge,
                isEdgeSnappingEnabled: isEdgeSnappingEnabled,
                edgeSnappingRange: edgeSnappingRange,
                isOpticalLoupeEnabled: isOpticalLoupeEnabled,
                captureHandler: { [weak self] request in
                    guard let self, self.session.confirm(ticket) else { return }
                    self.work = Task { [weak self] in await self?.finishCapture(with: request, ticket: ticket) }
                },
                cancelHandler: { [weak self] in
                    if self?.session.id == ticket { self?.cancelSelectionMode() }
                }
            )
            if screen === targetScreen {
                controller.window?.makeKeyAndOrderFront(nil)
            } else {
                controller.window?.orderFrontRegardless()
            }
            return controller
        }

        let elapsed = (CACurrentMediaTime() - started) * 1_000
        captureLogger.info("Overlay submitted: \(elapsed, privacy: .public) ms")
        // Play audio after the overlay windows are committed so audio wakeup never delays display.
        let isFreezeFirst = activeCaptureTimingMode == .freezeFirst
        Task { @MainActor [weak self] in
            guard self?.session.id == ticket else { return }
            let sound = isFreezeFirst ? self?.captureSound : self?.selectCaptureSound
            sound?.stop()
            sound?.play()
        }
    }

    private var sameTopology: Bool {
        let screens = NSScreen.screens
        return screens.count == activeScreens.count && screens.allSatisfy { activeScreens[$0.displayID] == ScreenSignature($0) }
    }

    private func endSession() {
        session.end()
        pinnedWindowManager.setCaptureActive(false)
        activeScreens.removeAll()
        work?.cancel()
        work = nil
        if let globalEscape { NSEvent.removeMonitor(globalEscape); self.globalEscape = nil }
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor); self.escapeMonitor = nil }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver); self.screenObserver = nil }
    }

    private func restoreTextWindowIfIdle() {
        guard session.id == nil, screenshotEditorWindowController == nil else { return }
        let restore = restoreTextWindow
        restoreTextWindow = nil
        restore?()
    }

    func cancelSelectionMode() {
        dismissSelectionOverlays()
        restoreTextWindowIfIdle()
    }

    private func dismissSelectionOverlays() {
        endSession()
        overlayWindowControllers.forEach { $0.close() }
        overlayWindowControllers.removeAll()
        frozenScreenImages = [:]
        activeCaptureTimingMode = nil
        popCrosshairCursor()
    }

    private func finishCapture(with request: ScreenshotCaptureRequest, ticket: UUID) async {
        guard session.id == ticket else { return }
        guard sameTopology else { cancelSelectionMode(); return }
        let captureStarted = CACurrentMediaTime()
        let image = await imageForCapture(request: request)
        guard session.id == ticket, !Task.isCancelled else { return }
        guard sameTopology else { cancelSelectionMode(); return }
        let frameReady = CACurrentMediaTime()
        defer {
            let captureMilliseconds = (frameReady - captureStarted) * 1000
            let editorMilliseconds = (CACurrentMediaTime() - frameReady) * 1000
            captureLogger.info("Confirmation frame: \(captureMilliseconds, privacy: .public) ms; editor preparation: \(editorMilliseconds, privacy: .public) ms")
        }

        guard let image else {
            NSSound.beep()
            cancelSelectionMode()
            return
        }

        // Hold the confirmation frame while the editor builds its first view hierarchy.
        // Freeze-first overlays already own this frame. Don't rebuild their
        // backdrops or flush once per display when the selection is confirmed.
        if activeCaptureTimingMode == .liveSelect {
            for controller in overlayWindowControllers {
                if let frame = frozenScreenImages[controller.screen.displayID] {
                    controller.freeze(frame)
                }
            }
            CATransaction.flush()
            captureSound?.play()
        }

        // Mode 1: Direct Silent OCR / Barcode Capture (⌘⇧O)
        if activeSelectionMode == .ocr {
            cancelSelectionMode()
            performSilentOCR(on: image)
            return
        }

        // Mode 2: Quick Access Overlay Card (Auto-copies immediately + non-blocking bottom-right card)
        if activeLanding == .quickAccessCard {
            let sourceRect = editorSourceRect(for: request)
            cancelSelectionMode()
            presentQuickAccessCard(image: image, sourceRect: sourceRect)
            return
        }

        // Mode 3 (Default): In-Place Dual-Tier Annotation Editor
        let cropInfo = makeCropInfo(for: request)

        if transitionSelectionOverlayToEditor(with: image, request: request, cropInfo: cropInfo) {
            return
        }

        dismissSelectionOverlays()
        presentCapturedImage(image, request: request, cropInfo: cropInfo)
    }

    func performSilentOCR(on image: NSImage, presentWindowIfRich: Bool = false) {
        guard let cgImage = image.cgImageRepresentation else {
            NSSound.beep()
            FloatingToastHUD.shared.show(message: "无法读取图像进行提字", symbol: "exclamationmark.triangle.fill", isWarning: true)
            return
        }

        silentOCR?.cancel()
        let job = OutputCoordinator.shared.begin()
        silentOCR = Task.detached(priority: .userInitiated) {
            do {
                let result = try VisionOCRService.recognize(cgImage: cgImage)
                await MainActor.run {
                    let verdict = OutputCoordinator.shared.finish(job)
                    guard !Task.isCancelled, verdict != .discard else { return }
                    guard !result.isEmpty else {
                        NSSound.beep()
                        FloatingToastHUD.shared.show(message: "未识别到文字或二维码", symbol: "exclamationmark.triangle.fill", isWarning: true)
                        return
                    }
                    guard let status = RecognizedTextPresenter.automaticCopyStatus(for: result, verdict: verdict, write: {
                        PasteboardHelper.copyText($0)
                    }) else { return }
                    if status == .ready {
                        FloatingToastHUD.shared.show(message: "剪贴板已变化，请手动复制", symbol: "doc.on.doc", isWarning: true)
                    }
                    if status != .copied || !result.barcodes.isEmpty || presentWindowIfRich {
                        RecognizedTextPresenter.present(result: result, parentWindow: nil, initialCopyStatus: status)
                    } else {
                        FloatingToastHUD.shared.show(
                            message: "已提取 \(result.lineCount) 行文字并复制到剪贴板",
                            symbol: "text.viewfinder"
                        )
                    }
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled, OutputCoordinator.shared.finish(job) != .discard else { return }
                    NSSound.beep()
                    FloatingToastHUD.shared.show(
                        message: "提字失败：\(error.localizedDescription)",
                        symbol: "exclamationmark.triangle.fill",
                        isWarning: true
                    )
                }
            }
        }
    }

    private func presentQuickAccessCard(image: NSImage, sourceRect: CGRect?) {
        // Immediate clipboard write guarantees ⌘⇧S -> Release -> ⌘V muscle memory never breaks!
        var copied = PasteboardHelper.copyImage(image)
        let originalID = history.add(image)

        quickAccessController?.dismissImmediately()
        let controller = QuickAccessOverlayWindowController(
            image: image,
            sourceRect: sourceRect,
            dismissDuration: quickAccessDismissDuration,
            onPin: { [weak self] img, rect in
                self?.pinnedWindowManager.pin(image: img, sourceRect: rect)
            },
            onAnnotate: { [weak self] img, rect in
                self?.presentCapturedImage(img, sourceRect: rect, quickCopyResult: copied ? .copied : .failed, historyID: originalID)
            },
            onExtractText: { [weak self] img in
                self?.performSilentOCR(on: img, presentWindowIfRich: true)
            },
            onSave: { try ScreenshotEditorFileIO.saveImageToDownloads($0) },
            copied: copied,
            onRetryCopy: { image in
                copied = PasteboardHelper.copyImage(image)
                return copied
            },
            onDismissed: { [weak self] in
                self?.quickAccessController = nil
            }
        )
        quickAccessController = controller
        controller.present()
    }

    private func makeCropInfo(for request: ScreenshotCaptureRequest) -> ScreenshotEditorCropInfo? {
        switch request {
        case let .area(selection):
            guard let fullScreenImage = resolveFullScreenImage(displayID: selection.displayID).image else {
                return nil
            }
            return ScreenshotEditorCropInfo(
                fullScreenImage: fullScreenImage,
                selectionRect: selection.rect,
                displayID: selection.displayID,
                scaleFactor: selection.scaleFactor
            )

        case let .window(selection):
            guard let target = selection.preferredSelection(available: Set(frozenScreenImages.keys)) else { return nil }
            return makeCropInfo(for: .area(target))

        case .display:
            return nil
        }
    }

    func resolveFullScreenImage(displayID: CGDirectDisplayID) -> (image: NSImage?, displayID: CGDirectDisplayID) {
        let matchingScreen = NSScreen.screens.first { $0.displayID == displayID }
        if let frozenCG = frozenScreenImages[displayID] {
            let screenSize = matchingScreen?.frame.size ?? CGSize(width: frozenCG.width, height: frozenCG.height)
            return (NSImage(cgImage: frozenCG, size: screenSize), displayID)
        }
        return (nil, displayID)
    }

    private func presentCapturedImage(_ image: NSImage, request: ScreenshotCaptureRequest, cropInfo: ScreenshotEditorCropInfo? = nil) {
        let sourceRect = editorSourceRect(for: request)
        presentCapturedImage(image, sourceRect: sourceRect, cropInfo: cropInfo)
    }

    private func presentCapturedImage(
        _ image: NSImage,
        sourceRect: CGRect?,
        cropInfo: ScreenshotEditorCropInfo? = nil,
        quickCopyResult: QuickAccessCopyResult? = nil,
        existingWindow: NSWindow? = nil,
        historyID: UUID? = nil,
        onFinish: ((Bool) -> Void)? = nil
    ) {
        screenshotEditorWindowController?.close()

        var replacedPin = false
        var sessionHistoryID: UUID? = historyID
        let recordHistory: @MainActor (NSImage) -> Void = { [history] editedImage in
            sessionHistoryID = history.replaceOrAdd(id: sessionHistoryID, with: editedImage)
        }

        let controller = ScreenshotEditorWindowController(
            image: image,
            sourceRect: sourceRect,
            cropInfo: cropInfo,
            quickCopyResult: quickCopyResult,
            existingWindow: existingWindow,
            onPin: { [weak self] editedImage in
                self?.pinnedWindowManager.pin(image: editedImage)
            },
            onPinInPlace: { [weak self] editedImage, liveGlobalRect in
                guard let self else { return }
                self.pinnedWindowManager.pin(image: editedImage, sourceRect: liveGlobalRect)
                replacedPin = true
            },
            onCopy: { editedImage in
                guard PasteboardHelper.copyImage(editedImage) else { return false }
                recordHistory(editedImage)
                return true
            },
            onSave: { editedImage in
                recordHistory(editedImage)
            },
            onClose: { [weak self] in
                onFinish?(replacedPin)
                self?.screenshotEditorWindowController = nil
                self?.restoreTextWindowIfIdle()
            }
        )

        screenshotEditorWindowController = controller
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private func transitionSelectionOverlayToEditor(
        with image: NSImage,
        request: ScreenshotCaptureRequest,
        cropInfo: ScreenshotEditorCropInfo? = nil
    ) -> Bool {
        guard let sourceRect = editorSourceRect(for: request),
              let display = ImageGeometry.preferredDisplay(for: sourceRect, among:
                overlayWindowControllers.map { ($0.screen.displayID, $0.screen.frame) }),
              let targetIndex = overlayWindowControllers.firstIndex(where: { $0.screen.displayID == display }),
              let transitionWindow = overlayWindowControllers[targetIndex].takeWindowForTransition() else {
            return false
        }

        let controllersToClose = overlayWindowControllers.enumerated().compactMap { index, controller in
            index == targetIndex ? nil : controller
        }
        overlayWindowControllers.removeAll()
        frozenScreenImages = [:]
        activeCaptureTimingMode = nil

        endSession()
        controllersToClose.forEach { $0.close() }

        popCrosshairCursor()
        presentCapturedImage(image, sourceRect: sourceRect, cropInfo: cropInfo, existingWindow: transitionWindow)
        return true
    }

    private func editorSourceRect(for request: ScreenshotCaptureRequest) -> CGRect? {
        switch request {
        case let .area(selection), let .display(selection):
            ScreenGeometry.cocoaGlobalRect(for: selection)
        case let .window(selection):
            selection.preferredSelection().flatMap { ScreenGeometry.cocoaGlobalRect(for: $0) }
        }
    }

    private func pushCrosshairCursor() {
        guard !cursorIsPushed else { return }
        cursorIsPushed = true
        NSCursor.crosshair.push()
    }

    private func popCrosshairCursor() {
        guard cursorIsPushed else { return }
        cursorIsPushed = false
        NSCursor.pop()
    }
}

enum ScreenshotCapturer {
    /// Crop from a pre-captured frozen full-screen image.
    @MainActor
    static func cropFromFrozen(request: ScreenshotCaptureRequest, frozenImages: [CGDirectDisplayID: CGImage]) -> NSImage? {
        switch request {
        case let .area(selection):
            cropFrozenArea(selection: selection, frozenImages: frozenImages)

        case let .display(selection):
            cropFrozenDisplay(selection: selection, frozenImages: frozenImages)

        case let .window(selection):
            cropFrozenWindow(selection: selection, frozenImages: frozenImages)
        }
    }

    @MainActor
    private static func cropFrozenArea(selection: ScreenSelection, frozenImages: [CGDirectDisplayID: CGImage]) -> NSImage? {
        guard let fullImage = frozenImages[selection.displayID] else { return nil }

        guard selection.scaleFactor > 0 else { return nil }
        let bitmap = CGSize(width: fullImage.width, height: fullImage.height)
        let logical = selection.logicalSize ?? CGSize(width: bitmap.width / selection.scaleFactor,
                                                       height: bitmap.height / selection.scaleFactor)
        guard let cropRect = ImageGeometry.pixels(selection.rect, points: logical, bitmap: bitmap) else { return nil }

        guard let cropped = fullImage.cropping(to: cropRect) else { return nil }
        return NSImage.screenshotCrop(cropped, pointSize: selection.rect.size)
    }

    @MainActor
    private static func cropFrozenDisplay(selection: ScreenSelection, frozenImages: [CGDirectDisplayID: CGImage]) -> NSImage? {
        guard let fullImage = frozenImages[selection.displayID] else { return nil }
        return NSImage(cgImage: fullImage, size: selection.rect.size)
    }

    @MainActor
    private static func cropFrozenWindow(selection: WindowCaptureSelection, frozenImages: [CGDirectDisplayID: CGImage]) -> NSImage? {
        guard let target = selection.preferredSelection(available: Set(frozenImages.keys)) else { return nil }
        return cropFrozenArea(selection: target, frozenImages: frozenImages)
    }
}
