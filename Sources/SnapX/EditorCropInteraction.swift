import CoreGraphics

enum CropEdge: Equatable {
    case topLeft, top, topRight
    case left, right
    case bottomLeft, bottom, bottomRight
    case move
}

enum EditorCropGeometry {
    static let handleSize: CGFloat = 8
    static let hitTolerance: CGFloat = 10
    static let minimumSize: CGFloat = 40

    static func hitEdge(
        at point: CGPoint,
        in rect: CGRect,
        handleSize: CGFloat = handleSize,
        tolerance: CGFloat = hitTolerance
    ) -> CropEdge {
        let handleRadius = tolerance + handleSize / 2
        let corners: [(CropEdge, CGPoint)] = [
            (.topLeft, CGPoint(x: rect.minX, y: rect.minY)),
            (.topRight, CGPoint(x: rect.maxX, y: rect.minY)),
            (.bottomLeft, CGPoint(x: rect.minX, y: rect.maxY)),
            (.bottomRight, CGPoint(x: rect.maxX, y: rect.maxY)),
        ]
        for (edge, center) in corners where hypot(point.x - center.x, point.y - center.y) <= handleRadius {
            return edge
        }

        let midpoints: [(CropEdge, CGPoint)] = [
            (.top, CGPoint(x: rect.midX, y: rect.minY)),
            (.bottom, CGPoint(x: rect.midX, y: rect.maxY)),
            (.left, CGPoint(x: rect.minX, y: rect.midY)),
            (.right, CGPoint(x: rect.maxX, y: rect.midY)),
        ]
        for (edge, center) in midpoints where hypot(point.x - center.x, point.y - center.y) <= handleRadius {
            return edge
        }

        if abs(point.y - rect.minY) <= tolerance, point.x >= rect.minX, point.x <= rect.maxX { return .top }
        if abs(point.y - rect.maxY) <= tolerance, point.x >= rect.minX, point.x <= rect.maxX { return .bottom }
        if abs(point.x - rect.minX) <= tolerance, point.y >= rect.minY, point.y <= rect.maxY { return .left }
        if abs(point.x - rect.maxX) <= tolerance, point.y >= rect.minY, point.y <= rect.maxY { return .right }

        return .move
    }

    static func adjustedRect(
        _ original: CGRect,
        edge: CropEdge,
        dx: CGFloat,
        dy: CGFloat,
        screenSize: CGSize,
        minSize: CGFloat = minimumSize
    ) -> CGRect {
        var minX = original.minX
        var minY = original.minY
        var maxX = original.maxX
        var maxY = original.maxY
        let screenW = screenSize.width
        let screenH = screenSize.height

        switch edge {
        case .topLeft:     minX += dx; minY += dy
        case .top:         minY += dy
        case .topRight:    maxX += dx; minY += dy
        case .left:        minX += dx
        case .right:       maxX += dx
        case .bottomLeft:  minX += dx; maxY += dy
        case .bottom:      maxY += dy
        case .bottomRight: maxX += dx; maxY += dy
        case .move:
            let newOriginX = max(0, min(original.minX + dx, screenW - original.width))
            let newOriginY = max(0, min(original.minY + dy, screenH - original.height))
            return CGRect(x: newOriginX, y: newOriginY, width: original.width, height: original.height).integral
        }

        if maxX - minX < minSize {
            switch edge {
            case .topLeft, .left, .bottomLeft: minX = maxX - minSize
            default: maxX = minX + minSize
            }
        }
        if maxY - minY < minSize {
            switch edge {
            case .topLeft, .top, .topRight: minY = maxY - minSize
            default: maxY = minY + minSize
            }
        }

        minX = max(0, minX)
        minY = max(0, minY)
        maxX = min(screenW, maxX)
        maxY = min(screenH, maxY)

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).integral
    }
}
