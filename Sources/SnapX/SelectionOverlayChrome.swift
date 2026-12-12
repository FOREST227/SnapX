import AppKit
import QuartzCore

final class PassthroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class PassthroughChromeView: NSView {
    let chromeRootLayer = CALayer()
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        chromeRootLayer.isGeometryFlipped = true
        chromeRootLayer.frame = CGRect(origin: .zero, size: frameRect.size)
        layer = chromeRootLayer
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chromeRootLayer.frame = CGRect(origin: .zero, size: newSize)
        CATransaction.commit()
    }
}

enum SelectionHintLayout {
    static func label(size: CGSize, near rect: CGRect, in bounds: CGRect) -> CGRect {
        let safe = bounds.insetBy(dx: min(12, bounds.width / 4), dy: min(12, bounds.height / 4))
        let width = min(size.width, safe.width)
        let height = min(size.height, safe.height)
        let x = min(max(rect.minX, safe.minX), safe.maxX - width)
        let above = rect.minY - height - 8
        let below = rect.maxY + 8
        let y = above >= safe.minY ? above : (below + height <= safe.maxY ? below : safe.minY)
        return CGRect(x: x, y: min(safe.maxY - height, y), width: width, height: height)
    }

    static func avoidingLens(_ original: CGRect, lens: CGRect?, bounds: CGRect) -> CGRect {
        guard let lens, original.intersects(lens.insetBy(dx: -6, dy: -6)) else { return original }
        let margin = bounds.insetBy(dx: 10, dy: 10)
        let candidates = [
            CGPoint(x: lens.minX - original.width - 8, y: original.minY),
            CGPoint(x: lens.maxX + 8, y: original.minY),
            CGPoint(x: original.minX, y: lens.minY - original.height - 8),
            CGPoint(x: original.minX, y: lens.maxY + 8)
        ]
        for point in candidates {
            let candidate = CGRect(origin: point, size: original.size)
            if margin.contains(candidate) { return candidate }
        }
        return original
    }

    static func hintOrigin(size: CGSize, beside frame: CGRect, in bounds: CGRect, avoiding lens: CGRect? = nil) -> CGPoint? {
        let y = frame.midY - size.height / 2
        guard y >= bounds.minY, y + size.height <= bounds.maxY else { return nil }
        for x in [frame.maxX + 8, frame.minX - 8 - size.width] {
            let candidate = CGRect(origin: CGPoint(x: x, y: y), size: size)
            guard candidate.minX >= bounds.minX + 12, candidate.maxX <= bounds.maxX - 12 else { continue }
            if let lens, candidate.intersects(lens.insetBy(dx: -6, dy: -6)) { continue }
            return candidate.origin
        }
        return nil
    }
}

final class FloatingPillLabelView: NSView {
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private let dotLayer = CALayer()
    private let textField: NSTextField
    private let padding = CGSize(width: 12, height: 7)
    private var lastText: String?
    private var lastMeasurement: String?
    private var pendingText: String?

    override func layout() {
        if let pendingText {
            self.pendingText = nil
            textField.stringValue = pendingText
        }
        super.layout()
    }
    private var isSnappedState = false
    private var cachedContentSize: CGSize = .zero

