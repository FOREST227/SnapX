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
                .strokeBorder(Color.white.opacity(0.60), lineWidth: 1)
                .padding(1)

            RoundedRectangle(cornerRadius: SelectionChromeStyle.frameCornerRadius, style: .continuous)
                .stroke(borderColor, lineWidth: SelectionChromeStyle.frameLineWidth)

            // Tactile rounded L-corner brackets protruding slightly outside the 4 corners (matches fusion_01)
            Path { path in
                let out: CGFloat = 1.5
                let minX = -out
                let minY = -out
                let maxX = size.width + out
                let maxY = size.height + out
                let arm = min(SelectionChromeStyle.cornerBracketLength, min(size.width, size.height) * 0.35)
                guard arm >= 4 else { return }
                path.move(to: CGPoint(x: minX, y: minY + arm)); path.addLine(to: CGPoint(x: minX, y: minY)); path.addLine(to: CGPoint(x: minX + arm, y: minY))
                path.move(to: CGPoint(x: maxX - arm, y: minY)); path.addLine(to: CGPoint(x: maxX, y: minY)); path.addLine(to: CGPoint(x: maxX, y: minY + arm))
                path.move(to: CGPoint(x: minX, y: maxY - arm)); path.addLine(to: CGPoint(x: minX, y: maxY)); path.addLine(to: CGPoint(x: minX + arm, y: maxY))
                path.move(to: CGPoint(x: maxX - arm, y: maxY)); path.addLine(to: CGPoint(x: maxX, y: maxY)); path.addLine(to: CGPoint(x: maxX, y: maxY - arm))
            }
            .stroke(
                borderColor,
                style: StrokeStyle(
                    lineWidth: SelectionChromeStyle.cornerBracketWidth,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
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
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: 360)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.black.opacity(0.78))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.25), radius: 12, x: 0, y: 4)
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
                .fill(Color.black.opacity(0.72))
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
