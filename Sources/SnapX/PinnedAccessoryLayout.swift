import CoreGraphics

enum PinControlLayout: Equatable {
    case minimal, compact, regular

    static func resolve(_ size: CGSize) -> Self {
        guard size.width >= 120, size.height >= 100 else { return .minimal }
        return size.width >= 240 ? .regular : .compact
    }

    static let button: CGFloat = 35
    static let spacing: CGFloat = 6
    static let inset: CGFloat = 6

    var size: CGSize {
        let buttons: CGFloat = switch self {
        case .regular: 5
        case .compact: 3
        case .minimal: 2
        }
        let divider: CGFloat = self == .regular ? 1 + Self.spacing : 0
        return CGSize(width: 2 * Self.inset + buttons * Self.button + (buttons - 1) * Self.spacing + divider,
                      height: 2 * Self.inset + Self.button)
    }
}

/// All frames are in AppKit screen coordinates. A child surface never changes the bitmap frame.
struct PinnedAccessoryLayout: Equatable {
    static let gap: CGFloat = 14
    static let handleSize = CGSize(width: 30, height: 30)
    static let inspectorSize = CGSize(width: 288, height: 142)
    static let feedbackSize = CGSize(width: 112, height: 34)

    let pin: CGRect
    let visible: CGRect
    let layout: PinControlLayout
    let toolbar: CGRect

    init(pin: CGRect, visible: CGRect) {
        self.pin = pin
        self.visible = visible
        let preferred = PinControlLayout.resolve(pin.size)
        if let frame = Self.exterior(preferred.size, around: pin, in: visible) {
            layout = preferred
            toolbar = frame
        } else {
            // A pin can fill the entire display. Only then allow a tiny, dismissible overlay.
            layout = .minimal
            toolbar = Self.exterior(layout.size, around: pin, in: visible)
                ?? Self.corner(layout.size, pin: pin, in: visible)
        }
    }

    var handle: CGRect {
        Self.exterior(Self.handleSize, around: pin, in: visible)
            ?? Self.corner(Self.handleSize, pin: pin, in: visible)
    }

    var inspector: CGRect {
        // Keep the primary row stationary, including when the rim changes underneath it.
        Self.exterior(Self.inspectorSize, around: toolbar, in: visible, avoiding: pin)
            ?? Self.exterior(Self.inspectorSize, around: pin, in: visible, avoiding: toolbar)
            ?? Self.exterior(Self.inspectorSize, around: toolbar, in: visible)
            ?? Self.corner(Self.inspectorSize, pin: pin, in: visible)
    }

    func feedback(avoiding controls: CGRect?) -> CGRect? {
        let exterior = Self.exterior(Self.feedbackSize, around: pin, in: visible, avoiding: controls)
            ?? controls.flatMap { Self.exterior(Self.feedbackSize, around: $0, in: visible, avoiding: pin) }
        // A full-display pin still needs copy/zoom feedback. Keep its two escape controls reachable.
        return exterior ?? controls.flatMap { Self.exterior(Self.feedbackSize, around: $0, in: visible) }
    }

    private static func exterior(_ size: CGSize, around anchor: CGRect, in screen: CGRect,
                                 avoiding obstacle: CGRect? = nil) -> CGRect? {
        let x = min(max((anchor.midX - size.width / 2).rounded(), screen.minX), screen.maxX - size.width)
        let y = min(max((anchor.midY - size.height / 2).rounded(), screen.minY), screen.maxY - size.height)
        let candidates = [
            CGPoint(x: x, y: anchor.minY - gap - size.height),
            CGPoint(x: x, y: anchor.maxY + gap),
            CGPoint(x: anchor.maxX + gap, y: y),
            CGPoint(x: anchor.minX - gap - size.width, y: y)
        ]
        for origin in candidates {
            let frame = CGRect(origin: origin, size: size)
            guard screen.contains(frame) else { continue }
            if let obstacle, frame.intersects(obstacle.insetBy(dx: -gap, dy: -gap)) { continue }
            return frame
        }
        return nil
    }

    private static func corner(_ size: CGSize, pin: CGRect, in screen: CGRect) -> CGRect {
        CGRect(x: max(screen.minX, min(pin.maxX, screen.maxX) - size.width - gap),
               y: max(screen.minY, min(pin.maxY, screen.maxY) - size.height - gap),
               width: size.width, height: size.height)
    }

    /// A slow crossing of the gap must work without covering the desktop with a click-eating window.
    static func bridges(_ point: CGPoint, from a: CGRect, to b: CGRect) -> Bool {
        guard !a.intersects(b), a.union(b).contains(point), !a.contains(point), !b.contains(point) else { return false }
        let vertical = max(a.minY, b.minY) - min(a.maxY, b.maxY)
        let horizontal = max(a.minX, b.minX) - min(a.maxX, b.maxX)
        if vertical > 0, vertical <= gap + 1, horizontal <= 0 {
            return point.y >= min(a.maxY, b.maxY) && point.y <= max(a.minY, b.minY)
        }
        return horizontal > 0 && horizontal <= gap + 1 && vertical <= 0
            && point.x >= min(a.maxX, b.maxX) && point.x <= max(a.minX, b.minX)
    }
}
