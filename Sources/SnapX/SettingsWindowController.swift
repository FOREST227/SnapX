import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    init(appState: AppState) {
        let hostingView = NSHostingView(
            rootView: SettingsView(
                appState: appState,
                windowControlsInset: 36,
                usesGlassWindowChrome: true,
                usesTabbedToolbarLayout: true,
                fixedWidth: nil
            )
            .ignoresSafeArea(.container, edges: .top)
        )
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear

        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: AppPanelStyle.settingsIdealWidth, height: AppPanelStyle.settingsIdealHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        super.init(window: window)

        window.title = "SnapX 设置"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.contentMinSize = CGSize(width: AppPanelStyle.width, height: 420)
        window.contentMaxSize = CGSize(width: 780, height: CGFloat.greatestFiniteMagnitude)
        window.center()
        window.contentView = AppPanelStyle.makeWindowGlassRootView(wrapping: hostingView)
        window.delegate = self
        window.setFrameAutosaveName("SnapXSettingsWindowV4")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        if let window {
            let currentWidth = max(window.contentView?.bounds.width ?? AppPanelStyle.settingsIdealWidth, AppPanelStyle.settingsIdealWidth)
            let currentHeight = max(window.contentView?.bounds.height ?? AppPanelStyle.settingsIdealHeight, 460)
            window.setContentSize(CGSize(width: currentWidth, height: currentHeight))
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsWindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> SettingsWindowDragView { SettingsWindowDragView() }
    func updateNSView(_ view: SettingsWindowDragView, context: Context) {}
}

final class SettingsWindowDragView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}
