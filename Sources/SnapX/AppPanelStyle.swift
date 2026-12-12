import AppKit
import SwiftUI

/// Native macOS 26 Liquid Glass design tokens & helpers (zero simulated glossy gradients).
enum AppPanelStyle {
    static let width: CGFloat = 320
    static let settingsIdealWidth: CGFloat = 668
    static let settingsIdealHeight: CGFloat = 488
    static let padding: CGFloat = 18
    static var accent: Color { .accentColor }

    /// WCAG AA verified Sky-700 (#0369A1) when an explicit optical-blue accent is needed.
    static let opticalPrimarySolid = Color(nsColor: NSColor(srgbRed: 3.0 / 255, green: 105.0 / 255, blue: 161.0 / 255, alpha: 1))
    static let opticalAccentBright = Color(nsColor: NSColor(srgbRed: 56.0 / 255, green: 189.0 / 255, blue: 248.0 / 255, alpha: 1))

    static var opticalHighlightText: Color {
        Color(nsColor: NSColor(name: "SnapXOpticalHighlightText") { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 96.0 / 255, green: 205.0 / 255, blue: 255.0 / 255, alpha: 1)
                : NSColor(srgbRed: 2.0 / 255, green: 116.0 / 255, blue: 178.0 / 255, alpha: 1)
        })
    }

    static var warning: Color { Color(nsColor: .systemOrange) }
    static var error: Color { Color(nsColor: .systemRed) }

    static var secondaryTextColor: NSColor {
        NSColor(name: "SnapXSecondaryText") { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 224.0 / 255, green: 232.0 / 255, blue: 242.0 / 255, alpha: 1)
                : NSColor(srgbRed: 28.0 / 255, green: 38.0 / 255, blue: 52.0 / 255, alpha: 1)
        }
    }
    static var secondaryText: Color { Color(nsColor: secondaryTextColor) }

    static var descriptionTextColor: NSColor {
        NSColor(name: "SnapXDescriptionText") { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 192.0 / 255, green: 204.0 / 255, blue: 220.0 / 255, alpha: 1)
                : NSColor(srgbRed: 51.0 / 255, green: 65.0 / 255, blue: 85.0 / 255, alpha: 1)
        }
    }
    static var descriptionText: Color { Color(nsColor: descriptionTextColor) }

    static var success: Color {
        Color(nsColor: NSColor(name: "SnapXSuccess") { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 52.0 / 255, green: 211.0 / 255, blue: 153.0 / 255, alpha: 1)
                : NSColor(srgbRed: 4.0 / 255, green: 120.0 / 255, blue: 87.0 / 255, alpha: 1)
        })
    }

    static let controlCornerRadius: CGFloat = 8
    static var controlBorder: Color { Color.primary.opacity(0.14) }
    static var controlFill: Color { Color.primary.opacity(0.06) }
    static var cardSurfaceFill: Color { Color.primary.opacity(0.045) }
    static var cardSurfaceBorder: Color { Color.primary.opacity(0.10) }

    /// High-contrast HUD backdrop for 120Hz CALayer readouts during live pointer capture.
    static let hudSolidNSColor = NSColor(srgbRed: 12.0 / 255, green: 18.0 / 255, blue: 28.0 / 255, alpha: 0.82)
    static let hudSolidColor = Color(nsColor: hudSolidNSColor)

    // Opaque Reduce-Transparency fallback endpoints (also verified by SettingsLayoutTests contrast checks)
    static func backgroundStart(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 18.0 / 255, green: 28.0 / 255, blue: 40.0 / 255, alpha: 1)
            : NSColor(srgbRed: 248.0 / 255, green: 250.0 / 255, blue: 252.0 / 255, alpha: 1)
    }

    static func backgroundEnd(isDark: Bool) -> NSColor {
        isDark
            ? NSColor(srgbRed: 10.0 / 255, green: 17.0 / 255, blue: 25.0 / 255, alpha: 1)
            : NSColor(srgbRed: 237.0 / 255, green: 242.0 / 255, blue: 247.0 / 255, alpha: 1)
    }

    static var backgroundStartColor: NSColor {
        NSColor(name: "SnapXBackgroundStart") { appearance in
            backgroundStart(isDark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        }
    }

    static var backgroundEndColor: NSColor {
        NSColor(name: "SnapXBackgroundEnd") { appearance in
            backgroundEnd(isDark: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        }
    }

    static var background: some View { PanelBackground() }
    static var glassBackground: some View { OpticalGlassWindowBackground() }

    /// Wraps an AppKit `NSView` (such as `NSHostingView`) directly as the `contentView` of a real macOS 26 `NSGlassEffectView`.
    @MainActor
    static func makeWindowGlassRootView(
        wrapping contentView: NSView,
        cornerRadius: CGFloat = 0,
        style: NSGlassEffectView.Style = .regular
    ) -> NSView {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            contentView.wantsLayer = true
            contentView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            return contentView
        }
        let glassView = NSGlassEffectView(frame: contentView.frame)
        glassView.style = style
        glassView.cornerRadius = cornerRadius
        glassView.autoresizingMask = [.width, .height]
        contentView.autoresizingMask = [.width, .height]
        contentView.frame = glassView.bounds
        glassView.contentView = contentView
        return glassView
    }
}

