import AppKit
import SwiftUI

// MARK: - Backdrop

struct ScreenshotEditorBackdropView: View {
    let screenSize: CGSize
    let imageRect: CGRect

    var body: some View {
        Canvas { context, size in
            var path = Path(CGRect(origin: .zero, size: size))
            path.addPath(Path(imageRect.insetBy(dx: -1, dy: -1)))

            context.fill(
                path,
                with: .color(Color.black.opacity(SelectionChromeStyle.dimOpacity)),
                style: FillStyle(eoFill: true)
            )
        }
        .frame(width: screenSize.width, height: screenSize.height)
    }
}

// MARK: - Selection Frame Chrome

struct SelectionFrameChromeView: View {
    let size: CGSize
    let borderColor: Color

    var body: some View {
        ZStack {
            // Inner high-contrast hairline so selection edges stay legible over bright/matching backgrounds
            RoundedRectangle(cornerRadius: max(1, SelectionChromeStyle.frameCornerRadius - 1), style: .continuous)
                .strokeBorder(Color(nsColor: SelectionChromeStyle.innerContrastNSColor), lineWidth: 1)
                .padding(1)

            RoundedRectangle(cornerRadius: SelectionChromeStyle.frameCornerRadius, style: .continuous)
                .stroke(borderColor, lineWidth: SelectionChromeStyle.frameLineWidth)

            // Tactile rounded L-corner brackets protruding slightly outside the 4 corners (matches fusion_01)
            if let brackets = SelectionChromeStyle.brackets(in: CGRect(origin: .zero, size: size)) {
                let path = Path(brackets)
                let width = SelectionChromeStyle.cornerBracketWidth
                path.stroke(Color(nsColor: SelectionChromeStyle.innerContrastNSColor),
                            style: StrokeStyle(lineWidth: width + 2, lineCap: .round, lineJoin: .round))
                path.stroke(.white, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

// MARK: - Crop Handle Hit Area

struct CropHandleHitView: View {
    let rect: CGRect
    let tolerance: CGFloat

    var body: some View {
        Canvas { _, _ in }
            .contentShape(hitShape, eoFill: true)
    }

    private var hitShape: Path {
        var path = Path()
        path.addRect(rect.insetBy(dx: -tolerance, dy: -tolerance))
        let inner = rect.insetBy(dx: tolerance, dy: tolerance)
        if inner.width > 0, inner.height > 0 {
            path.addRect(inner)
        }
        return path
    }
}

// MARK: - Mosaic Mask

struct MosaicMaskView: View {
    let annotations: [ScreenshotEditorAnnotation]
    let draftPoints: [CGPoint]
    let draftBrushSize: CGFloat
    let imageSize: CGSize
    let displaySize: CGSize
    var solid = false

    var body: some View {
        Canvas { context, _ in
            for annotation in annotations {
                guard case let .mosaic(mosaic) = annotation, mosaic.solid == solid else { continue }
                let displayPoints = mosaic.points.map(imagePointToDisplayPoint)
                let outline = AnnotationGeometry.strokedOutline(
                    points: displayPoints,
                    width: max(mosaic.brushSize * displayScale, 1)
                )
                context.fill(Path(outline), with: .color(.white))
            }

            if !draftPoints.isEmpty {
                let outline = AnnotationGeometry.strokedOutline(
                    points: draftPoints,
                    width: max(draftBrushSize * displayScale, 1)
                )
                context.fill(Path(outline), with: .color(.white))
            }
        }
        .frame(width: displaySize.width, height: displaySize.height)
    }

    private var displayScale: CGFloat {
        displaySize.width / max(imageSize.width, 1)
    }

    private func imagePointToDisplayPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * displayScale, y: point.y * displayScale)
    }
}

// MARK: - Toast

/// Feedback belongs to the display, even when the captured image is only 8 × 8 pt.
struct EditorToastLayout: Layout {
    let bounds: CGRect
    let image: CGRect
    let dock: CGRect
    let readout: CGRect?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: bounds.maxX, height: bounds.maxY))
    }

    func placeSubviews(in area: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let toast = subviews.first else { return }
        let proposal = ProposedViewSize(width: min(360, bounds.width), height: nil)
        let box = frame(for: toast.sizeThatFits(proposal))
        toast.place(at: CGPoint(x: area.minX + box.minX, y: area.minY + box.minY),
                    anchor: .topLeading, proposal: proposal)
    }

    func frame(for size: CGSize) -> CGRect {
        let width = min(bounds.width, size.width)
        let height = min(bounds.height, size.height)
        let x = min(bounds.maxX - width, max(bounds.minX, image.midX - width / 2))
        let obstructions = [dock, readout].compactMap { $0 }
        var positions = [image.minY + 12, bounds.minY, bounds.maxY - height]
        for rect in obstructions {
            positions += [rect.minY - height - 10, rect.maxY + 10]
        }
        let candidates = positions.map { y in
            CGRect(x: x, y: max(bounds.minY, min(y, bounds.maxY - height)), width: width, height: height)
        }
        // On an unusually short screen, yielding the meter is preferable to covering a button.
        return candidates.first { box in
            !obstructions.contains { $0.insetBy(dx: -6, dy: -6).intersects(box) }
        } ?? candidates.first { !dock.intersects($0) } ?? candidates[0]
    }
}

struct ToastView: View {
    let message: String
    var kind: ToastKind = .success

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: kind == .warning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(kind == .warning ? Color(nsColor: .systemYellow) : AppPanelStyle.success)

            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: 360)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(white: 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.25), radius: 12, x: 0, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message)
        .accessibilityIdentifier("SnapX.editor.feedback")
        .allowsHitTesting(false)
    }
}

// MARK: - Tool Shortcuts Overlay

struct ToolShortcutsOverlay: View {
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                shortcutItem(key: "1", tool: "线框")
                shortcutItem(key: "2", tool: "高亮")
                shortcutItem(key: "3", tool: "文字")
                shortcutItem(key: "4", tool: "箭头")
            }
            HStack(spacing: 12) {
                shortcutItem(key: "5", tool: "直线")
                shortcutItem(key: "6", tool: "画笔")
                shortcutItem(key: "7", tool: "马赛克")
                shortcutItem(key: "8", tool: "序号")
            }
            HStack(spacing: 12) {
                shortcutItem(key: "P", tool: "原位成钉")
                shortcutItem(key: "⌘Z", tool: "撤销")
                shortcutItem(key: "⇧⌘Z", tool: "重做")
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AppPanelStyle.hudSolidColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.white.opacity(0.1), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.3), radius: 20, x: 0, y: 8)
        .allowsHitTesting(false)
    }

    private func shortcutItem(key: String, tool: String) -> some View {
        HStack(spacing: 6) {
            Text(key)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .fixedSize()
                .padding(.horizontal, 5)
                .frame(minWidth: 22, minHeight: 22)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.2))
                )

            Text(tool)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
        }
    }
}
