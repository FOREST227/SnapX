import SnapXCore
@preconcurrency import AppKit
import SwiftUI

enum ToastKind {
    case success
    case warning
}

struct ToastState: Equatable {
    let message: String
    let kind: ToastKind
}

/// One undo step: annotation history plus the image and crop frame so that
/// recropping is undoable too.
struct EditorSnapshot {
    let image: NSImage
    let annotations: [ScreenshotEditorAnnotation]
    let cropRect: CGRect?
    let outsideCrop: [ScreenshotEditorAnnotation]
}

@MainActor
final class ScreenshotEditorViewModel: ObservableObject {
    enum PointerInteraction { case drawing, cropping, movingText }
    enum OutputError: Error { case unfinishedEdit }

    // Transient pixels belong to the gesture until its successful end. In particular, never
    // publish the underlying unredacted bitmap while the preview already shows a mask.
    @Published private(set) var pointerInteraction: PointerInteraction?

    func beginInteraction(_ kind: PointerInteraction) {
        guard pointerInteraction == nil else { return }
        pointerInteraction = kind
        if isExtractingText { cancelTextExtraction() }
    }

    func endInteraction(_ kind: PointerInteraction) {
        guard pointerInteraction == kind else { return }
        pointerInteraction = nil
    }

    func cancelInteraction() {
        if let pointerInteraction { endInteraction(pointerInteraction) }
    }

    @Published var image: NSImage
    @Published var pixelatedPreviewImage: NSImage?

    let cropInfo: ScreenshotEditorCropInfo?
    let quickCopyResult: QuickAccessCopyResult?

    @Published var parametersExpanded = true

    func selectTool(_ tool: ScreenshotEditorTool) {
        guard pointerInteraction == nil else { return }
        if activeTool == tool {
            parametersExpanded.toggle()
        } else {
            activeTool = tool
            parametersExpanded = true
        }
    }

    @Published var activeTool: ScreenshotEditorTool = .rectangle {
        didSet {
            if activeTool == .mosaic, pixelatedPreviewImage == nil, previewTask == nil {
                generatePixelatedPreview(for: image)
            }
        }
    }
    @Published var selectedColor: ScreenshotAnnotationColor = .red
    @Published var strokeLineWidth: CGFloat = 4
    @Published var highlightOpacity: Double = 0.35
    @Published var highlightBrushSize: Double = 24
    @Published var solidRedaction = false
    @Published var mosaicBrushSize: Double = 28
    @Published var textFontSize: CGFloat = 24
    @Published var textIsBold: Bool = false
    @Published var textIsItalic: Bool = false
    @Published var textIsUnderline: Bool = false
    // Append is the common case. Retaining an array snapshot per stroke
    // forces a full copy on every mutation. Keep full snapshots only at
    // document boundaries (crop and arbitrary replacement/removal).
    private enum Edit<Payload> {
        case append(Payload)
        case snapshot(EditorSnapshot)
    }
    private var marks: [ScreenshotEditorAnnotation] = []
    // A live mark is owned by marks. Only an undone mark needs a full redo payload.
    private var undoStack: [Edit<UUID>] = []
    private var redoStack: [Edit<ScreenshotEditorAnnotation>] = []
    private var outsideCrop: [ScreenshotEditorAnnotation] = []
    private var stepCount = 0
    private var blurCount = 0
    // Compared only within this editor. Even undo/redo must invalidate in-flight OCR.
    private(set) var revision: UInt64 = 0
    // Use the same publisher as @Published without rediscovering it for every stroke.
    private lazy var markChanges = objectWillChange

    var annotations: [ScreenshotEditorAnnotation] {
        get { marks }
        set {
            undoStack.append(snapshot())
            if !redoStack.isEmpty { redoStack.removeAll() }
            replaceMarks(newValue)
        }
    }

    private func snapshot<Payload>(crop: CGRect? = nil) -> Edit<Payload> {
        .snapshot(EditorSnapshot(image: image, annotations: marks,
                                 cropRect: crop ?? editorCropRect, outsideCrop: outsideCrop))
    }

    private func count(_ mark: ScreenshotEditorAnnotation, delta: Int) {
        switch mark {
        case .stepCounter: stepCount += delta
        case .mosaic(let mask) where !mask.solid: blurCount += delta
        default: break
        }
    }

    private func replaceMarks(_ updated: [ScreenshotEditorAnnotation]) {
        marks = updated
        stepCount = 0
        blurCount = 0
        for mark in updated { count(mark, delta: 1) }
        didEdit()
    }

    private func didEdit() {
        markChanges.send()
        revision += 1
        if (blurCount > 0 || activeTool == .mosaic), pixelatedPreviewImage == nil, previewTask == nil {
            generatePixelatedPreview(for: image)
        }
    }