    override init(frame frameRect: NSRect) {
        let field = NSTextField(labelWithString: "")
        field.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        field.textColor = .white
        field.lineBreakMode = .byTruncatingMiddle
        field.maximumNumberOfLines = 1
        field.isBezeled = false
        field.drawsBackground = false
        field.isEditable = false
        field.isSelectable = false
        self.textField = field

        super.init(frame: frameRect)
        wantsLayer = true
        dotLayer.cornerRadius = 3.5
        dotLayer.backgroundColor = NSColor(srgbRed: 56.0 / 255, green: 189.0 / 255, blue: 248.0 / 255, alpha: 1).cgColor
        layer?.addSublayer(dotLayer)
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        layer?.cornerRadius = bounds.height / 2
        layer?.backgroundColor = AppPanelStyle.hudSolidNSColor.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 0.93).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        dotLayer.backgroundColor = (isSnappedState
            ? NSColor(srgbRed: 52.0 / 255, green: 211.0 / 255, blue: 153.0 / 255, alpha: 1)
            : NSColor(srgbRed: 56.0 / 255, green: 189.0 / 255, blue: 248.0 / 255, alpha: 1)).cgColor
    }

    func update(text: String, isSnapped: Bool = false, near rect: CGRect, in containerBounds: CGRect, numericHint: String? = nil) {
        let dotSpan: CGFloat = 13
        if lastText != text || isSnappedState != isSnapped {
            // The digits have equal advances. Reuse the last measurement only
            // for numeric dimensions with the same suffix, prefix and length.
            let reuse = numericHint != nil && numericHint == lastMeasurement &&
                isSnappedState == isSnapped && lastText?.utf8.count == text.utf8.count
            lastText = text
            lastMeasurement = numericHint
            isSnappedState = isSnapped
            if reuse {
                // Several drag events can precede one display pass. Keep geometry current
                // but lay out just the newest string when the advances are unchanged.
                if pendingText == nil { needsLayout = true }
                pendingText = text
            } else {
                pendingText = nil
                textField.stringValue = text
                textField.sizeToFit()
                cachedContentSize = textField.frame.size
                textField.frame = CGRect(
                    x: padding.width + dotSpan,
                    y: padding.height,
                    width: cachedContentSize.width,
                    height: cachedContentSize.height
                )
            }
            needsDisplay = true
        }

        let width = cachedContentSize.width + padding.width * 2 + dotSpan
        let height = cachedContentSize.height + padding.height * 2
        let dotFrame = CGRect(x: padding.width, y: (height - 7) / 2, width: 7, height: 7)
        if dotLayer.frame != dotFrame { dotLayer.frame = dotFrame }

        let nextFrame = SelectionHintLayout.label(size: CGSize(width: width, height: height),
                                                   near: rect, in: containerBounds)
        let textWidth = max(0, nextFrame.width - padding.width * 2 - dotSpan)
        if textField.frame.width != textWidth { textField.frame.size.width = textWidth }
        if frame != nextFrame {
            frame = nextFrame
        }
        if isHidden {
            isHidden = false
            needsDisplay = true
        }
    }
}

final class SecondaryHintPillView: NSView {
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private let textField: NSTextField
    private let padding = CGSize(width: 11, height: 7)
    private var cachedContentSize: CGSize = .zero

    init(text: String) {
        let field = NSTextField(labelWithString: text)
        field.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        field.textColor = NSColor(white: 0.86, alpha: 1)
        field.lineBreakMode = .byClipping
        field.maximumNumberOfLines = 1
        field.isBezeled = false
        field.drawsBackground = false
        field.isEditable = false
        field.isSelectable = false
        field.sizeToFit()
        self.textField = field
        self.cachedContentSize = field.frame.size

        let size = CGSize(
            width: field.frame.width + padding.width * 2,
            height: field.frame.height + padding.height * 2
        )
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        field.frame = CGRect(x: padding.width, y: padding.height, width: cachedContentSize.width, height: cachedContentSize.height)
        addSubview(field)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        layer?.cornerRadius = bounds.height / 2
        layer?.backgroundColor = AppPanelStyle.hudSolidNSColor.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 0.93).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
    }

    func position(beside primaryFrame: CGRect, in containerBounds: CGRect, avoiding lens: CGRect? = nil) {
        guard let nextOrigin = SelectionHintLayout.hintOrigin(size: frame.size, beside: primaryFrame, in: containerBounds, avoiding: lens) else {
            if !isHidden { isHidden = true }
            return
        }
        if frame.origin != nextOrigin {
            frame.origin = nextOrigin
        }
        if isHidden {
            isHidden = false
            needsDisplay = true
        }
    }
}

