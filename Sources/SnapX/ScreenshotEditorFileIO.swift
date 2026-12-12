import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension CGImage {
    nonisolated func pngData() -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, self, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }
}

@MainActor
enum ScreenshotEditorFileIO {
    static func saveImageToDownloads(_ image: NSImage) throws -> URL {
        guard let downloadsURL = AppResources.downloads else {
            throw CocoaError(.fileNoSuchFile)
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"

        let baseName = "SnapX \(formatter.string(from: Date()))"
        var destinationURL = downloadsURL.appendingPathComponent(baseName).appendingPathExtension("png")
        var attempt = 1
        while FileManager.default.fileExists(atPath: destinationURL.path) {
            destinationURL = downloadsURL
                .appendingPathComponent("\(baseName) \(attempt)")
                .appendingPathExtension("png")
            attempt += 1
        }

        guard let pngData = image.pngRepresentation else {
            throw CocoaError(.fileWriteUnknown)
        }

        try pngData.write(to: destinationURL, options: .atomic)
        return destinationURL
    }

    static func copyTextToPasteboard(_ text: String, to pasteboard: NSPasteboard = AppResources.clipboard) -> Bool {
        PasteboardHelper.copyText(text, to: pasteboard)
    }
}

enum RecognizedTextPresenter {
    @MainActor
    private static var windowController: RecognizedTextWindowController?

    @MainActor
    static func present(text: String, parentWindow: NSWindow?) {
        present(
            result: VisionOCRResult(indentedText: text, mergedParagraphText: text, barcodes: []),
            parentWindow: parentWindow
        )
    }

    @MainActor
    static func present(result: VisionOCRResult, parentWindow: NSWindow?) {
        windowController?.close()

        let controller = RecognizedTextWindowController(result: result) {
            windowController = nil
        }
        windowController = controller
        controller.show(relativeTo: parentWindow)
    }
}
