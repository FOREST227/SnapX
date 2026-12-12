import AppKit
import SwiftUI

@MainActor
final class RecognizedTextWindowController: NSWindowController, NSWindowDelegate {
    private let onClose: () -> Void

    convenience init(text: String, onClose: @escaping () -> Void) {
        self.init(
            result: VisionOCRResult(indentedText: text, mergedParagraphText: text, barcodes: []),
            onClose: onClose
        )
    }

    init(result: VisionOCRResult, initialCopyStatus: OCRCopyStatus = .ready, onClose: @escaping () -> Void) {
        self.onClose = onClose

        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: PrismPaneLayout.recognizedText.preferred),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        super.init(window: panel)
        configureWindow(panel, result: result, initialCopyStatus: initialCopyStatus)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func windowWillClose(_ notification: Notification) {
        if let window, let parent = window.parent {
            parent.removeChildWindow(window)
        }
        onClose()
    }

    func show(relativeTo parentWindow: NSWindow?) {
        guard let window else { return }

        if let parentWindow {
            parentWindow.addChildWindow(window, ordered: .above)
            if let screen = (parentWindow.screen ?? NSScreen.main)?.visibleFrame {
                let target = PrismPaneLayout.recognizedText.frame(near: parentWindow.frame, in: screen)
                window.setFrame(target, display: false)
            } else {
                window.center()
            }
            parentWindow.makeKey()
        } else {
            window.center()
        }

        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func configureWindow(_ window: NSPanel, result: VisionOCRResult, initialCopyStatus: OCRCopyStatus) {
        window.delegate = self
        window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true

        let host = NSHostingView(rootView: RecognizedTextView(result: result, initialCopyStatus: initialCopyStatus) { copied in
            ScreenshotEditorFileIO.copyTextToPasteboard(copied)
        }.ignoresSafeArea(.container, edges: .top))
        host.sizingOptions = [.minSize]
        host.wantsLayer = true
        host.layer?.backgroundColor = .clear
        PrismPaneLayout.recognizedText.configure(window, title: "提取到的文字",
                                                 content: AppPanelStyle.makeWindowGlassRootView(wrapping: host))
    }
}