final class OverlayInstructionView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(title: String, caption: String) {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 19, weight: .semibold)
        titleLabel.textColor = .white
        titleLabel.alignment = .center
        titleLabel.sizeToFit()

        let captionLabel = NSTextField(labelWithString: caption)
        captionLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        captionLabel.textColor = NSColor.white.withAlphaComponent(0.78)
        captionLabel.alignment = .center
        captionLabel.sizeToFit()

        let width = max(titleLabel.frame.width, captionLabel.frame.width) + 36
        let height = titleLabel.frame.height + 32 + captionLabel.frame.height
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: height))

        wantsLayer = true
        layer?.backgroundColor = AppPanelStyle.hudSolidNSColor.withAlphaComponent(
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 0.92).cgColor
        layer?.cornerRadius = 16
        layer?.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
        layer?.borderWidth = 1
        titleLabel.frame.origin = CGPoint(x: (width - titleLabel.frame.width) / 2, y: 12)
        captionLabel.frame.origin = CGPoint(x: (width - captionLabel.frame.width) / 2, y: titleLabel.frame.height + 19)
        addSubview(titleLabel)
        addSubview(captionLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func center(in containerBounds: CGRect) {
        let origin = CGPoint(
            x: (containerBounds.width - frame.width) / 2,
            y: (containerBounds.height - frame.height) / 2
        )
        if frame.origin != origin {
            frame.origin = origin
        }
    }
}

/// Manages GPU-composited solid CALayers and lightweight labels for the selection overlay.
@MainActor
final class SelectionChromeLayerController {
    let chromeView: PassthroughChromeView
    let floatingLabelView: FloatingPillLabelView
    private let secondaryHintView: SecondaryHintPillView
    private let canSample: Bool

    private let mode: CaptureSelectionMode
    private let hotKeyHint: String
    private let dimTopLayer = CALayer()
    private let dimBottomLayer = CALayer()
    private let dimLeftLayer = CALayer()
    private let dimRightLayer = CALayer()
    private let innerOutlineLayer = CALayer()
    private let outlineLayer = CALayer()
    private let cornerBracketLayer = CAShapeLayer()
    private let snappedEdgeLayers: [CALayer] = (0..<4).map { _ in CALayer() }
    private let anchorHLineLayer = CALayer()
    private let anchorVLineLayer = CALayer()
    private let anchorDotLayer = CALayer()
    private weak var hostView: NSView?
    private var instructionView: OverlayInstructionView?
    private(set) var lastRenderedAnchorPreview: CGPoint?

    // Geometry can remain unchanged across many high-frequency pointer events.
    // Never suppress sampling when only the overlay itself is unchanged.
    private struct RenderKey: Equatable {
        let bounds: CGRect
        let scale: CGFloat
        let appearance: NSAppearance.Name
        let selection: EdgeSnapResult?
        let target: HighlightedCaptureTarget?
        let highlight: CGRect?
        let inside: Bool
        let hint: String
        let anchor: CGPoint?
    }
    private var preferredLabelFrame: CGRect?
    // Sampling and lens movement are independent of the outline render key.
    private struct Placement { let lens: CGRect? }
    private var lastPlacement: Placement?
    private var lastRender: RenderKey?
    private var cachedAccent: CGColor?

    func invalidate() {
        lastRender = nil
        lastPlacement = nil
        cachedAccent = nil
    }

    init(size: CGSize, mode: CaptureSelectionMode, hotKeyHint: String, canSample: Bool = true) {
        self.canSample = canSample
        self.secondaryHintView = SecondaryHintPillView(text: canSample ? "空格移动  ·  C 复制 HEX  ·  ⇧C 复制 P3" : "按住空格移动选区")
        self.mode = mode
        self.hotKeyHint = hotKeyHint

        let chrome = PassthroughChromeView(frame: CGRect(origin: .zero, size: size))
        chrome.autoresizingMask = [.width, .height]
        self.chromeView = chrome

        let floatingLabel = FloatingPillLabelView(frame: .zero)
        floatingLabel.isHidden = true
        self.floatingLabelView = floatingLabel

        configureLayers()
    }