    var editorCropRect: CGRect = .zero
    @Published var restoredCropRect: CGRect?
    @Published private(set) var ocrScan: OCRScanTimeline?
    var isExtractingText: Bool { ocrScan != nil }
    @Published var toast: ToastState?
    @Published var hasActiveTextDraft = false

    private var toastDismissTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var previewGeneration = 0
    private let previewGenerator: @Sendable (NSImage) -> NSImage?

    init(
        image: NSImage,
        cropInfo: ScreenshotEditorCropInfo? = nil,
        quickCopyResult: QuickAccessCopyResult? = nil,
        previewGenerator: @escaping @Sendable (NSImage) -> NSImage? = { ScreenshotEditorRenderer.makePixelatedPreviewImage(for: $0) }
    ) {
        self.previewGenerator = previewGenerator
        self.image = image
        self.cropInfo = cropInfo
        self.quickCopyResult = quickCopyResult
        pixelatedPreviewImage = nil
    }

    private func generatePixelatedPreview(for image: NSImage) {
        let generator = previewGenerator
        let generation = previewGeneration
        previewTask = Task.detached(priority: .userInitiated) { @Sendable [weak self] in
            guard !Task.isCancelled else { return }
            let pixelated = generator(image)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.previewGeneration == generation else { return }
                self.pixelatedPreviewImage = pixelated
                self.previewTask = nil
            }
        }
    }

    var canUndo: Bool { pointerInteraction == nil && !undoStack.isEmpty }
    var canRedo: Bool { pointerInteraction == nil && !redoStack.isEmpty }
    var canAdjustCrop: Bool { cropInfo != nil }

    // Read the bitmap dimensions without rasterizing the image on each pointer event.
    func pixelSize(for proposedCrop: CGRect? = nil) -> CGSize {
        if let crop = proposedCrop, let original = cropInfo?.fullScreenImage {
            return ImageGeometry.pixels(crop, points: original.size, bitmap: original.screenshotPixelSize)?.size ?? .zero
        }
        return image.screenshotPixelSize
    }

    var nextStepNumber: Int { stepCount + 1 }

    func addStepCounter(at center: CGPoint) {
        addAnnotation(.stepCounter(StepCounterAnnotation(
            number: nextStepNumber,
            center: center,
            color: selectedColor
        )))
    }

    func addAnnotation(_ annotation: ScreenshotEditorAnnotation) {
        if !redoStack.isEmpty { redoStack.removeAll() }
        appendMark(annotation)
    }

    /// Reopening an existing label is not an edit. Preserve its wrapping, exact origin and ID
    /// until the text or formatting actually changes, even when the canvas is scaled.
    func textDraftHasChanges(_ text: String, editing index: Int?) -> Bool {
        guard let index, marks.indices.contains(index), case let .text(original) = marks[index] else {
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return original.text != text || original.color != selectedColor || original.fontSize != textFontSize ||
            original.isBold != textIsBold || original.isItalic != textIsItalic || original.isUnderline != textIsUnderline
    }

    func commitText(_ text: String, editing index: Int?, origin: CGPoint, maxWidth: CGFloat) {
        guard textDraftHasChanges(text, editing: index) else { return }
        let original: TextAnnotation?
        if let index {
            guard marks.indices.contains(index), case let .text(label) = marks[index] else { return }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                annotations.remove(at: index)
                return
            }
            original = label
        } else {
            original = nil
        }
        let label = TextAnnotation(origin: original?.origin ?? origin, text: text, color: selectedColor,
                                   fontSize: textFontSize, isBold: textIsBold, isItalic: textIsItalic,
                                   isUnderline: textIsUnderline, maxWidth: original == nil ? maxWidth : original?.maxWidth)
        if let index { annotations[index] = .text(label) }
        else { addAnnotation(.text(label)) }
    }

    private func appendMark(_ annotation: ScreenshotEditorAnnotation) {
        undoStack.append(.append(annotation.id))
        marks.append(annotation)
        count(annotation, delta: 1)
        didEdit()
    }

    func makeHighlight(points: [CGPoint]) -> HighlightAnnotation {
        HighlightAnnotation(
            points: points,
            color: selectedColor,
            opacity: CGFloat(highlightOpacity.isFinite ? min(max(highlightOpacity, 0), 1) : 0.35),
            brushSize: CGFloat(highlightBrushSize.isFinite ? min(max(highlightBrushSize, 8), 64) : 24)
        )
    }

    func addHighlight(points: [CGPoint]) { addHighlight(makeHighlight(points: points)) }

    func addHighlight(_ stroke: HighlightAnnotation) {
        guard !stroke.points.isEmpty else { return }
        addAnnotation(.highlight(stroke))
    }

    func addMosaic(points: [CGPoint]) {
        guard !points.isEmpty else { return }
        addAnnotation(.mosaic(MosaicAnnotation(
            solid: solidRedaction,
            points: points,
            brushSize: CGFloat(min(max(mosaicBrushSize, 8), 100))
        )))
    }

    func undoLastAnnotation() {
        guard canUndo, let change = undoStack.popLast() else { return }
        switch change {
        case .append(let id):
            let annotation = marks.removeLast()
            assert(annotation.id == id)
            count(annotation, delta: -1)
            redoStack.append(.append(annotation))
            didEdit()
        case .snapshot(let previous):
            redoStack.append(snapshot())
            restore(previous)
        }
    }

    func redoLastAnnotation() {
        guard canRedo, let change = redoStack.popLast() else { return }
        switch change {
        case .append(let mark): appendMark(mark)
        case .snapshot(let next):
            undoStack.append(snapshot())
            restore(next)
        }
    }

    private func restore(_ snapshot: EditorSnapshot) {
        if snapshot.image !== image {
            image = snapshot.image
            cancelTextExtraction()
            previewTask?.cancel()
            previewTask = nil
            previewGeneration += 1
            pixelatedPreviewImage = nil
        }
        outsideCrop = snapshot.outsideCrop
        replaceMarks(snapshot.annotations)
        if let rect = snapshot.cropRect {
            editorCropRect = rect
            restoredCropRect = rect
        }
    }

    func renderedImage() throws -> NSImage {
        guard pointerInteraction == nil, !hasActiveTextDraft else { throw OutputError.unfinishedEdit }
        return try ScreenshotEditorRenderer.render(image: image, annotations: annotations)
    }

    func beginTextExtraction() -> UUID {
        let scan = OCRScanTimeline(startedAt: ProcessInfo.processInfo.systemUptime)
        ocrScan = scan
        return scan.id
    }

    func finishTextExtractionScan(id: UUID, reduceMotion: Bool) async throws -> Bool {
        guard let scan = ocrScan, scan.id == id else { return false }
        if !reduceMotion {
            let remaining = max(0, scan.startedAt + OCRScanTimeline.duration - ProcessInfo.processInfo.systemUptime)
            try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
        }
        try Task.checkCancellation()
        guard ocrScan?.id == id else { return false }
        ocrScan = nil
        return true
    }

    func cancelTextExtraction() { ocrScan = nil }

    func recrop(newRect: CGRect, oldRect: CGRect? = nil) {
        guard let cropInfo else { return }
        guard let fullCG = cropInfo.fullScreenImage.cgImageRepresentation,
              let pixelRect = ImageGeometry.pixels(newRect, points: cropInfo.fullScreenImage.size,
                  bitmap: CGSize(width: fullCG.width, height: fullCG.height)),
              let croppedCG = fullCG.cropping(to: pixelRect) else { return }

        let editorCropRectBeforeChange = editorCropRect.isEmpty ? nil : editorCropRect
        let newImage = NSImage.screenshotCrop(croppedCG, pointSize: newRect.size)
        undoStack.append(snapshot(crop: oldRect))
        if !redoStack.isEmpty { redoStack.removeAll() }
        cancelTextExtraction()
        image = newImage
        editorCropRect = newRect
        previewTask?.cancel()
        previewTask = nil
        previewGeneration += 1
        pixelatedPreviewImage = nil

        // Preserve out-of-frame marks for expansion and history traversal.
        let previous = oldRect ?? (editorCropRectBeforeChange ?? cropInfo.selectionRect)
        let offset = CGSize(width: previous.minX - newRect.minX, height: previous.minY - newRect.minY)
        let canvas = CGRect(origin: .zero, size: newRect.size)
        var visible: [ScreenshotEditorAnnotation] = []
        var parked: [ScreenshotEditorAnnotation] = []
        for annotation in (annotations + outsideCrop).map({ $0.translated(by: offset) }) {
            let bounds: CGRect
            if case let .text(text) = annotation {
                bounds = TextAnnotationLayout.bounds(for: text, canvasSize: canvas.size)
            } else { bounds = annotation.canvasBounds }
            if bounds.intersects(canvas) { visible.append(annotation) }
            else { parked.append(annotation) }
        }
        outsideCrop = parked
        replaceMarks(visible)
    }

    func showToast(_ message: String, kind: ToastKind = .success, duration: TimeInterval = 1.8) {
        toastDismissTask?.cancel()
        toast = ToastState(message: message, kind: kind)

        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, duration) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.toast = nil
            }
        }
    }
}
