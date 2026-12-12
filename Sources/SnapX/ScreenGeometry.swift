import AppKit
import CoreGraphics

enum ScreenGeometry {
    static func desktopTopEdge(screens: [NSScreen] = NSScreen.screens) -> CGFloat? {
        screens.first?.frame.maxY
    }

    static func cocoaGlobalRect(fromCGGlobalRect rect: CGRect, desktopTopEdge: CGFloat? = nil) -> CGRect {
        let topEdge = desktopTopEdge ?? Self.desktopTopEdge() ?? rect.maxY
        return CGRect(
            x: rect.minX,
            y: topEdge - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    static func cocoaGlobalRect(for selection: ScreenSelection, screens: [NSScreen] = NSScreen.screens) -> CGRect? {
        guard let screen = screens.first(where: { $0.displayID != 0 && $0.displayID == selection.displayID }) else {
            return nil
        }

        return CGRect(
            x: screen.frame.minX + selection.rect.minX,
            y: screen.frame.maxY - selection.rect.maxY,
            width: selection.rect.width,
            height: selection.rect.height
        )
    }

    static func screenLocalFlippedPoint(fromCocoaGlobalPoint point: CGPoint, in screenFrame: CGRect) -> CGPoint {
        CGPoint(
            x: point.x - screenFrame.minX,
            y: screenFrame.maxY - point.y
        )
    }

    static func screenLocalFlippedRect(fromCocoaGlobalRect rect: CGRect, in screenFrame: CGRect) -> CGRect {
        CGRect(
            x: rect.minX - screenFrame.minX,
            y: screenFrame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    static func cocoaGlobalRect(fromScreenLocalFlippedRect rect: CGRect, in screenFrame: CGRect) -> CGRect {
        CGRect(
            x: screenFrame.minX + rect.minX,
            y: screenFrame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    static func screenLocalFlippedRect(
        fromCGGlobalRect rect: CGRect,
        in screenFrame: CGRect,
        desktopTopEdge: CGFloat?
    ) -> CGRect {
        let cocoaRect = cocoaGlobalRect(fromCGGlobalRect: rect, desktopTopEdge: desktopTopEdge)
        return screenLocalFlippedRect(fromCocoaGlobalRect: cocoaRect, in: screenFrame)
    }

    static func appKitPoint(fromTopLeftPoint point: CGPoint, canvasHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: canvasHeight - point.y)
    }

    static func appKitRect(fromTopLeftRect rect: CGRect, canvasHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: canvasHeight - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }
}