    func attach(to parentView: NSView) {
        invalidate()
        hostView = parentView
        parentView.addSubview(chromeView)
        floatingLabelView.layer?.zPosition = 1
        secondaryHintView.layer?.zPosition = 1
        parentView.addSubview(floatingLabelView)
        parentView.addSubview(secondaryHintView)
    }

    func render(
        in bounds: CGRect,
        appearance: NSAppearance,
        activeSnapResult: EdgeSnapResult?,
        highlightedTarget: HighlightedCaptureTarget?,
        highlightedTargetRect: CGRect?,
        isPointerInsideScreen: Bool,
        snappingHint: String,
        anchorPreviewPoint: CGPoint?
    ) {
        let backingScale = max(hostView?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0, 1.0)
        let key = RenderKey(bounds: bounds, scale: backingScale, appearance: appearance.name,
                            selection: activeSnapResult, target: highlightedTarget,
                            highlight: highlightedTargetRect, inside: isPointerInsideScreen,
                            hint: snappingHint, anchor: anchorPreviewPoint)
        guard key != lastRender else { return }
        if lastRender?.appearance != key.appearance { cachedAccent = nil }
        lastRender = key
        lastPlacement = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let areaRect = activeSnapResult?.rect
        let highlightRect = areaRect == nil ? highlightedTargetRect : nil

        let cutoutRect: CGRect? = switch mode {
        case .framed, .ocr:
            areaRect ?? highlightRect
        case .display:
            isPointerInsideScreen ? bounds : nil
        }

        updateDimLayers(cutoutRect: cutoutRect, in: bounds)

        if cachedAccent == nil {
            appearance.performAsCurrentDrawingAppearance {
                self.cachedAccent = SelectionChromeStyle.frameNSColor.cgColor
            }
        }
        let accentCGColor = cachedAccent ?? NSColor(srgbRed: 56.0 / 255, green: 189.0 / 255, blue: 248.0 / 255, alpha: 1).cgColor

        switch mode {
        case .framed, .ocr:
            if let areaRect {
                updateOutlineLayer(
                    rect: areaRect,
                    cornerRadius: SelectionChromeStyle.frameCornerRadius,
                    lineWidth: SelectionChromeStyle.frameLineWidth,
                    color: accentCGColor,
                    showsBrackets: true
                )
                updateSnappedEdgeLayers(for: activeSnapResult)
                let hasSnappedEdges = !(activeSnapResult?.edges.isEmpty ?? true)
                let ptW = Int(areaRect.width.rounded())
                let ptH = Int(areaRect.height.rounded())
                let pxW = Int((areaRect.width * backingScale).rounded())
                let pxH = Int((areaRect.height * backingScale).rounded())
                let prefix = hasSnappedEdges ? "已吸附 · " : ""
                let pixelPart = backingScale > 1.01 ? " (\(pxW) × \(pxH) px)" : ""
                floatingLabelView.update(
                    text: "\(prefix)\(ptW) × \(ptH) pt\(pixelPart)" + snappingHint,
                    isSnapped: hasSnappedEdges,
                    near: areaRect,
                    in: bounds,
                    numericHint: snappingHint
                )
                preferredLabelFrame = floatingLabelView.frame
                setInstructionVisible(false, in: bounds)
            } else if let highlightRect, let highlightedTarget {
                updateOutlineLayer(
                    rect: highlightRect,
                    cornerRadius: 6,
                    lineWidth: SelectionChromeStyle.frameLineWidth,
                    color: accentCGColor,
                    showsBrackets: true
                )
                hideSnappedEdgeLayers()
                let ptW = Int(highlightedTarget.contentSize.width.rounded())
                let ptH = Int(highlightedTarget.contentSize.height.rounded())
                let pxW = Int((highlightedTarget.contentSize.width * backingScale).rounded())
                let pxH = Int((highlightedTarget.contentSize.height * backingScale).rounded())
                let pixelPart = backingScale > 1.01 ? " (\(pxW) × \(pxH) px)" : ""
                floatingLabelView.update(
                    text: "\(highlightedTarget.displayName) · \(ptW) × \(ptH) pt\(pixelPart)",
                    isSnapped: false,
                    near: highlightRect,
                    in: bounds
                )
                preferredLabelFrame = floatingLabelView.frame
                setInstructionVisible(false, in: bounds)
            } else {
                hideOutlineLayers()
                hideSnappedEdgeLayers()
                preferredLabelFrame = nil
                floatingLabelView.isHidden = true
                secondaryHintView.isHidden = true
                setInstructionVisible(true, in: bounds)
            }

        case .display:
            hideSnappedEdgeLayers()
            secondaryHintView.isHidden = true
            if isPointerInsideScreen {
                let displayHighlightRect = bounds.insetBy(dx: 8, dy: 8)
                updateOutlineLayer(
                    rect: displayHighlightRect,
                    cornerRadius: 10,
                    lineWidth: 2,
                    color: accentCGColor,
                    showsBrackets: true
                )
                floatingLabelView.update(
                    text: "整个屏幕 · \(Int(bounds.width)) × \(Int(bounds.height)) pt",
                    isSnapped: false,
                    near: displayHighlightRect,
                    in: bounds
                )
                setInstructionVisible(false, in: bounds)
            } else {
                hideOutlineLayers()
                preferredLabelFrame = nil
                floatingLabelView.isHidden = true
                setInstructionVisible(true, in: bounds)
            }
        }

        if mode == .framed || mode == .ocr {
            updateAnchorPreviewLayers(point: anchorPreviewPoint, accentColor: accentCGColor)
        } else {
            hideAnchorPreviewLayers()
        }
    }

