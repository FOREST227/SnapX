import AppKit
import CoreGraphics
@preconcurrency import CoreImage
@preconcurrency import CoreImage.CIFilterBuiltins

enum ScreenshotEditorRenderer {
    private static let ciContext = CIContext()

    enum RenderError: Error { case invalidCanvas, imageUnavailable, maskUnavailable }

    static func render(image: NSImage, annotations: [ScreenshotEditorAnnotation],
                       pixelate: (CGImage) -> CGImage? = makePixelatedCGImage) throws -> NSImage {
        guard !annotations.isEmpty else { return image }
        let size = image.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { throw RenderError.invalidCanvas }
        guard let source = image.cgImageRepresentation else { throw RenderError.imageUnavailable }
        let width = source.width, height = source.height
        // Standard images use nonlinear sRGB compositing to match the preview.
        // Preserve wide-gamut source profiles so unmarked P3 content is not clipped.
        guard let standardSpace = CGColorSpace(name: CGColorSpace.sRGB) else { throw RenderError.imageUnavailable }
        let colorSpace: CGColorSpace
        if let sourceSpace = source.colorSpace, sourceSpace.model == .rgb, sourceSpace.isWideGamutRGB {
            colorSpace = sourceSpace
        } else {
            colorSpace = standardSpace
        }
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            throw RenderError.imageUnavailable
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        context.interpolationQuality = .high
        image.draw(in: CGRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        let masks = annotations.compactMap { annotation -> MosaicAnnotation? in
            if case let .mosaic(stroke) = annotation { return stroke }
            return nil
        }
        if !masks.isEmpty {
            let pixelated = masks.contains { !$0.solid } ? pixelate(source) : nil
            try drawMosaics(masks, pixelatedImage: pixelated, in: context, size: size)
        }
        drawHighlights(annotations, in: context, size: size)
        drawVectors(annotations, in: context, size: size)
        guard let output = context.makeImage() else { throw RenderError.imageUnavailable }
        return NSImage(cgImage: output, size: size)
    }

    static func makePixelatedPreviewImage(for image: NSImage) -> NSImage? {
        guard let cgImage = image.cgImageRepresentation,
              let pixelatedCGImage = makePixelatedCGImage(for: cgImage) else {
            return nil
        }
        return NSImage(cgImage: pixelatedCGImage, size: image.size)
    }

    private static func makePixelatedCGImage(for cgImage: CGImage) -> CGImage? {
        let ciImage = CIImage(cgImage: cgImage)
        let filter = CIFilter.pixellate()
        filter.inputImage = ciImage
        filter.scale = 18

        guard let outputImage = filter.outputImage?.cropped(to: ciImage.extent) else {
            return nil
        }

        return ciContext.createCGImage(outputImage, from: outputImage.extent)
    }

    private static func topLeftToAppKitTransform(canvasHeight: CGFloat) -> CGAffineTransform {
        CGAffineTransform(translationX: 0, y: canvasHeight).scaledBy(x: 1, y: -1)
    }

    private static func drawMosaics(
        _ masks: [MosaicAnnotation],
        pixelatedImage: CGImage?,
        in context: CGContext,
        size: CGSize
    ) throws {
        var transform = topLeftToAppKitTransform(canvasHeight: size.height)
        // Solid strokes take precedence, even when later pixelation strokes overlap.
        for mosaic in masks.filter({ !$0.solid }) + masks.filter({ $0.solid }) {
            guard mosaic.solid || pixelatedImage != nil,
                  mosaic.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { throw RenderError.maskUnavailable }
            let outline = AnnotationGeometry.strokedOutline(points: mosaic.points, width: mosaic.brushSize)
            guard !outline.isEmpty, let flippedPath = outline.copy(using: &transform) else { throw RenderError.maskUnavailable }

            context.saveGState()
            context.addPath(flippedPath)
            if mosaic.solid {
                context.setFillColor(CGColor(gray: 0, alpha: 1))
                context.fillPath()
            } else if let pixelatedImage {
                context.clip()
                context.draw(pixelatedImage, in: CGRect(origin: .zero, size: size))
            }
            context.restoreGState()
        }
    }

    private static func drawHighlights(_ annotations: [ScreenshotEditorAnnotation], in context: CGContext, size: CGSize) {
        var transform = topLeftToAppKitTransform(canvasHeight: size.height)
        for annotation in annotations {
            guard case let .highlight(stroke) = annotation else { continue }
            let outline = HighlighterGeometry.outline(points: stroke.points, width: stroke.brushSize)
            guard let path = outline.copy(using: &transform) else { continue }
            context.saveGState()
            context.setBlendMode(stroke.color == .white ? .normal : .multiply)
            context.setFillColor(stroke.color.nsColor.withAlphaComponent(stroke.opacity).cgColor)
            context.addPath(path)
            context.fillPath()
            context.restoreGState()
        }
    }

    private static func drawVectors(
        _ annotations: [ScreenshotEditorAnnotation],
        in context: CGContext,
        size: CGSize
    ) {
        var transform = topLeftToAppKitTransform(canvasHeight: size.height)
        for annotation in annotations {
            switch annotation {
            case let .rectangle(rectangle):
                let appKitRect = ScreenGeometry.appKitRect(fromTopLeftRect: rectangle.rect, canvasHeight: size.height)
                let path = AnnotationGeometry.roundedRectPath(rect: appKitRect)
                context.setStrokeColor(rectangle.color.nsColor.cgColor)
                context.setLineWidth(rectangle.lineWidth)
                context.addPath(path)
                context.strokePath()

            case .highlight, .mosaic:
                break

            case let .arrow(arrow):
                let path = CurvedArrowGeometry.path(
                    start: arrow.start,
                    end: arrow.end,
                    control: arrow.controlPoint,
                    lineWidth: arrow.lineWidth
                )
                context.setStrokeColor(arrow.color.nsColor.cgColor)
                context.setLineWidth(arrow.lineWidth)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                if let converted = path.copy(using: &transform) { context.addPath(converted) }
                context.strokePath()

            case let .line(line):
                let path = AnnotationGeometry.linePath(start: line.start, end: line.end)
                context.setStrokeColor(line.color.nsColor.cgColor)
                context.setLineWidth(line.lineWidth)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                if let converted = path.copy(using: &transform) { context.addPath(converted) }
                context.strokePath()

            case let .pen(pen):
                let path = AnnotationGeometry.polylinePath(points: pen.points)
                context.setStrokeColor(pen.color.nsColor.cgColor)
                context.setLineWidth(pen.lineWidth)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                if let converted = path.copy(using: &transform) { context.addPath(converted) }
                context.strokePath()

            case let .text(text):
                let attributedText = NSAttributedString(
                    string: text.text,
                    attributes: TextAnnotationLayout.attributes(for: text)
                )
                let textHeight = max(size.height - text.origin.y - 8, text.fontSize + 12)
                let textRect = CGRect(
                    x: text.origin.x,
                    y: size.height - text.origin.y - textHeight,
                    width: TextAnnotationLayout.resolvedMaxWidth(for: text, canvasWidth: size.width),
                    height: textHeight
                )
                attributedText.draw(in: textRect)

            case let .stepCounter(step):
                let appKitCenter = CGPoint(x: step.center.x, y: size.height - step.center.y)
                let circleRect = CGRect(
                    x: appKitCenter.x - step.radius,
                    y: appKitCenter.y - step.radius,
                    width: step.radius * 2,
                    height: step.radius * 2
                )
                context.saveGState()
                context.setFillColor(step.color.nsColor.cgColor)
                context.fillEllipse(in: circleRect)
                let ringColor: NSColor = (step.color == .white || step.color == .yellow)
                    ? NSColor.black.withAlphaComponent(0.65)
                    : NSColor.white.withAlphaComponent(0.92)
                context.setStrokeColor(ringColor.cgColor)
                context.setLineWidth(2)
                context.strokeEllipse(in: circleRect.insetBy(dx: -1, dy: -1))
                context.restoreGState()

                let labelColor: NSColor = (step.color == .white || step.color == .yellow) ? .black : .white
                let fontSize = step.number >= 10 ? step.radius * 0.96 : step.radius * 1.12
                let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .center
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: labelColor,
                    .paragraphStyle: paragraph
                ]
                let label = NSAttributedString(string: "\(step.number)", attributes: attrs)
                let measured = label.size()
                let labelRect = CGRect(
                    x: appKitCenter.x - step.radius,
                    y: appKitCenter.y - measured.height / 2,
                    width: step.radius * 2,
                    height: measured.height
                )
                label.draw(in: labelRect)
            }
        }
    }
}

extension NSImage {
    var cgImageRepresentation: CGImage? {
        var proposedRect = CGRect(origin: .zero, size: size)
        if let cgImage = cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) {
            return cgImage
        }

        guard !representations.isEmpty,
              let tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffRepresentation) else {
            return nil
        }

        return bitmap.cgImage
    }

    var pngRepresentation: Data? {
        if let cgImage = cgImageRepresentation, let data = cgImage.pngData() {
            return data
        }

        guard !representations.isEmpty,
              let tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffRepresentation) else {
            return nil
        }

        return bitmap.representation(using: .png, properties: [:])
    }
}
