import AppKit
import SwiftUI

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private struct CropDragSession {
    let edge: CropEdge
    let startPoint: CGPoint
    let originalRect: CGRect
    var adjustedRect: CGRect
}

struct ScreenshotEditorRootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var viewModel: ScreenshotEditorViewModel
    let layout: ScreenshotEditorLayout
    let allowsOnboardingHint: Bool
    let onClose: () -> Void
    let onDone: () -> Void
    let onPin: () -> Void
    let onSave: () -> Void
    let onExtractText: () -> Void

    @State private var draftRectangle: CGRect?
    @State private var draftHighlight: HighlightAnnotation?
    @State private var draftArrow: DraftArrow?
    @State private var draftArrowPoints: [CGPoint] = []
    @State private var draftLine: DraftLine?
    @State private var draftPenPoints: [CGPoint] = []
    @State private var draftMosaicPoints: [CGPoint] = []
    @State private var draftStepCenter: CGPoint?
    @State private var draftTextOrigin: CGPoint?
    @State private var draftText = ""
    @State private var isTextFieldFocused = false
    @State private var showToolShortcuts = false

    @State private var currentImageRect: CGRect
    @State private var cropDragSession: CropDragSession?
    @State private var draggingTextIndex: Int?
    @State private var selectedTextIndex: Int?
    @State private var editingTextIndex: Int?
    @State private var movedText: TextAnnotation?
    @State private var textEditorHeight: CGFloat = 40

    private var rectangleLineWidth: CGFloat { viewModel.strokeLineWidth }
    private var arrowLineWidth: CGFloat { viewModel.strokeLineWidth }
    private var lineLineWidth: CGFloat { viewModel.strokeLineWidth }
    private var penLineWidth: CGFloat { viewModel.strokeLineWidth }

    init(
        viewModel: ScreenshotEditorViewModel,
        layout: ScreenshotEditorLayout,
        allowsOnboardingHint: Bool = false,
        onClose: @escaping () -> Void,
        onDone: @escaping () -> Void,
        onPin: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onExtractText: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.layout = layout
        self.allowsOnboardingHint = allowsOnboardingHint
        self.onClose = onClose
        self.onDone = onDone
        self.onPin = onPin
        self.onSave = onSave
        self.onExtractText = onExtractText
        _currentImageRect = State(initialValue: layout.imageRect)
        viewModel.editorCropRect = layout.imageRect
    }

    private var isCropDragging: Bool { cropDragSession != nil }

    private var currentDisplayScale: CGFloat {
        max(currentImageRect.width / max(viewModel.image.size.width, 1), 0.01)
    }

    private var displayImageRect: CGRect {
        cropDragSession?.adjustedRect ?? currentImageRect
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Render fullScreenImage inside SwiftUI so macOS 26 .glassEffect capsules directly refract live screen pixels!
            if let fullImg = viewModel.cropInfo?.fullScreenImage {
                Image(nsImage: fullImg)
                    .resizable()
                    .frame(width: layout.screenSize.width, height: layout.screenSize.height)
                    .allowsHitTesting(false)
            }

            ScreenshotEditorBackdropView(
                screenSize: layout.screenSize,
                imageRect: displayImageRect
            )

            if let adjustRect = cropDragSession?.adjustedRect, let fullImg = viewModel.cropInfo?.fullScreenImage {
                Image(nsImage: fullImg)
                    .resizable()
                    .frame(width: layout.screenSize.width, height: layout.screenSize.height)
                    .mask(
                        Rectangle()
                            .frame(width: adjustRect.width, height: adjustRect.height)
                            .offset(
                                x: adjustRect.midX - layout.screenSize.width / 2,
                                y: adjustRect.midY - layout.screenSize.height / 2
                            )
                    )

                SelectionFrameChromeView(
                    size: adjustRect.size,
                    borderColor: SelectionChromeStyle.frameColor
                )
                .offset(x: adjustRect.minX, y: adjustRect.minY)
            }

            imageStage
                .frame(width: currentImageRect.width, height: currentImageRect.height)
                .overlay(alignment: .top) {
                    if let toast = viewModel.toast {
                        ToastView(message: toast.message, kind: toast.kind)
                            .padding(.top, 12)
                            .transition(toastTransition)
                            .id(toast.message)
                    }
                }
                .offset(x: currentImageRect.minX, y: currentImageRect.minY)

            if viewModel.canAdjustCrop {
                cropHandleOverlay
            }

            if showsSelectionStatusPill {
                editorSelectionStatusPill
                    .offset(
                        x: min(max(displayImageRect.minX, 14), max(14, layout.screenSize.width - 340)),
                        y: max(12, displayImageRect.minY - 38)
                    )
                    .allowsHitTesting(false)
            }

            // Row 1: Primary Optical Glass Capsule Bar (0pt Y-shift invariant)
            ScreenshotEditorToolbarView(
                viewModel: viewModel,
                onSelectTool: switchTool(to:),
                onUndo: { triggerEditingAction { viewModel.undoLastAnnotation() } },
                onRedo: { triggerEditingAction { viewModel.redoLastAnnotation() } },
                onExtractText: { triggerEditingAction(action: onExtractText) },
                onSave: { triggerEditingAction(action: onSave) },
                onPin: { triggerEditingAction(action: onPin) },
                onClose: {
                    discardDraftText()
                    onClose()
                },
                onDone: { triggerEditingAction(action: onDone) }
            )
            .fixedSize()
            .frame(width: layout.toolbarRect.width, height: layout.toolbarRect.height)
            .offset(x: layout.toolbarRect.minX, y: toolbarTop)

            // Row 2: Outer-Track Secondary Parameter Capsule (Inline Colors + Contextual Sliders, matches fusion_01)
            ScreenshotEditorSecondaryCapsuleView(
                viewModel: viewModel,
                hasActiveTextDraft: draftTextOrigin != nil,
                onCommitTextDraft: commitTextDraftIfNeeded
            )
            .fixedSize()
            .offset(x: layout.toolbarRect.minX, y: secondaryCapsuleTop)

            if showToolShortcuts {
                ToolShortcutsOverlay()
                    .transition(shortcutOverlayTransition)
                    .position(x: currentImageRect.midX, y: currentImageRect.midY)
            }
        }
        .frame(width: layout.screenSize.width, height: layout.screenSize.height)
        .background(Color.clear)
        .animation(viewModel.toast != nil ? AppMotion.enter(reduceMotion) : AppMotion.exit(reduceMotion), value: viewModel.toast)
        .animation(showToolShortcuts ? AppMotion.enter(reduceMotion) : AppMotion.exit(reduceMotion), value: showToolShortcuts)
        .animation(AppMotion.quick(reduceMotion), value: viewModel.activeTool)
        .onChange(of: viewModel.activeTool) {
            draftHighlight = nil
            draftArrow = nil
            draftArrowPoints = []
            viewModel.isColorPalettePresented = false
            showToolShortcuts = false
            commitTextDraftIfNeeded()
        }
        .onChange(of: viewModel.annotations.count) {
            showToolShortcuts = false
        }
        .onChange(of: currentImageRect) { _, rect in
            viewModel.editorCropRect = rect
        }
        .onChange(of: viewModel.restoredCropRect) { _, restored in
            if let restored {
                currentImageRect = restored
                viewModel.restoredCropRect = nil
            }
        }
        .task {
            guard allowsOnboardingHint else { return }
            let preferences = AppPreferences(defaults: AppResources.preferences)
            let shownCount = preferences.toolShortcutHintShownCount
            guard shownCount < 3 else { return }
            preferences.toolShortcutHintShownCount = shownCount + 1
            showToolShortcuts = true
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            showToolShortcuts = false
        }
    }

    // MARK: - Image Stage

    private var imageStage: some View {
        ZStack(alignment: .topLeading) {
            Image(nsImage: viewModel.image)
                .resizable()
                .frame(width: currentImageRect.width, height: currentImageRect.height)
                .opacity(isCropDragging ? 0.2 : 1)

            if hasVisibleMosaicContent && viewModel.pixelatedPreviewImage == nil {
                Color.black
                    .frame(width: currentImageRect.width, height: currentImageRect.height)
                    .mask(MosaicMaskView(annotations: viewModel.annotations, draftPoints: viewModel.solidRedaction ? [] : draftMosaicPoints,
                                         draftBrushSize: CGFloat(viewModel.mosaicBrushSize),
                                         imageSize: viewModel.image.size, displaySize: currentImageRect.size))
            }
            if let pixelatedPreviewImage = viewModel.pixelatedPreviewImage,
               hasVisibleMosaicContent {
                Image(nsImage: pixelatedPreviewImage)
                    .resizable()
                    .interpolation(.none)
                    .frame(width: currentImageRect.width, height: currentImageRect.height)
                    .mask(
                        MosaicMaskView(
                            annotations: viewModel.annotations,
                            draftPoints: viewModel.solidRedaction ? [] : draftMosaicPoints,
                            draftBrushSize: CGFloat(viewModel.mosaicBrushSize),
                            imageSize: viewModel.image.size,
                            displaySize: currentImageRect.size
                        )
                    )
            }

            if hasVisibleMosaicContent {
                Color.black.frame(width: currentImageRect.width, height: currentImageRect.height)
                    .mask(MosaicMaskView(annotations: viewModel.annotations,
                        draftPoints: viewModel.solidRedaction ? draftMosaicPoints : [],
                        draftBrushSize: CGFloat(viewModel.mosaicBrushSize),
                        imageSize: viewModel.image.size, displaySize: currentImageRect.size, solid: true))
            }

            ZStack(alignment: .topLeading) {
                ForEach(viewModel.annotations.compactMap { annotation -> HighlightAnnotation? in
                    if case let .highlight(stroke) = annotation { return stroke }
                    return nil
                }) { stroke in
                    HighlighterStrokeView(stroke: stroke, scale: currentDisplayScale)
                }
                if let draftHighlight {
                    HighlighterStrokeView(stroke: draftHighlight, scale: currentDisplayScale)
                }
            }
            .frame(width: currentImageRect.width, height: currentImageRect.height)
            .clipped()
            .allowsHitTesting(false)

            annotationOverlay.clipped()

            if viewModel.activeTool == .text {
                EditorTextInteraction(
                    onTap: { point, doubleClick in handleTextTap(at: point, doubleClick: doubleClick) },
                    onDrag: { start, current in updateTextDrag(from: start, to: current) },
                    onDragEnd: { finishTextDrag() }
                )
            } else {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(dragGesture)
                    .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                        handleTextTap(at: tap.location, doubleClick: true)
                    })
            }

            if let index = selectedTextIndex, editingTextIndex == nil,
               case let .text(text) = viewModel.annotations[safe: index] {
                let rect = TextAnnotationLayout.bounds(for: movedText ?? text, canvasSize: viewModel.image.size)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .frame(width: rect.width * currentDisplayScale, height: rect.height * currentDisplayScale)
                    .position(x: rect.midX * currentDisplayScale, y: rect.midY * currentDisplayScale)
                    .allowsHitTesting(false)
            }

            if let draftTextOrigin {
                draftTextEditor(at: draftTextOrigin)
            }
        }
        .overlay {
            if let scan = viewModel.ocrScan {
                OCRScanOverlay(scan: scan)
            }
        }
        .overlay((isCropDragging ? nil : selectionChrome)?.allowsHitTesting(false))
    }

    private var selectionChrome: some View {
        SelectionFrameChromeView(
            size: currentImageRect.size,
            borderColor: SelectionChromeStyle.frameColor
        )
    }

    // MARK: - Outer-Track Two-Layer Capsule Layout & Top Status Pill

    /// Main toolbar Y-coordinate is strictly anchored to layout.toolbarRect.minY (0pt jump across tool switches).
    private var toolbarTop: CGFloat {
        layout.toolbarRect.minY
    }

    /// Secondary capsule opens in the outer track away from the screenshot (below Row 1 by default;
    /// above Row 1 if Row 1 is positioned above the selection or near the bottom screen edge).
    private var secondaryCapsuleTop: CGFloat {
        let gap = ScreenshotEditorToolbarMetrics.secondaryTrackGap
        let subH = ScreenshotEditorToolbarMetrics.secondaryCapsuleHeight
        let toolbarIsAboveImage = layout.toolbarRect.maxY <= currentImageRect.minY + 2
        if toolbarIsAboveImage, toolbarTop - gap - subH >= 8 {
            return toolbarTop - gap - subH
        }
        let below = toolbarTop + layout.toolbarRect.height + gap
        if below + subH <= layout.screenSize.height - 8 {
            return below
        }
        return max(8, toolbarTop - gap - subH)
    }

    private var showsSelectionStatusPill: Bool {
        let toolbarOccupiesTopBand = layout.toolbarRect.maxY <= displayImageRect.minY + 4
        return displayImageRect.minY >= 46 && !toolbarOccupiesTopBand
    }

    private var editorSelectionStatusPill: some View {
        let ptW = Int(displayImageRect.width.rounded())
        let ptH = Int(displayImageRect.height.rounded())
        let pxW = Int(viewModel.image.cgImageRepresentation?.width ?? Int(viewModel.image.size.width))
        let pxH = Int(viewModel.image.cgImageRepresentation?.height ?? Int(viewModel.image.size.height))
        return HStack(spacing: 6) {
            Circle()
                .fill(AppPanelStyle.success)
                .frame(width: 7, height: 7)
            Text("\(ptW) × \(ptH) pt (\(pxW) × \(pxH) px)")
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.primary)
            Text("· 1–8 切换工具 · P 原位成钉")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(AppPanelStyle.secondaryText)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 6)
        .opticalGlassSurface(cornerRadius: 999, interactive: false)
    }

    private var toastTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6))
    }

    private var shortcutOverlayTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97))
    }

    // MARK: - Annotation Overlay

    private var annotationOverlay: some View {
        Canvas { context, _ in
            drawAnnotations(in: &context, annotations: viewModel.annotations.enumerated().compactMap { index, annotation in
                if index == editingTextIndex { return nil }
                if index == draggingTextIndex, let movedText { return .text(movedText) }
                return annotation
            })

            if let draftRectangle {
                let path = Path(AnnotationGeometry.roundedRectPath(
                    rect: draftRectangle,
                    cornerRadius: AnnotationGeometry.rectangleCornerRadius * currentDisplayScale
                ))
                context.stroke(
                    path,
                    with: .color(viewModel.selectedColor.swiftUIColor),
                    style: StrokeStyle(lineWidth: displayStrokeWidth(for: rectangleLineWidth))
                )
            }

            if let draftArrow {
                let path = arrowPath(
                    start: draftArrow.start,
                    end: draftArrow.end,
                    control: draftArrow.controlPoint,
                    lineWidth: arrowLineWidth
                )
                context.stroke(
                    path,
                    with: .color(viewModel.selectedColor.swiftUIColor),
                    style: StrokeStyle(
                        lineWidth: displayStrokeWidth(for: arrowLineWidth),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
            }

            if let draftLine {
                let path = Path(AnnotationGeometry.linePath(start: draftLine.start, end: draftLine.end))
                context.stroke(
                    path,
                    with: .color(viewModel.selectedColor.swiftUIColor),
                    style: StrokeStyle(
                        lineWidth: displayStrokeWidth(for: lineLineWidth),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
            }

            if !draftPenPoints.isEmpty {
                let path = Path(AnnotationGeometry.polylinePath(points: draftPenPoints))
                context.stroke(
                    path,
                    with: .color(viewModel.selectedColor.swiftUIColor),
                    style: StrokeStyle(
                        lineWidth: displayStrokeWidth(for: penLineWidth),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
            }

            if let draftStepCenter {
                drawStepBadge(
                    in: &context,
                    number: viewModel.nextStepNumber,
                    displayCenter: draftStepCenter,
                    color: viewModel.selectedColor,
                    radius: max(14 * currentDisplayScale, 11)
                )
            }
        }
        .frame(width: currentImageRect.width, height: currentImageRect.height)
    }

    // MARK: - Drag Gesture

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard draftTextOrigin == nil else { return }

                let start = clampedDisplayPoint(for: value.startLocation)
                let current = clampedDisplayPoint(for: value.location)

                switch viewModel.activeTool {
                case .rectangle:
                    draftRectangle = CGRect(
                        x: min(start.x, current.x),
                        y: min(start.y, current.y),
                        width: abs(current.x - start.x),
                        height: abs(current.y - start.y)
                    ).integral

                case .highlight:
                    if draftHighlight == nil {
                        draftHighlight = viewModel.makeHighlight(points: [displayPointToImagePoint(start)])
                    }
                    let point = displayPointToImagePoint(current)
                    if let last = draftHighlight?.points.last,
                       hypot(last.x - point.x, last.y - point.y) >= 1 {
                        draftHighlight?.points.append(point)
                    }

                case .arrow:
                    if draftArrowPoints.isEmpty { draftArrowPoints = [start] }
                    if let last = draftArrowPoints.last, hypot(last.x - current.x, last.y - current.y) >= 2 {
                        draftArrowPoints.append(current)
                    }
                    if draftArrowPoints.count > 256 {
                        draftArrowPoints = draftArrowPoints.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
                    }
                    let samples = draftArrowPoints.last == current ? draftArrowPoints : draftArrowPoints + [current]
                    draftArrow = DraftArrow(
                        start: start,
                        end: current,
                        controlPoint: CurvedArrowGeometry.controlPoint(for: samples).map { clampedDisplayPoint(for: $0) }
                    )

                case .line:
                    draftLine = DraftLine(start: start, end: current)

                case .pen:
                    if draftPenPoints.isEmpty { draftPenPoints = [start] }
                    if let last = draftPenPoints.last, hypot(last.x - current.x, last.y - current.y) >= 2 {
                        draftPenPoints.append(current)
                    }

                case .mosaic:
                    if draftMosaicPoints.isEmpty { draftMosaicPoints = [start] }
                    if let last = draftMosaicPoints.last, hypot(last.x - current.x, last.y - current.y) >= 2 {
                        draftMosaicPoints.append(current)
                    }

                case .stepCounter:
                    draftStepCenter = current

                case .text:
                    updateTextDrag(from: start, to: current)
                }
            }
            .onEnded { value in
                if draggingTextIndex != nil {
                    finishTextDrag()
                    return
                }

                let start = clampedDisplayPoint(for: value.startLocation)
                let end = clampedDisplayPoint(for: value.location)

                switch viewModel.activeTool {
                case .rectangle:
                    defer { draftRectangle = nil }
                    guard let draftRectangle, draftRectangle.width >= 8, draftRectangle.height >= 8 else { return }
                    viewModel.addAnnotation(.rectangle(RectangleAnnotation(
                        rect: displayRectToImageRect(draftRectangle),
                        color: viewModel.selectedColor,
                        lineWidth: rectangleLineWidth
                    )))

                case .highlight:
                    defer { draftHighlight = nil }
                    var stroke = draftHighlight ?? viewModel.makeHighlight(points: [displayPointToImagePoint(start)])
                    let point = displayPointToImagePoint(end)
                    if stroke.points.last != point { stroke.points.append(point) }
                    viewModel.addHighlight(stroke)

                case .arrow:
                    defer { draftArrow = nil; draftArrowPoints = [] }
                    guard hypot(end.x - start.x, end.y - start.y) >= 10 else { return }
                    let samples = draftArrowPoints.isEmpty ? [start, end] : (draftArrowPoints.last == end ? draftArrowPoints : draftArrowPoints + [end])
                    let control = CurvedArrowGeometry.controlPoint(for: samples).map { clampedDisplayPoint(for: $0) }
                    viewModel.addAnnotation(.arrow(ArrowAnnotation(
                        start: displayPointToImagePoint(start),
                        end: displayPointToImagePoint(end),
                        color: viewModel.selectedColor,
                        lineWidth: arrowLineWidth,
                        controlPoint: control.map(displayPointToImagePoint)
                    )))

                case .line:
                    defer { draftLine = nil }
                    guard hypot(end.x - start.x, end.y - start.y) >= 10 else { return }
                    viewModel.addAnnotation(.line(LineAnnotation(
                        start: displayPointToImagePoint(start),
                        end: displayPointToImagePoint(end),
                        color: viewModel.selectedColor,
                        lineWidth: lineLineWidth
                    )))

                case .pen:
                    defer { draftPenPoints = [] }
                    guard draftPenPoints.count >= 2 else { return }
                    viewModel.addAnnotation(.pen(PenAnnotation(
                        points: draftPenPoints.map(displayPointToImagePoint),
                        color: viewModel.selectedColor,
                        lineWidth: penLineWidth
                    )))

                case .mosaic:
                    defer { draftMosaicPoints = [] }
                    let points = draftMosaicPoints.isEmpty ? [start] : draftMosaicPoints
                    guard !points.isEmpty else { return }
                    viewModel.addMosaic(points: points.map(displayPointToImagePoint))

                case .stepCounter:
                    defer { draftStepCenter = nil }
                    viewModel.addStepCounter(at: displayPointToImagePoint(end))

                case .text:
                    break
                }
            }
    }

    private func updateTextDrag(from start: CGPoint, to current: CGPoint) {
        guard draftTextOrigin == nil, hypot(current.x - start.x, current.y - start.y) > 3 else { return }
        if draggingTextIndex == nil {
            draggingTextIndex = findTextAnnotation(near: displayPointToImagePoint(start), radius: 4 / currentDisplayScale)?.0
            selectedTextIndex = draggingTextIndex
        }
        if let index = draggingTextIndex, case let .text(original) = viewModel.annotations[safe: index] {
            movedText = TextAnnotation(
                origin: CGPoint(
                    x: max(0, min(viewModel.image.size.width - 20, original.origin.x + (current.x - start.x) / currentDisplayScale)),
                    y: max(0, min(viewModel.image.size.height - 20, original.origin.y + (current.y - start.y) / currentDisplayScale))
                ),
                text: original.text,
                color: original.color,
                fontSize: original.fontSize,
                isBold: original.isBold,
                isItalic: original.isItalic,
                isUnderline: original.isUnderline,
                maxWidth: original.maxWidth
            )
        }
    }

    private func finishTextDrag() {
        if let index = draggingTextIndex, let movedText, viewModel.annotations.indices.contains(index) {
            viewModel.annotations[index] = .text(movedText)
        }
        movedText = nil
        draggingTextIndex = nil
    }

    // MARK: - Tap Gesture

    private func handleTextTap(at point: CGPoint, doubleClick: Bool) {
        guard viewModel.activeTool == .text else {
            if doubleClick { triggerEditingAction(action: onDone) }
            return
        }
        if draftTextOrigin != nil {
            commitTextDraftIfNeeded()
            return
        }
        if let (index, text) = findTextAnnotation(near: displayPointToImagePoint(point), radius: 4 / currentDisplayScale) {
            selectedTextIndex = index
            guard doubleClick else { return }
            editingTextIndex = index
            viewModel.selectedColor = text.color
            viewModel.textFontSize = text.fontSize
            viewModel.textIsBold = text.isBold
            viewModel.textIsItalic = text.isItalic
            viewModel.textIsUnderline = text.isUnderline
            draftTextOrigin = imagePointToDisplayPoint(text.origin)
            draftText = text.text
        } else {
            selectedTextIndex = nil
            editingTextIndex = nil
            draftTextOrigin = clampedTextOrigin(for: point)
            draftText = ""
        }
        textEditorHeight = viewModel.textFontSize * currentDisplayScale + 8
        viewModel.hasActiveTextDraft = true
        isTextFieldFocused = true
    }

    private func findTextAnnotation(near point: CGPoint, radius: CGFloat) -> (Int, TextAnnotation)? {
        let canvasSize = viewModel.image.size
        for (index, annotation) in viewModel.annotations.enumerated().reversed() {
            if case let .text(text) = annotation,
               TextAnnotationLayout.bounds(for: text, canvasSize: canvasSize)
                   .insetBy(dx: -radius, dy: -radius)
                   .contains(point) {
                return (index, text)
            }
        }
        return nil
    }

    // MARK: - Annotation Drawing

    private func drawAnnotations(in context: inout GraphicsContext, annotations: [ScreenshotEditorAnnotation]) {
        for annotation in annotations {
            switch annotation {
            case let .rectangle(rectangle):
                let rect = imageRectToDisplayRect(rectangle.rect)
                let path = Path(AnnotationGeometry.roundedRectPath(
                    rect: rect,
                    cornerRadius: AnnotationGeometry.rectangleCornerRadius * currentDisplayScale
                ))
                context.stroke(
                    path,
                    with: .color(rectangle.color.swiftUIColor),
                    style: StrokeStyle(lineWidth: displayStrokeWidth(for: rectangle.lineWidth))
                )

            case .highlight, .mosaic:
                break

            case let .arrow(arrow):
                let path = arrowPath(
                    start: imagePointToDisplayPoint(arrow.start),
                    end: imagePointToDisplayPoint(arrow.end),
                    control: arrow.controlPoint.map(imagePointToDisplayPoint),
                    lineWidth: arrow.lineWidth
                )
                context.stroke(
                    path,
                    with: .color(arrow.color.swiftUIColor),
                    style: StrokeStyle(
                        lineWidth: displayStrokeWidth(for: arrow.lineWidth),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )

            case let .line(line):
                let path = Path(AnnotationGeometry.linePath(
                    start: imagePointToDisplayPoint(line.start),
                    end: imagePointToDisplayPoint(line.end)
                ))
                context.stroke(
                    path,
                    with: .color(line.color.swiftUIColor),
                    style: StrokeStyle(
                        lineWidth: displayStrokeWidth(for: line.lineWidth),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )

            case let .pen(pen):
                let path = Path(AnnotationGeometry.polylinePath(points: pen.points.map(imagePointToDisplayPoint)))
                context.stroke(
                    path,
                    with: .color(pen.color.swiftUIColor),
                    style: StrokeStyle(
                        lineWidth: displayStrokeWidth(for: pen.lineWidth),
                        lineCap: .round,
                        lineJoin: .round
                    )
                )

            case let .text(text):
                let fontSize = text.fontSize * currentDisplayScale
                let weight: Font.Weight = text.isBold ? .bold : .regular

                var textView = Text(text.text)
                    .font(Font.system(size: fontSize, weight: weight))
                if text.isItalic { textView = textView.italic() }
                if text.isUnderline { textView = textView.underline() }

                var resolvedText = context.resolve(textView)
                resolvedText.shading = .color(text.color.swiftUIColor)
                let width = TextAnnotationLayout.resolvedMaxWidth(for: text, canvasWidth: viewModel.image.size.width) * currentDisplayScale
                context.draw(
                    resolvedText,
                    in: CGRect(
                        origin: imagePointToDisplayPoint(text.origin),
                        size: CGSize(width: width, height: max(20, currentImageRect.height - text.origin.y * currentDisplayScale))
                    )
                )

            case let .stepCounter(step):
                drawStepBadge(
                    in: &context,
                    number: step.number,
                    displayCenter: imagePointToDisplayPoint(step.center),
                    color: step.color,
                    radius: max(step.radius * currentDisplayScale, 11)
                )
            }
        }
    }

    private func drawStepBadge(
        in context: inout GraphicsContext,
        number: Int,
        displayCenter: CGPoint,
        color: ScreenshotAnnotationColor,
        radius: CGFloat
    ) {
        let circleRect = CGRect(
            x: displayCenter.x - radius,
            y: displayCenter.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        let circlePath = Path(ellipseIn: circleRect)
        context.fill(circlePath, with: .color(color.swiftUIColor))

        let ringColor: Color = (color == .white || color == .yellow)
            ? Color.black.opacity(0.65)
            : Color.white.opacity(0.92)
        context.stroke(
            Path(ellipseIn: circleRect.insetBy(dx: -1, dy: -1)),
            with: .color(ringColor),
            lineWidth: max(2 * currentDisplayScale, 1.5)
        )

        let labelColor: Color = (color == .white || color == .yellow) ? .black : .white
        let fontSize = number >= 10 ? radius * 0.96 : radius * 1.12
        var resolved = context.resolve(
            Text("\(number)")
                .font(.system(size: fontSize, weight: .bold, design: .rounded).monospacedDigit())
        )
        resolved.shading = .color(labelColor)
        context.draw(resolved, at: displayCenter, anchor: .center)
    }

    private func arrowPath(start: CGPoint, end: CGPoint, control: CGPoint?, lineWidth: CGFloat) -> Path {
        Path(CurvedArrowGeometry.path(
            start: displayPointToImagePoint(start),
            end: displayPointToImagePoint(end),
            control: control.map(displayPointToImagePoint),
            lineWidth: lineWidth
        ))
        .applying(CGAffineTransform(scaleX: currentDisplayScale, y: currentDisplayScale))
    }

    // MARK: - Text Draft Management

    private func draftTextEditor(at origin: CGPoint) -> some View {
        let fontSize = max(viewModel.textFontSize * currentDisplayScale, 14)
        let width = max(24, min(320, currentImageRect.width - origin.x - 8))
        let height = max(24, min(textEditorHeight, currentImageRect.height - origin.y - 8))
        return InlineTextEditor(
            text: $draftText,
            fontSize: fontSize,
            fontWeight: viewModel.textIsBold ? .bold : .regular,
            isItalic: viewModel.textIsItalic,
            isUnderline: viewModel.textIsUnderline,
            textColor: NSColor(viewModel.selectedColor.swiftUIColor),
            focused: isTextFieldFocused,
            onCommit: { commitTextDraftIfNeeded() },
            onEscape: { discardDraftText() },
            onHeightChange: { textEditorHeight = $0 }
        )
        .frame(width: width, height: height)
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(Color.accentColor, lineWidth: 1)
                .padding(-3)
                .allowsHitTesting(false)
        )
        .position(x: origin.x + width / 2, y: origin.y + height / 2)
    }

    private func switchTool(to tool: ScreenshotEditorTool) {
        commitTextDraftIfNeeded()
        selectedTextIndex = nil
        viewModel.activeTool = tool
    }

    private func triggerEditingAction(action: () -> Void) {
        commitTextDraftIfNeeded()
        action()
    }

    private func commitTextDraftIfNeeded() {
        guard let draftTextOrigin else { return }
        defer {
            editingTextIndex = nil
            selectedTextIndex = nil
            self.draftTextOrigin = nil
            draftText = ""
            isTextFieldFocused = false
            viewModel.hasActiveTextDraft = false
        }

        let trimmedText = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            if let index = editingTextIndex, viewModel.annotations.indices.contains(index) {
                viewModel.annotations.remove(at: index)
            }
            return
        }

        let annotation = ScreenshotEditorAnnotation.text(TextAnnotation(
            origin: displayPointToImagePoint(draftTextOrigin),
            text: draftText,
            color: viewModel.selectedColor,
            fontSize: viewModel.textFontSize,
            isBold: viewModel.textIsBold,
            isItalic: viewModel.textIsItalic,
            isUnderline: viewModel.textIsUnderline,
            maxWidth: max(24, min(320, currentImageRect.width - draftTextOrigin.x - 8)) / currentDisplayScale
        ))
        if let index = editingTextIndex, viewModel.annotations.indices.contains(index) {
            viewModel.annotations[index] = annotation
        } else {
            viewModel.addAnnotation(annotation)
        }
    }

    private func discardDraftText() {
        editingTextIndex = nil
        selectedTextIndex = nil
        draftTextOrigin = nil
        draftText = ""
        isTextFieldFocused = false
        viewModel.hasActiveTextDraft = false
    }

    // MARK: - Crop Adjustment

    private var cropHandleOverlay: some View {
        CropHandleHitView(
            rect: displayImageRect,
            tolerance: EditorCropGeometry.hitTolerance
        )
        .gesture(cropDragGesture)
        .frame(width: layout.screenSize.width, height: layout.screenSize.height)
        .allowsHitTesting(viewModel.canAdjustCrop)
    }

    private var cropDragGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
            .onChanged { value in
                let point = value.startLocation
                if cropDragSession == nil {
                    viewModel.cancelTextExtraction()
                    commitTextDraftIfNeeded()
                    let targetRect = displayImageRect
                    cropDragSession = CropDragSession(
                        edge: EditorCropGeometry.hitEdge(at: point, in: targetRect),
                        startPoint: point,
                        originalRect: targetRect,
                        adjustedRect: targetRect
                    )
                }

                guard var session = cropDragSession else { return }
                let dx = value.location.x - session.startPoint.x
                let dy = value.location.y - session.startPoint.y
                session.adjustedRect = EditorCropGeometry.adjustedRect(
                    session.originalRect,
                    edge: session.edge,
                    dx: dx,
                    dy: dy,
                    screenSize: layout.screenSize
                )
                cropDragSession = session
            }
            .onEnded { _ in
                if let finalRect = cropDragSession?.adjustedRect {
                    applyCropAdjustment(finalRect)
                    currentImageRect = finalRect
                }
                cropDragSession = nil
            }
    }

    private func applyCropAdjustment(_ screenRect: CGRect) {
        guard viewModel.cropInfo != nil else { return }
        guard screenRect.width >= 8, screenRect.height >= 8 else { return }
        viewModel.recrop(newRect: screenRect, oldRect: currentImageRect)
    }

    // MARK: - Coordinate Conversion

    private func clampedDisplayPoint(for point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(point.x, 0), currentImageRect.width),
            y: min(max(point.y, 0), currentImageRect.height)
        )
    }

    private func clampedTextOrigin(for point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(point.x, 12), max(currentImageRect.width - 80, 12)),
            y: min(max(point.y, 12), max(currentImageRect.height - 40, 12))
        )
    }

    private func imagePointToDisplayPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * currentDisplayScale, y: point.y * currentDisplayScale)
    }

    private func displayPointToImagePoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / currentDisplayScale, y: point.y / currentDisplayScale)
    }

    private func imageRectToDisplayRect(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x * currentDisplayScale,
            y: rect.origin.y * currentDisplayScale,
            width: rect.width * currentDisplayScale,
            height: rect.height * currentDisplayScale
        )
    }

    private func displayRectToImageRect(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x / currentDisplayScale,
            y: rect.origin.y / currentDisplayScale,
            width: rect.width / currentDisplayScale,
            height: rect.height / currentDisplayScale
        )
    }

    private func displayStrokeWidth(for imageStrokeWidth: CGFloat) -> CGFloat {
        max(imageStrokeWidth * currentDisplayScale, 2)
    }

    private var hasVisibleMosaicContent: Bool {
        viewModel.annotations.contains { annotation in
            if case .mosaic = annotation { return true }
            return false
        } || !draftMosaicPoints.isEmpty
    }
}
