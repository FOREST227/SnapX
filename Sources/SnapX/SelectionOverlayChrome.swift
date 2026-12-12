import AppKit
import SnapXCore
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
    /// The guidance stays anchored to the display, even when the crop changes size.
    /// Spare space next to the meter is the last option. Never place glass on the crop.
    static func guidance(size: CGSize, selection: CGRect, meter: CGRect, lens: CGRect?, in bounds: CGRect) -> CGPoint? {
        let safe = bounds.insetBy(dx: 12, dy: 12)
        guard size.width <= safe.width, size.height <= safe.height else { return nil }
        func fits(_ origin: CGPoint) -> Bool {
            let box = CGRect(origin: origin, size: size)
            return safe.contains(box) && !box.intersects(selection.insetBy(dx: -6, dy: -6)) &&
                !box.intersects(meter.insetBy(dx: -6, dy: -6)) &&
                !(lens?.insetBy(dx: -6, dy: -6).intersects(box) ?? false)
        }
        let x = round(bounds.midX - size.width / 2)
        let preferred = CGPoint(x: x, y: bounds.maxY - size.height - 28)
        if fits(preferred) { return preferred }
        let top = CGPoint(x: x, y: bounds.minY + 28)
        if fits(top) { return top }
        if let beside = hintOrigin(size: size, beside: meter, in: bounds, avoiding: lens), fits(beside) { return beside }
        return nil
    }

    static func dimensions(_ rect: CGRect, in bounds: CGRect, bitmap: CGSize?, backingScale: CGFloat) -> String {
        let local = rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        let pixels = bitmap ?? CGSize(width: bounds.width * backingScale, height: bounds.height * backingScale)
        let width = Int(rect.width.rounded()), height = Int(rect.height.rounded())
        guard let crop = ImageGeometry.pixels(local, points: bounds.size, bitmap: pixels) else {
            return "\(width) × \(height) pt"
        }
        return "\(width) × \(height) pt  │  \(Int(crop.width)) × \(Int(crop.height)) px"
    }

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

    private let symbol = NSImageView()
    private let textField: NSTextField
    private let padding = CGSize(width: 15, height: 9)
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
        field.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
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
        symbol.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: nil)
        symbol.imageScaling = .scaleProportionallyUpOrDown
        symbol.setAccessibilityElement(false)
        addSubview(symbol)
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
        symbol.contentTintColor = isSnappedState
            ? NSColor(srgbRed: 52.0 / 255, green: 211.0 / 255, blue: 153.0 / 255, alpha: 1)
            : SelectionChromeStyle.frameNSColor
    }

    func update(text: String, isSnapped: Bool = false, near rect: CGRect, in containerBounds: CGRect, numericHint: String? = nil) {
        let symbolSpan: CGFloat = 26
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
                    x: padding.width + symbolSpan,
                    y: padding.height,
                    width: cachedContentSize.width,
                    height: cachedContentSize.height
                )
            }
            if !reuse { needsDisplay = true }
        }

        let width = cachedContentSize.width + padding.width * 2 + symbolSpan
        let height = cachedContentSize.height + padding.height * 2
        let iconFrame = CGRect(x: padding.width, y: (height - 15) / 2, width: 15, height: 15)
        if symbol.frame != iconFrame { symbol.frame = iconFrame }

        let nextFrame = SelectionHintLayout.label(size: CGSize(width: width, height: height),
                                                   near: rect, in: containerBounds)
        let textWidth = max(0, nextFrame.width - padding.width * 2 - symbolSpan)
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

