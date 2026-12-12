import AppKit
import SnapXCore

@MainActor
enum RecognizedTextPresenter {
    private static var windowController: RecognizedTextWindowController?

    /// Detach only a standalone result. An editor owns and closes its child results.
    /// Keep the existing text view and selection, and never resurrect a closed or replaced result.
    static func suspendForCapture() -> (@MainActor () -> Void)? {
        guard let controller = windowController, let window = controller.window,
              window.parent == nil, window.isVisible else { return nil }
        window.orderOut(nil)
        return { [weak controller] in
            guard let controller, controller === windowController,
                  let window = controller.window, !window.isVisible, window.parent == nil else { return }
            window.orderFront(nil)
        }
    }

    static func present(text: String, parentWindow: NSWindow?) {
        present(
            result: VisionOCRResult(indentedText: text, mergedParagraphText: text, barcodes: []),
            parentWindow: parentWindow
        )
    }

    /// A superseded scan has no visible result. A newer clipboard owner requires an explicit copy.
    static func automaticCopyStatus(
        for result: VisionOCRResult,
        verdict: CopyIntent.Verdict,
        write: (String) -> Bool
    ) -> OCRCopyStatus? {
        guard !result.isEmpty else { return nil }
        switch verdict {
        case .discard: return nil
        case .manualOnly: return .ready
        case .mayWrite: return write(result.primaryClipboardText) ? .copied : .failed
        }
    }

    static func present(result: VisionOCRResult, parentWindow: NSWindow?, initialCopyStatus: OCRCopyStatus = .ready) {
        windowController?.close()

        let controller = RecognizedTextWindowController(result: result, initialCopyStatus: initialCopyStatus) {
            windowController = nil
        }
        windowController = controller
        controller.show(relativeTo: parentWindow)
    }
}
