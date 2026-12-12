import CoreGraphics

public enum ImageGeometry {
    /// Callers supply all rectangles in the same coordinate space.
    /// Ties must not depend on the order in which AppKit lists displays.
    public static func preferredDisplay(for rect: CGRect, among displays: [(id: UInt32, frame: CGRect)]) -> UInt32? {
        var bestID: UInt32?
        var bestArea: CGFloat = 0
        for (id, frame) in displays where id != 0 {
            let part = frame.intersection(rect)
            guard !part.isNull, !part.isEmpty else { continue }
            let area = part.width * part.height
            if area > bestArea || (area == bestArea && id < (bestID ?? .max)) {
                bestID = id
                bestArea = area
            }
        }
        return bestID
    }

    public static func fit(_ image: CGSize, in viewport: CGRect) -> CGRect? {
        guard image.width > 0, image.height > 0, !viewport.isEmpty else { return nil }
        let s = min(viewport.width / image.width, viewport.height / image.height)
        let w = image.width * s, h = image.height * s
        return CGRect(x: viewport.midX - w / 2, y: viewport.midY - h / 2, width: w, height: h)
    }

    public static func pixels(_ rect: CGRect, points: CGSize, bitmap: CGSize) -> CGRect? {
        guard points.width > 0, points.height > 0, bitmap.width > 0, bitmap.height > 0 else { return nil }
        let sx = bitmap.width / points.width, sy = bitmap.height / points.height
        let result = CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx,
                            height: rect.height * sy).integral.intersection(CGRect(origin: .zero, size: bitmap))
        return result.isEmpty ? nil : result
    }

    public static func translate(_ rect: CGRect, delta: CGSize, within bounds: CGRect) -> CGRect {
        let dx = min(max(delta.width, bounds.minX - rect.minX), bounds.maxX - rect.maxX)
        let dy = min(max(delta.height, bounds.minY - rect.minY), bounds.maxY - rect.maxY)
        return rect.offsetBy(dx: dx, dy: dy)
    }
}