/// A single passive glass control is created for the lifetime of a drag.
/// Keep it out of the pointer's hit-test chain and the pixel sampling path.
final class SecondaryHintPillView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(canSample: Bool, mode: CaptureSelectionMode) {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 15
        row.alignment = .centerY
        func label(_ title: String, weight: NSFont.Weight = .medium) {
            let field = NSTextField(labelWithString: title)
            field.font = .systemFont(ofSize: 13, weight: weight)
            field.textColor = .labelColor
            row.addArrangedSubview(field)
        }
        func divider() {
            let line = NSBox()
            line.boxType = .separator
            line.widthAnchor.constraint(equalToConstant: 1).isActive = true
            line.heightAnchor.constraint(equalToConstant: 14).isActive = true
            row.addArrangedSubview(line)
        }
        label("空格  移动选区")
        divider()
        if canSample {
            label("C  复制 HEX")
            label("⇧C  复制 P3")
            divider()
        }
        label(mode == .ocr ? "松手提字" : "松手确认", weight: .semibold)
        let size = CGSize(width: ceil(row.fittingSize.width) + 38, height: 41)
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        let container = NSView(frame: bounds)
        row.frame = CGRect(x: 19, y: 0, width: size.width - 38, height: size.height)
        container.addSubview(row)
        let glass = AppPanelStyle.makeWindowGlassRootView(wrapping: container, cornerRadius: size.height / 2)
        addSubview(glass)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func position(for selection: CGRect?, beside meter: CGRect, in bounds: CGRect, avoiding lens: CGRect?) {
        guard let selection,
              let origin = SelectionHintLayout.guidance(size: frame.size, selection: selection,
                                                        meter: meter, lens: lens, in: bounds) else {
            if !isHidden { isHidden = true }
            return
        }
        if frame.origin != origin { setFrameOrigin(origin) }
        if isHidden { isHidden = false }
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

/// Each corner carries its own outline and only moves while the selection grows.
/// A full-size selection reuses four short paths, including during translation.
@MainActor
final class SelectionBrackets {
    private let corners = (0..<4).map { _ in (rim: CAShapeLayer(), stroke: CAShapeLayer()) }
    private var armLength: CGFloat?
    private var lastRect: CGRect?

    func attach(to parent: CALayer) {
        let extent = SelectionChromeStyle.cornerBracketLength + SelectionChromeStyle.cornerBracketWidth
        let box = CGRect(x: -extent, y: -extent, width: 2 * extent, height: 2 * extent)
        for (rim, stroke) in corners {
            for layer in [rim, stroke] {
                layer.bounds = box
                layer.fillColor = nil
                layer.lineCap = .round
                layer.lineJoin = .round
            }
            rim.lineWidth = SelectionChromeStyle.cornerBracketWidth + 2
            rim.strokeColor = SelectionChromeStyle.innerContrastNSColor.cgColor
            rim.isHidden = true
            stroke.lineWidth = SelectionChromeStyle.cornerBracketWidth
            stroke.strokeColor = NSColor.white.cgColor
            rim.addSublayer(stroke)
            parent.addSublayer(rim)
        }
    }

    func hide() {
        guard lastRect != nil else { return }
        lastRect = nil
        for corner in corners { corner.rim.isHidden = true }
    }

    func place(in rect: CGRect) {
        guard lastRect != rect else { return }
        guard let arm = SelectionChromeStyle.bracketLength(for: rect.size) else {
            hide()
            return
        }
        if armLength != arm {
            armLength = arm
            for (index, corner) in corners.enumerated() {
                let path = CGMutablePath()
                SelectionChromeStyle.addBracket(to: path, at: .zero,
                                                dx: index.isMultiple(of: 2) ? arm : -arm,
                                                dy: index < 2 ? arm : -arm)
                corner.rim.path = path
                corner.stroke.path = path
            }
        }
        if lastRect == nil {
            for corner in corners { corner.rim.isHidden = false }
        }
        corners[0].rim.position = CGPoint(x: rect.minX, y: rect.minY)
        corners[1].rim.position = CGPoint(x: rect.maxX, y: rect.minY)
        corners[2].rim.position = CGPoint(x: rect.minX, y: rect.maxY)
        corners[3].rim.position = CGPoint(x: rect.maxX, y: rect.maxY)
        lastRect = rect
    }
}

/// Manages GPU-composited solid CALayers and lightweight labels for the selection overlay.
@MainActor
final class SelectionChromeLayerController {
    let chromeView: PassthroughChromeView
    let floatingLabelView: FloatingPillLabelView
    private var secondaryHintView: SecondaryHintPillView?
    private let canSample: Bool

    private let mode: CaptureSelectionMode
    private let hotKeyHint: String
    private let dimTopLayer = CALayer()
    private let dimBottomLayer = CALayer()
    private let dimLeftLayer = CALayer()
    private let dimRightLayer = CALayer()
    private let innerOutlineLayer = CALayer()
    private let outlineLayer = CALayer()
    private let brackets = SelectionBrackets()
    private let accentCGColor = SelectionChromeStyle.frameNSColor.cgColor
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
        let bitmap: CGSize?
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

    func invalidate() {
        lastRender = nil
        lastPlacement = nil
    }

    init(size: CGSize, mode: CaptureSelectionMode, hotKeyHint: String, canSample: Bool = true) {
        self.canSample = canSample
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
        parentView.addSubview(floatingLabelView)
        if let secondaryHintView { parentView.addSubview(secondaryHintView) }
    }

    func render(
        in bounds: CGRect,
        appearance: NSAppearance,
        activeSnapResult: EdgeSnapResult?,
        highlightedTarget: HighlightedCaptureTarget?,
        highlightedTargetRect: CGRect?,
        isPointerInsideScreen: Bool,
        snappingHint: String,
        anchorPreviewPoint: CGPoint?,
        bitmap: CGSize? = nil
    ) {
        // A frozen image determines both pixel axes. Only live capture needs a display lookup.
        let backingScale = bitmap == nil ? max(hostView?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2, 1) : 1
        let key = RenderKey(bounds: bounds, scale: backingScale, bitmap: bitmap, appearance: appearance.name,
                            selection: activeSnapResult, target: highlightedTarget,
                            highlight: highlightedTargetRect, inside: isPointerInsideScreen,
                            hint: snappingHint, anchor: anchorPreviewPoint)
        guard key != lastRender else { return }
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

        switch mode {
        case .framed, .ocr:
            if let areaRect {
                updateOutlineLayer(
                    rect: areaRect,
                    cornerRadius: SelectionChromeStyle.frameCornerRadius,
                    lineWidth: SelectionChromeStyle.frameLineWidth
                )
                updateSnappedEdgeLayers(for: activeSnapResult)
                let hasSnappedEdges = !(activeSnapResult?.edges.isEmpty ?? true)
                let prefix = hasSnappedEdges ? "已吸附 · " : ""
                let dimensions = SelectionHintLayout.dimensions(areaRect, in: bounds, bitmap: bitmap, backingScale: backingScale)
                floatingLabelView.update(
                    text: prefix + dimensions + snappingHint,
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
                    lineWidth: SelectionChromeStyle.frameLineWidth
                )
                hideSnappedEdgeLayers()
                let dimensions = SelectionHintLayout.dimensions(highlightedTarget.cropRect, in: bounds,
                                                                bitmap: bitmap, backingScale: backingScale)
                floatingLabelView.update(
                    text: "\(highlightedTarget.displayName) · \(dimensions)",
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
                secondaryHintView?.isHidden = true
                setInstructionVisible(true, in: bounds)
            }

        case .display:
            hideSnappedEdgeLayers()
            secondaryHintView?.isHidden = true
            if isPointerInsideScreen {
                let displayHighlightRect = bounds.insetBy(dx: 8, dy: 8)
                updateOutlineLayer(
                    rect: displayHighlightRect,
                    cornerRadius: 10,
                    lineWidth: 2
                )
                floatingLabelView.update(
                    text: "整个屏幕 · " + SelectionHintLayout.dimensions(bounds, in: bounds, bitmap: bitmap, backingScale: backingScale),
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
        // In a cramped viewport suppress the moving label before it hides the sample.
        let blocked = lens.map { target.intersects($0) } ?? false
        if floatingLabelView.isHidden != blocked { floatingLabelView.isHidden = blocked }
        if lastRender?.selection != nil, secondaryHintView == nil, let hostView {
            let hint = SecondaryHintPillView(canSample: canSample, mode: mode)
            hint.layer?.zPosition = 1
            hostView.addSubview(hint)
            secondaryHintView = hint
        }
        secondaryHintView?.position(for: lastRender?.selection?.rect, beside: target, in: bounds, avoiding: lens)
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

        innerOutlineLayer.borderWidth = 1
        innerOutlineLayer.borderColor = SelectionChromeStyle.innerContrastNSColor.cgColor
        outlineLayer.borderColor = accentCGColor
        brackets.attach(to: rootLayer)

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
        brackets.hide()
    }

    private func updateOutlineLayer(
        rect: CGRect,
        cornerRadius: CGFloat,
        lineWidth: CGFloat
    ) {
        let innerRect = rect.insetBy(dx: 1, dy: 1)
        if innerRect.width > 2, innerRect.height > 2 {
            innerOutlineLayer.frame = innerRect
            innerOutlineLayer.cornerRadius = max(1, cornerRadius - 1)
            innerOutlineLayer.isHidden = false
        } else {
            innerOutlineLayer.isHidden = true
        }

        let half = lineWidth / 2
        outlineLayer.frame = rect.insetBy(dx: -half, dy: -half)
        outlineLayer.borderWidth = lineWidth
        outlineLayer.cornerRadius = cornerRadius + half
        outlineLayer.isHidden = false

        brackets.place(in: rect)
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
