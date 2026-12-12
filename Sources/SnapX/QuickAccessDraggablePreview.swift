import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// AppKit NSView supporting multi-representation drag-and-drop (async PNG file promise + NSImage)
/// so WeChat, Feishu, browsers, and Finder all accept drops without blocking the main thread.
struct QuickAccessDraggablePreview: NSViewRepresentable {
    let image: NSImage
    let onDragStateChanged: (Bool) -> Void
    let onDragCompleted: () -> Void

    func makeNSView(context: Context) -> DraggableScreenshotThumbnailView {
        let view = DraggableScreenshotThumbnailView()
        view.image = image
        view.onDragStateChanged = onDragStateChanged
        view.onDragCompleted = onDragCompleted
        return view
    }

    func updateNSView(_ nsView: DraggableScreenshotThumbnailView, context: Context) {
        if nsView.image !== image { nsView.image = image }
        nsView.onDragStateChanged = onDragStateChanged
        nsView.onDragCompleted = onDragCompleted
    }
}

final class DraggableScreenshotThumbnailView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }
    var onDragStateChanged: ((Bool) -> Void)?
    var onDragCompleted: (() -> Void)?

    private var mouseDownPoint: CGPoint?
    private var didStartDrag = false
    private let filePromiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        let insetBounds = bounds
        let scale = min(insetBounds.width / image.size.width, insetBounds.height / image.size.height)
        let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let drawRect = CGRect(
            x: insetBounds.midX - drawSize.width / 2,
            y: insetBounds.midY - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint, let image else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 4 else { return }
        didStartDrag = true
        onDragStateChanged?(true)

        let promiseProvider = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: self)
        if let cgImage = image.cgImageRepresentation {
            promiseProvider.userInfo = DragImageBox(cgImage)
        }

        let dragItem = NSDraggingItem(pasteboardWriter: promiseProvider)
        let thumbSize = CGSize(width: min(160, bounds.width * 0.8), height: min(100, bounds.height * 0.8))
        dragItem.setDraggingFrame(CGRect(origin: CGPoint(x: current.x - thumbSize.width / 2, y: current.y - thumbSize.height / 2), size: thumbSize), contents: image)

        // Also place direct PNG image data onto the dragging pasteboard for chat apps that prefer raw image pasteboard types
        let session = beginDraggingSession(with: [dragItem], event: event, source: self)
        if let cgImage = image.cgImageRepresentation, let pngData = cgImage.pngData() {
            session.draggingPasteboard.setData(pngData, forType: .png)
        }
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        didStartDrag = false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        Task { @MainActor [weak self] in
            self?.onDragStateChanged?(false)
            if operation != [] {
                self?.onDragCompleted?()
            }
        }
    }

    nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "SnapX-\(formatter.string(from: Date())).png"
    }

    nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        filePromiseQueue
    }

    nonisolated func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let box = filePromiseProvider.userInfo as? DragImageBox,
              let data = box.cgImage.pngData() else {
            completionHandler(NSError(domain: "SnapXDragError", code: 1))
            return
        }
        do {
            try data.write(to: url, options: .atomic)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

private final class DragImageBox: NSObject, Sendable {
    let cgImage: CGImage
    init(_ cgImage: CGImage) { self.cgImage = cgImage }
}