    // A stationary selection may still have a moving loupe. Keep this
    // placement pass independent of the cached outline and text metrics.
    func positionReadouts(avoiding lens: CGRect?) {
        guard let preferredLabelFrame, let bounds = lastRender?.bounds else { return }
        // A new render invalidates the placement even if its lens did not move.
        if let lastPlacement, lastPlacement.lens == lens { return }
        lastPlacement = Placement(lens: lens)
        let target = SelectionHintLayout.avoidingLens(preferredLabelFrame, lens: lens, bounds: bounds)
        if floatingLabelView.frame != target { floatingLabelView.frame = target }
        secondaryHintView.position(beside: target, in: bounds, avoiding: lens)
    }

    private func configureLayers() {
        let rootLayer = chromeView.chromeRootLayer
        let dimColor = NSColor.black.withAlphaComponent(SelectionChromeStyle.dimOpacity).cgColor
        for layer in [dimTopLayer, dimBottomLayer, dimLeftLayer, dimRightLayer] {
            layer.backgroundColor = dimColor
            layer.isHidden = true
            rootLayer.addSublayer(layer)
        }

        innerOutlineLayer.backgroundColor = nil
        innerOutlineLayer.isHidden = true
        rootLayer.addSublayer(innerOutlineLayer)

        outlineLayer.backgroundColor = nil
        outlineLayer.isHidden = true
        rootLayer.addSublayer(outlineLayer)

        cornerBracketLayer.fillColor = nil
        cornerBracketLayer.lineCap = .round
        cornerBracketLayer.lineJoin = .round
        cornerBracketLayer.lineWidth = SelectionChromeStyle.cornerBracketWidth
        cornerBracketLayer.isHidden = true
        rootLayer.addSublayer(cornerBracketLayer)

        let snappedColor = SelectionChromeStyle.snappedEdgeNSColor.cgColor
        for layer in snappedEdgeLayers {
            layer.backgroundColor = snappedColor
            layer.isHidden = true
            rootLayer.addSublayer(layer)
        }

        for layer in [anchorHLineLayer, anchorVLineLayer, anchorDotLayer] {
            layer.isHidden = true
            rootLayer.addSublayer(layer)
        }
        anchorDotLayer.cornerRadius = 4
        anchorDotLayer.borderWidth = 1
        anchorDotLayer.borderColor = NSColor.white.cgColor
    }

