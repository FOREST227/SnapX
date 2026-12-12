import AppKit
import SwiftUI

/// Keep the chromatic adaptation of the glass behind the controls. Otherwise
/// inactive labels can inherit a different appearance from their own icons.
extension View {
    func prismSidebar(width: CGFloat) -> some View {
        frame(width: width)
            .background {
                Color.clear.prismGlass(in: Rectangle())
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }
}

/// NSWindow uses desktop coordinates, including negative origins on secondary displays.
struct PrismPaneLayout {
    let preferred: CGSize
    let minimum: CGSize

    static let history = Self(preferred: CGSize(width: 948, height: 548), minimum: CGSize(width: 600, height: 400))
    static let settings = Self(preferred: CGSize(width: AppPanelStyle.settingsIdealWidth, height: AppPanelStyle.settingsIdealHeight),
                               minimum: CGSize(width: AppPanelStyle.width, height: 420))
    static let recognizedText = Self(preferred: CGSize(width: 672, height: 416), minimum: CGSize(width: 360, height: 280))

    func frame(near anchor: CGRect, in screen: CGRect) -> CGRect {
        let width = max(minimum.width, min(preferred.width, screen.width))
        let height = max(minimum.height, min(preferred.height, screen.height))
        let x = max(screen.minX, min(anchor.midX - width / 2, screen.maxX - width))
        let y = min(screen.maxY - height, max(anchor.midY - height / 2, screen.minY))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    @MainActor
    func configure(_ window: NSWindow, title: String, content: NSView) {
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.contentView = content
        window.contentMinSize = minimum
        if let screen = NSScreen.main?.visibleFrame {
            window.setFrame(frame(near: screen, in: screen), display: false)
        } else {
            window.setContentSize(preferred)
            window.center()
        }
        ThemeManager.shared.applyTheme(to: window)
    }
}
