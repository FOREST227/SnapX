import AppKit
import CoreGraphics
import Foundation

enum HighlighterGeometry {
    /// One filled outline per mouse-down/up gesture keeps self-overlaps uniform.
    static func outline(points: [CGPoint], width: CGFloat) -> CGPath {
        AnnotationGeometry.strokedOutline(points: points, width: width)
    }
}

enum AnnotationGeometry {
    static let rectangleCornerRadius: CGFloat = 4

    static func strokedOutline(points: [CGPoint], width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        guard width.isFinite, width > 0 else { return path }
        var clean: [CGPoint] = []
        for point in points where point.x.isFinite && point.y.isFinite {
            if clean.last != point { clean.append(point) }
        }
        guard let first = clean.first else { return path }
        if clean.count == 1 {
            path.addEllipse(in: CGRect(x: first.x - width / 2, y: first.y - width / 2, width: width, height: width))
            return path
        }
        path.addLines(between: clean)
        return path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }

    static func roundedRectPath(rect: CGRect, cornerRadius: CGFloat = rectangleCornerRadius) -> CGPath {
        guard rect.width > 0, rect.height > 0 else { return CGMutablePath() }
        let clampedRadius = max(0, min(cornerRadius, min(rect.width, rect.height) / 2))
        return CGPath(roundedRect: rect, cornerWidth: clampedRadius, cornerHeight: clampedRadius, transform: nil)
    }

    static func linePath(start: CGPoint, end: CGPoint) -> CGPath {
        let path = CGMutablePath()
        path.move(to: start)
        path.addLine(to: end)
        return path
    }

    static func polylinePath(points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        return path
    }
}

enum TextAnnotationLayout {
    static func makeFont(size: CGFloat, weight: NSFont.Weight, isItalic: Bool) -> NSFont {
        let baseFont = NSFont.systemFont(ofSize: size, weight: weight)
        guard isItalic else { return baseFont }
        var traits = baseFont.fontDescriptor.symbolicTraits
        traits.insert(.italic)
        let descriptor = baseFont.fontDescriptor.withSymbolicTraits(traits)
        return NSFont(descriptor: descriptor, size: size) ?? baseFont
    }

    static func resolvedMaxWidth(for text: TextAnnotation, canvasWidth: CGFloat) -> CGFloat {
        let available = max(20, canvasWidth - text.origin.x - 8)
        return max(20, min(text.maxWidth ?? available, available))
    }

    static func attributes(
        for text: TextAnnotation,
        fontSize: CGFloat? = nil,
        color: NSColor? = nil
    ) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping

        let resolvedSize = fontSize ?? text.fontSize
        let resolvedColor = color ?? text.color.nsColor
        let font = makeFont(
            size: resolvedSize,
            weight: text.isBold ? .bold : .regular,
            isItalic: text.isItalic
        )

        var result: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: resolvedColor,
            .paragraphStyle: paragraph,
        ]
        if text.isUnderline {
            result[.underlineStyle] = NSUnderlineStyle.single.rawValue
            result[.underlineColor] = resolvedColor
        }
        return result
    }

    static func bounds(for text: TextAnnotation, canvasSize: CGSize) -> CGRect {
        let maxWidth = resolvedMaxWidth(for: text, canvasWidth: canvasSize.width)
        let measured = (text.text as NSString).boundingRect(
            with: CGSize(width: maxWidth, height: 10000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes(for: text)
        )
        return CGRect(
            origin: text.origin,
            size: CGSize(
                width: min(maxWidth, max(20, ceil(measured.width))),
                height: max(text.fontSize * 1.2, ceil(measured.height))
            )
        )
    }
}

enum CurvedArrowGeometry {
    /// Fit a single quadratic curve rather than copying small mouse jitters.
    static func controlPoint(for points: [CGPoint]) -> CGPoint? {
        let points = points.filter { $0.x.isFinite && $0.y.isFinite }
        guard let start = points.first, let end = points.last else { return nil }
        let dx = end.x - start.x, dy = end.y - start.y, length = hypot(dx, dy)
        guard length > 0.5 else { return nil }
        let ux = dx / length, uy = dy / length, nx = -uy, ny = ux
        let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        var distances: [CGFloat] = [0]
        var maxDeviation: CGFloat = 0
        for index in 1..<points.count {
            distances.append(distances.last! + hypot(points[index].x - points[index - 1].x, points[index].y - points[index - 1].y))
            maxDeviation = max(maxDeviation, abs((points[index].x - start.x) * nx + (points[index].y - start.y) * ny))
        }
        let gentleBend = min(length * 0.2, 120)
        guard maxDeviation > max(3, length * 0.02), let total = distances.last, total > 0 else {
            return CGPoint(x: middle.x + nx * gentleBend, y: middle.y + ny * gentleBend)
        }
        var sumX: CGFloat = 0, sumY: CGFloat = 0, denominator: CGFloat = 0
        for index in points.indices {
            let t = distances[index] / total, u = 1 - t, weight = 2 * t * u
            sumX += weight * (points[index].x - u * u * start.x - t * t * end.x)
            sumY += weight * (points[index].y - u * u * start.y - t * t * end.y)
            denominator += weight * weight
        }
        guard denominator > 0.001 else { return middle }
        let vx = sumX / denominator - middle.x, vy = sumY / denominator - middle.y
        let along = min(length * 0.25, max(-length * 0.25, vx * ux + vy * uy))
        let bend = min(length * 0.85, max(-length * 0.85, vx * nx + vy * ny))
        return CGPoint(x: middle.x + ux * along + nx * bend, y: middle.y + uy * along + ny * bend)
    }

    static func path(start: CGPoint, end: CGPoint, control: CGPoint?, lineWidth: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length > 0.5 else { return path }
        path.move(to: start)
        if let control { path.addQuadCurve(to: end, control: control) }
        else { path.addLine(to: end) }
        var tangent = CGPoint(x: end.x - (control?.x ?? start.x), y: end.y - (control?.y ?? start.y))
        if hypot(tangent.x, tangent.y) < 0.5 { tangent = CGPoint(x: end.x - start.x, y: end.y - start.y) }
        let angle = atan2(tangent.y, tangent.x)
        let head = min(max(lineWidth * 4.8, 12), length * 0.45)
        for offset in [-CGFloat.pi / 6, CGFloat.pi / 6] {
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x - cos(angle + offset) * head, y: end.y - sin(angle + offset) * head))
        }
        return path
    }
}
