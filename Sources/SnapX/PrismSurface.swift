import AppKit
import SwiftUI

/// Keep the same hosted view (including selection, focus and scroll position)
/// when the user changes contrast, transparency or appearance while a window is open.
@MainActor
final class PrismWindowContent: NSView {
    private let content: NSView

    init(content: NSView, radius: CGFloat) {
        self.content = content
        super.init(frame: CGRect(origin: .zero, size: content.frame.size))
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = radius > 0
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        needsDisplay = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var fittingSize: NSSize { content.fittingSize }
    override var wantsUpdateLayer: Bool { true }
    @objc private func displayOptionsChanged() { needsDisplay = true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        let workspace = NSWorkspace.shared
        let opaque = workspace.accessibilityDisplayShouldReduceTransparency || workspace.accessibilityDisplayShouldIncreaseContrast
        layer?.backgroundColor = opaque ? NSColor.windowBackgroundColor.withAlphaComponent(1).cgColor : nil
    }
}

/// Restrict glass to chrome. The opaque mode changes the material in place so
/// a focused control isn't removed and reinserted when accessibility changes.
private struct PrismSurface<Outline: Shape>: ViewModifier {
    let shape: Outline
    let glass: Glass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let opaque = reduceTransparency || contrast == .increased
        content
            .background(opaque ? Color(nsColor: .windowBackgroundColor) : .clear, in: shape)
            .glassEffect(opaque ? .identity : glass, in: shape)
            .overlay {
                shape.stroke(opaque ? Color.primary.opacity(contrast == .increased ? 0.55 : 0.16) : .white.opacity(0.30),
                             lineWidth: opaque ? 1 : 0.7)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

extension View {
    func prismGlass(in shape: some Shape, glass: Glass = .regular) -> some View {
        modifier(PrismSurface(shape: shape, glass: glass))
    }
}

/// The app bundle supplies the production icon. SwiftPM previews have no .icns resources.
struct SnapXMark: View {
    private static let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        Group {
            if let icon = Self.icon {
                Image(nsImage: icon).resizable()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8).fill(.white)
                    Image(systemName: "viewfinder").font(.system(size: 23))
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                }.foregroundStyle(AppPanelStyle.opticalPrimarySolid)
            }
        }
        .frame(width: 34, height: 34).accessibilityHidden(true)
    }
}