/// Critically damped utility motion timings (140–180ms entrances, 120ms exits).
enum AppMotion {
    static func enter(_ reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.18)
    }
    static func exit(_ reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.12)
    }
    static func quick(_ reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.16, 1, 0.3, 1, duration: 0.16)
    }
}

/// Unified Optical Cyan selection chrome geometry shared across capture overlay and in-place editor.
enum SelectionChromeStyle {
    static let dimOpacity: CGFloat = 0.44
    static var frameNSColor: NSColor {
        NSColor(name: "SnapXOpticalSelectionFrame") { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 56.0 / 255, green: 189.0 / 255, blue: 248.0 / 255, alpha: 1)
                : NSColor(srgbRed: 2.0 / 255, green: 132.0 / 255, blue: 199.0 / 255, alpha: 1)
        }
    }
    static var frameColor: Color { Color(nsColor: frameNSColor) }
    static let innerContrastNSColor = NSColor.white.withAlphaComponent(0.72)
    static let snappedEdgeNSColor = NSColor(srgbRed: 0.06, green: 0.85, blue: 0.45, alpha: 1)
    static let frameLineWidth: CGFloat = 1.6
    static let cornerBracketWidth: CGFloat = 3.6
    static let cornerBracketLength: CGFloat = 15.0
    static let frameCornerRadius: CGFloat = 3
}

// MARK: - Pure Native macOS 26 NSGlassEffectView & SwiftUI .glassEffect Wrappers

/// Pure AppKit `NSGlassEffectView` representable for window/sticker backdrops (zero manual fake gradients).
struct NativeLiquidGlassBackdropView: NSViewRepresentable {
    var cornerRadius: CGFloat = 0
    var clearStyle: Bool = false
    var tintColor: NSColor? = nil

    func makeNSView(context: Context) -> NSGlassEffectView {
        let glass = NSGlassEffectView()
        glass.style = clearStyle ? .clear : .regular
        glass.cornerRadius = cornerRadius
        glass.tintColor = tintColor
        return glass
    }

    func updateNSView(_ glass: NSGlassEffectView, context: Context) {
        glass.style = clearStyle ? .clear : .regular
        glass.cornerRadius = cornerRadius
        glass.tintColor = tintColor
    }
}

/// Pure Window Liquid Glass Background (falls back to opaque PanelBackground only when Reduce Transparency is on).
struct OpticalGlassWindowBackground: View {
    var cornerRadius: CGFloat = 0
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Group {
            if reduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                AppPanelStyle.background
            } else {
                NativeLiquidGlassBackdropView(cornerRadius: cornerRadius, clearStyle: false)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Pure SwiftUI `.glassEffect(...)` modifier for floating toolbars, HUD pills, and cards.
/// Zero fake gradients, zero simulated double borders — 100% genuine macOS 26 Solarium Liquid Glass!
struct NativeSwiftUIGlassSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat = 999
    var interactive: Bool = false
    var clearStyle: Bool = false
    var tint: Color? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let isOpaque = reduceTransparency || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let usesCapsule = cornerRadius >= 100

        if isOpaque {
            if usesCapsule {
                content
                    .background(Color(nsColor: .windowBackgroundColor), in: Capsule())
                    .overlay(Capsule().strokeBorder(AppPanelStyle.controlBorder, lineWidth: 1))
            } else {
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                content
                    .background(Color(nsColor: .windowBackgroundColor), in: shape)
                    .overlay(shape.strokeBorder(AppPanelStyle.controlBorder, lineWidth: 1))
            }
        } else {
            let base: Glass = clearStyle ? .clear : .regular
            let tinted: Glass = tint != nil ? base.tint(tint) : base
            let finalGlass: Glass = interactive ? tinted.interactive() : tinted

            if usesCapsule {
                content.glassEffect(finalGlass, in: .capsule)
            } else {
                content.glassEffect(finalGlass, in: .rect(cornerRadius: cornerRadius))
            }
        }
    }
}