    private func updateDimLayers(cutoutRect: CGRect?, in bounds: CGRect) {
        let width = bounds.width
        let height = bounds.height

        guard let cutoutRect else {
            dimTopLayer.frame = bounds
            dimTopLayer.isHidden = false
            dimBottomLayer.isHidden = true
            dimLeftLayer.isHidden = true
            dimRightLayer.isHidden = true
            return
        }

        let r = cutoutRect.intersection(bounds)
        if r.isNull || r.isEmpty {
            dimTopLayer.frame = bounds
            dimTopLayer.isHidden = false
            dimBottomLayer.isHidden = true
            dimLeftLayer.isHidden = true
            dimRightLayer.isHidden = true
            return
        }

        let topHeight = r.minY
        if topHeight > 0 {
            dimTopLayer.frame = CGRect(x: 0, y: 0, width: width, height: topHeight)
            dimTopLayer.isHidden = false
        } else {
            dimTopLayer.isHidden = true
        }

        let bottomHeight = height - r.maxY
        if bottomHeight > 0 {
            dimBottomLayer.frame = CGRect(x: 0, y: r.maxY, width: width, height: bottomHeight)
            dimBottomLayer.isHidden = false
        } else {
            dimBottomLayer.isHidden = true
        }

        let leftWidth = r.minX
        if leftWidth > 0 && r.height > 0 {
            dimLeftLayer.frame = CGRect(x: 0, y: r.minY, width: leftWidth, height: r.height)
            dimLeftLayer.isHidden = false
        } else {
            dimLeftLayer.isHidden = true
        }

        let rightWidth = width - r.maxX
        if rightWidth > 0 && r.height > 0 {
            dimRightLayer.frame = CGRect(x: r.maxX, y: r.minY, width: rightWidth, height: r.height)
            dimRightLayer.isHidden = false
        } else {
            dimRightLayer.isHidden = true
        }
    }

    private func hideOutlineLayers() {
        innerOutlineLayer.isHidden = true
        outlineLayer.isHidden = true
        cornerBracketLayer.isHidden = true
    }

