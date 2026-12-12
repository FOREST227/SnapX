import AppKit
import SwiftUI

@MainActor
final class ImageZoomState: ObservableObject {
    @Published var percent = 100
    weak var canvas: ZoomableImageCanvas?
    func fit() { canvas?.fit() }
    func actualSize() { canvas?.actualSize() }
    func zoom(_ factor: CGFloat) { canvas?.zoom(by: factor) }
}

typealias HistoryZoomState = ImageZoomState
typealias HistoryImageCanvas = ZoomableImageCanvas

struct ZoomableImageViewer: NSViewRepresentable {
    let image: NSImage
    let imageID: UUID
    var pixelSize: CGSize? = nil
    @ObservedObject var zoom: ImageZoomState
    var pinnedMode = false
    var cornerRadius: CGFloat = 6
    var onCommandScrollOpacityDelta: ((CGFloat) -> Void)? = nil

    func makeNSView(context: Context) -> ZoomableImageCanvas {
        let view = ZoomableImageCanvas()
        view.pinnedMode = pinnedMode
        view.onCommandScrollOpacityDelta = onCommandScrollOpacityDelta
        view.zoomState = zoom
        zoom.canvas = view
        if pinnedMode {
            view.wantsLayer = true
            view.layer?.cornerRadius = cornerRadius
            view.layer?.masksToBounds = true
        }
        view.setImage(image, id: imageID, pixelSize: pixelSize)
        return view
    }

    func updateNSView(_ view: ZoomableImageCanvas, context: Context) {
        view.onCommandScrollOpacityDelta = onCommandScrollOpacityDelta
        if pinnedMode, view.layer?.cornerRadius != cornerRadius {
            view.layer?.cornerRadius = cornerRadius
        }
        view.setImage(image, id: imageID, pixelSize: pixelSize)
    }
}

struct HistoryImageViewer: View {
    let item: HistoryItem
    let zoom: ImageZoomState
    var pinnedMode = false

    var body: some View {
        if let image = item.original {
            ZoomableImageViewer(image: image, imageID: item.id, pixelSize: item.pixelSize,
                                zoom: zoom, pinnedMode: pinnedMode)
        } else {
            ContentUnavailableView("原图不可用", systemImage: "photo.badge.exclamationmark",
                                   description: Text("无法读取这张截图，其他历史记录不受影响。"))
        }
    }
}

/// A pixel-aware viewport: scale 1 means one image pixel per display pixel.
final class ZoomableImageCanvas: NSView {
    weak var zoomState: ImageZoomState?
    var pinnedMode = false
    var onCommandScrollOpacityDelta: ((CGFloat) -> Void)?
    private var inset: CGFloat { pinnedMode ? 0 : 16 }
    override var mouseDownCanMoveWindow: Bool { false }
    private var image: NSImage?
    private var imageID: UUID?
    private var pixelSize = CGSize(width: 1, height: 1)
    private(set) var scale: CGFloat = 1
    private(set) var fitted = true
    private(set) var pan = CGPoint.zero
    private var zoomNotificationPending = false
    private var dragOrigin: CGPoint?
    private var originalPan = CGPoint.zero

    override var isOpaque: Bool { pinnedMode }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var backingScale: CGFloat { window?.backingScaleFactor ?? 2 }
    private var baseSize: CGSize { CGSize(width: pixelSize.width / backingScale, height: pixelSize.height / backingScale) }
    private var fitScale: CGFloat {
        let horizontal = max(bounds.width - inset * 2, 1) / baseSize.width
        let vertical = max(bounds.height - inset * 2, 1) / baseSize.height
        // Pins cover their fixed viewport; history previews show the whole image.
        return max(0.001, pinnedMode ? max(horizontal, vertical) : min(horizontal, vertical))
    }

    private var imageRect: CGRect {
        let size = CGSize(width: baseSize.width * scale, height: baseSize.height * scale)
        return CGRect(
            x: (bounds.width - size.width) / 2 + pan.x,
            y: (bounds.height - size.height) / 2 + pan.y,
            width: size.width,
            height: size.height
        )
    }

    @MainActor
    func setImage(_ item: HistoryItem) {
        setImage(item.image, id: item.id, pixelSize: item.pixelSize)
    }

