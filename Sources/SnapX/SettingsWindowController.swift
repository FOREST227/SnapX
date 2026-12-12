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
        hostingView.sizingOptions = [.minSize]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = .clear

        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: PrismPaneLayout.settings.preferred),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        super.init(window: window)

        // Only the navigation surface supplies glass. Keep the scrolling body opaque.
        PrismPaneLayout.settings.configure(window, title: "SnapX 设置", content: hostingView)
        window.delegate = self
        window.setFrameAutosaveName("SnapXSettingsWindowV4")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        // Keep the size the user chose, including the one-column layout.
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