    private func updateOutlineLayer(
        rect: CGRect,
        cornerRadius: CGFloat,
        lineWidth: CGFloat,
        color: CGColor,
        showsBrackets: Bool
    ) {
        let innerRect = rect.insetBy(dx: 1, dy: 1)
        if innerRect.width > 2, innerRect.height > 2 {
            innerOutlineLayer.frame = innerRect
            innerOutlineLayer.borderWidth = 1
            innerOutlineLayer.cornerRadius = max(1, cornerRadius - 1)
            innerOutlineLayer.borderColor = SelectionChromeStyle.innerContrastNSColor.cgColor
            innerOutlineLayer.isHidden = false
        } else {
            innerOutlineLayer.isHidden = true
        }

        let half = lineWidth / 2
        outlineLayer.frame = rect.insetBy(dx: -half, dy: -half)
        outlineLayer.borderWidth = lineWidth
        outlineLayer.cornerRadius = cornerRadius + half
        outlineLayer.borderColor = color
        outlineLayer.isHidden = false

        let arm = min(SelectionChromeStyle.cornerBracketLength, min(rect.width, rect.height) * 0.35)
        if showsBrackets, arm >= 4 {
            let out: CGFloat = 1.5
            let bracketFrame = rect.insetBy(dx: -out, dy: -out)
            let w = bracketFrame.width
            let h = bracketFrame.height
            if cornerBracketLayer.path == nil || cornerBracketLayer.bounds.size != bracketFrame.size {
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 0, y: arm)); path.addLine(to: .zero); path.addLine(to: CGPoint(x: arm, y: 0))
                path.move(to: CGPoint(x: w - arm, y: 0)); path.addLine(to: CGPoint(x: w, y: 0)); path.addLine(to: CGPoint(x: w, y: arm))
                path.move(to: CGPoint(x: 0, y: h - arm)); path.addLine(to: CGPoint(x: 0, y: h)); path.addLine(to: CGPoint(x: arm, y: h))
                path.move(to: CGPoint(x: w - arm, y: h)); path.addLine(to: CGPoint(x: w, y: h)); path.addLine(to: CGPoint(x: w, y: h - arm))
                cornerBracketLayer.path = path
            }
            cornerBracketLayer.frame = bracketFrame
            cornerBracketLayer.strokeColor = color
            cornerBracketLayer.isHidden = false
        } else {
            cornerBracketLayer.isHidden = true
        }
    }

    private func updateSnappedEdgeLayers(for result: EdgeSnapResult?) {
        guard let result, !result.edges.isEmpty else {
            hideSnappedEdgeLayers()
            return
        }

        let thickness: CGFloat = 2.2
        let half = thickness / 2
        for (index, layer) in snappedEdgeLayers.enumerated() {
            guard index < result.edges.count else {
                layer.isHidden = true
                continue
            }
            let edge = result.edges[index]
            if edge.axis == .horizontal {
                let y = abs(edge.position - result.rect.minY) < abs(edge.position - result.rect.maxY)
                    ? result.rect.minY : result.rect.maxY
                layer.frame = CGRect(x: result.rect.minX, y: y - half, width: result.rect.width, height: thickness)
            } else {
                let x = abs(edge.position - result.rect.minX) < abs(edge.position - result.rect.maxX)
                    ? result.rect.minX : result.rect.maxX
                layer.frame = CGRect(x: x - half, y: result.rect.minY, width: thickness, height: result.rect.height)
            }
            layer.isHidden = false
        }
    }

    private func hideSnappedEdgeLayers() {
        for layer in snappedEdgeLayers where !layer.isHidden {
            layer.isHidden = true
        }
    }

    private func updateAnchorPreviewLayers(point: CGPoint?, accentColor: CGColor) {
        lastRenderedAnchorPreview = point
        guard let point else {
            hideAnchorPreviewLayers()
            return
        }

        anchorHLineLayer.backgroundColor = accentColor
        anchorVLineLayer.backgroundColor = accentColor
        anchorDotLayer.backgroundColor = accentColor

        anchorHLineLayer.frame = CGRect(x: point.x - 8, y: point.y - 0.5, width: 16, height: 1)
        anchorVLineLayer.frame = CGRect(x: point.x - 0.5, y: point.y - 8, width: 1, height: 16)
        anchorDotLayer.frame = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)

        anchorHLineLayer.isHidden = false
        anchorVLineLayer.isHidden = false
        anchorDotLayer.isHidden = false
    }

    private func hideAnchorPreviewLayers() {
        lastRenderedAnchorPreview = nil
        if !anchorHLineLayer.isHidden { anchorHLineLayer.isHidden = true }
        if !anchorVLineLayer.isHidden { anchorVLineLayer.isHidden = true }
        if !anchorDotLayer.isHidden { anchorDotLayer.isHidden = true }
    }

    private func setInstructionVisible(_ visible: Bool, in bounds: CGRect) {
        if visible {
            if instructionView == nil, let hostView {
                let view = OverlayInstructionView(
                    title: mode.instructionTitle,
                    caption: mode.instructionCaption(hotKeyHint: hotKeyHint, canSample: canSample)
                )
                hostView.addSubview(view)
                instructionView = view
            }
            instructionView?.center(in: bounds)
            instructionView?.isHidden = false
        } else {
            instructionView?.isHidden = true
        }
    }
}