/// Native macOS 26 Segmented Control (`Picker(.segmented)`), which on SDK 26+ renders Apple's genuine
/// sliding Liquid Glass droplet indicator!
struct OpticalInlinePillSelector<Item: Identifiable & Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    let title: (Item) -> String

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(items) { item in
                Text(title(item)).tag(item)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

extension View {
    func opticalGlassSurface(
        cornerRadius: CGFloat = 16,
        interactive: Bool = false,
        clearStyle: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(NativeSwiftUIGlassSurfaceModifier(
            cornerRadius: cornerRadius,
            interactive: interactive,
            clearStyle: clearStyle,
            tint: tint
        ))
    }

    func liquidGlassCard(cornerRadius: CGFloat = 14) -> some View {
        modifier(NativeSwiftUIGlassSurfaceModifier(
            cornerRadius: cornerRadius,
            interactive: false,
            clearStyle: false
        ))
    }

    func panelDescription(size: CGFloat = 12) -> some View {
        font(.system(size: size))
            .foregroundStyle(AppPanelStyle.descriptionText)
    }
}

private struct PanelBackground: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            PanelGradient(isDark: true)
            PanelGradient(isDark: false).opacity(scheme == .dark ? 0 : 1)
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: scheme)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PanelGradient: View {
    let isDark: Bool
    var body: some View {
        Canvas { context, size in
            let area = Path(CGRect(origin: .zero, size: size))
            let start = Color(nsColor: AppPanelStyle.backgroundStart(isDark: isDark))
            context.fill(area, with: .color(start))
            context.fill(area, with: .linearGradient(
                Gradient(colors: [start, Color(nsColor: AppPanelStyle.backgroundEnd(isDark: isDark)).opacity(0.95)]),
                startPoint: .zero, endPoint: CGPoint(x: AppPanelStyle.width, y: 720)))
        }
    }
}

struct PanelNeutralButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.07), in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.5)
    }
}

// Keep primary actions legible even when a glass panel isn't the key window.
struct OpticalActionStyle: ButtonStyle {
    enum Role { case primary, neutral, destructive }
    var role: Role = .neutral
    var height: CGFloat = 28
    var inset: CGFloat = 10
    var radius: CGFloat = 8
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    init(_ role: Role = .neutral, height: CGFloat = 28, inset: CGFloat = 10, radius: CGFloat = 8) {
        self.role = role
        self.height = height
        self.inset = inset
        self.radius = radius
    }

    func makeBody(configuration: Configuration) -> some View {
        let primary = role == .primary
        let destructive = role == .destructive
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let ink: Color = primary ? .white : (destructive ? AppPanelStyle.error : .primary)
        let base = primary ? AppPanelStyle.opticalPrimarySolid : (destructive ? AppPanelStyle.error.opacity(0.09) : AppPanelStyle.controlFill)
        return configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(ink)
            .lineLimit(1)
            .padding(.horizontal, inset)
            .frame(height: height)
            .background(base, in: shape)
            .overlay(shape.strokeBorder(ink.opacity(contrast == .increased ? 0.55 : (primary ? 0.22 : 0.11)), lineWidth: 1))
            .overlay(shape.fill(Color.black.opacity(configuration.isPressed ? 0.15 : 0)))
            .contentShape(shape)
            .modifier(MenuHoverHighlight(color: ink.opacity(enabled ? 0.08 : 0), radius: radius))
            .opacity(enabled ? 1 : 0.48)
            .animation(AppMotion.quick(reduceMotion), value: configuration.isPressed)
    }
}

enum OpticalFeedback: Equatable {
    case success(String)
    case warning(String)
    case failure(String)

    var message: String {
        switch self {
        case .success(let text), .warning(let text), .failure(let text): text
        }
    }
    var symbol: String {
        switch self {
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .failure: "xmark.octagon.fill"
        }
    }
    var tint: Color {
        switch self {
        case .success: AppPanelStyle.success
        case .warning: AppPanelStyle.warning
        case .failure: AppPanelStyle.error
        }
    }
}

struct MenuHoverHighlight: ViewModifier {
    let color: Color
    let radius: CGFloat
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .overlay {
                shape
                    .fill(isHovering ? color : .clear)
                    .allowsHitTesting(false)
            }
            .onHover { isHovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: isHovering ? 0.12 : 0.16), value: isHovering)
    }
}