    func setImage(_ newImage: NSImage, id: UUID = UUID(), pixelSize explicitPixelSize: CGSize? = nil) {
        guard imageID != id else { return }
        imageID = id
        image = newImage
        let resolvedSize = explicitPixelSize ?? {
            let cg = newImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
            return cg.map { CGSize(width: $0.width, height: $0.height) } ?? newImage.size
        }()
        pixelSize = CGSize(width: max(1, resolvedSize.width), height: max(1, resolvedSize.height))
        fit()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateViewport()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if fitted && pan == .zero { fit() } else { updateViewport() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateViewport()
    }

    private var changingPinRim = false

    /// A rim change resizes the AppKit window and the SwiftUI padding in separate passes.
    /// Only the final content size is a real viewport. Fitting the intermediate size would
    /// permanently increase the minimum zoom and clamp the user's pan before layout settles.
    func withPinnedRimChange(_ change: () -> Void) {
        guard pinnedMode, !changingPinRim else { change(); return }
        changingPinRim = true
        defer {
            changingPinRim = false
            updateViewport()
        }
        change()
    }

    private func updateViewport() {
        guard !changingPinRim else { return }
        if pinnedMode {
            // Layout passes and viewport resizing must not silently recenter a pin.
            let next = max(scale, fitScale)
            let ratio = next / scale
            pan.x *= ratio
            pan.y *= ratio
            scale = next
            fitted = scale == fitScale
            clampPan()
            update()
        } else if fitted {
            fit()
        } else {
            clampPan()
            update()
        }
    }

    func fit() {
        fitted = true
        scale = fitScale
        pan = .zero
        update()
    }

    func actualSize() {
        if pinnedMode {
            zoom(by: max(1, fitScale) / scale)
            return
        }
        scale = 1
        fitted = false
        pan = .zero
        clampPan()
        update()
    }

    func zoom(by factor: CGFloat, at anchor: CGPoint? = nil) {
        guard factor.isFinite, factor > 0 else { return }
        let point = anchor ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let old = imageRect
        let minimum = pinnedMode ? fitScale : min(0.01, fitScale)
        let next = min(max(scale * factor, minimum), max(20, fitScale))
        let ratio = next / scale
        pan.x = point.x - bounds.midX - (point.x - old.midX) * ratio
        pan.y = point.y - bounds.midY - (point.y - old.midY) * ratio
        scale = next
        fitted = pinnedMode && next == fitScale
        clampPan()
        update()
    }

    private func clampPan() {
        let limitX = max(0, (baseSize.width * scale - bounds.width) / 2 + inset)
        let limitY = max(0, (baseSize.height * scale - bounds.height) / 2 + inset)
        pan.x = min(max(pan.x, -limitX), limitX)
        pan.y = min(max(pan.y, -limitY), limitY)
    }

    private func update() {
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        guard !zoomNotificationPending, let zoomState,
              zoomState.percent != Int((scale * 100).rounded()) else { return }
        zoomNotificationPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.zoomNotificationPending = false
            let percent = Int((self.scale * 100).rounded())
            if self.zoomState?.percent != percent { self.zoomState?.percent = percent }
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: imageRect.width > bounds.width || imageRect.height > bounds.height ? .openHand : .arrow)
    }

    override func draw(_ dirtyRect: NSRect) {
        if pinnedMode {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
        }
        guard let image else { return }
        let rect = imageRect
        NSGraphicsContext.saveGraphicsState()
        let visible = rect.intersection(bounds)
        guard !visible.isNull else { NSGraphicsContext.restoreGraphicsState(); return }
        visible.clip()
        if pinnedMode {
            NSColor.controlBackgroundColor.setFill()
            rect.fill()
        } else if fitted && min(rect.width, rect.height) > 48 {
            // Only round the fitted preview. Actual pixels and zoomed edges stay fully visible.
            NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12).addClip()
        }
        NSGraphicsContext.current?.imageInterpolation = !pinnedMode && scale >= 1 ? .none : .high
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
    }

    override func scrollWheel(with event: NSEvent) {
        // Hold ⌘ + Scroll on a pinned window to smoothly adjust its individual opacity for pixel overlay comparison.
        if pinnedMode, event.modifierFlags.contains(.command), let onCommandScrollOpacityDelta {
            let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.006 : event.scrollingDeltaY * 0.04
            onCommandScrollOpacityDelta(step)
            return
        }
        // Precision alone also describes smooth/high-resolution mouse wheels.
        let trackpadScroll = !event.phase.isEmpty || !event.momentumPhase.isEmpty
        if trackpadScroll {
            pan.x -= event.scrollingDeltaX
            pan.y += event.scrollingDeltaY
            clampPan(); update()
        } else {
            zoom(by: exp(event.scrollingDeltaY * 0.04), at: convert(event.locationInWindow, from: nil))
        }
    }

    override func magnify(with event: NSEvent) {
        zoom(by: max(0.1, 1 + event.magnification), at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if pinnedMode && event.modifierFlags.contains(.option) {
            dragOrigin = nil
            NSCursor.closedHand.push()
            defer { NSCursor.pop() }
            window?.performDrag(with: event)
            return
        }
        if event.clickCount == 2 {
            if fitted { actualSize() } else { fit() }
            return
        }
        dragOrigin = convert(event.locationInWindow, from: nil)
        originalPan = pan
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragOrigin else { return }
        let current = convert(event.locationInWindow, from: nil)
        pan = CGPoint(x: originalPan.x + current.x - dragOrigin.x, y: originalPan.y + current.y - dragOrigin.y)
        clampPan(); update()
    }

    override func mouseUp(with event: NSEvent) {
        if dragOrigin != nil { NSCursor.pop() }
        dragOrigin = nil
    }
}

struct HistoryKeyboardHandler: NSViewRepresentable {
    let action: (UInt16, NSEvent.ModifierFlags) -> Bool
    func makeNSView(context: Context) -> HistoryKeyView { HistoryKeyView() }
    func updateNSView(_ view: HistoryKeyView, context: Context) { view.action = action }
    static func dismantleNSView(_ view: HistoryKeyView, coordinator: ()) { view.removeMonitor() }
}

final class HistoryKeyView: NSView {
    var action: ((UInt16, NSEvent.ModifierFlags) -> Bool)?
    private var monitor: Any?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeMonitor()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window?.isKeyWindow == true,
                  !(self.window?.firstResponder is NSTextView) else { return event }
            return self.action?(event.keyCode, event.modifierFlags.intersection(.deviceIndependentFlagsMask)) == true ? nil : event
        }
    }
    func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
