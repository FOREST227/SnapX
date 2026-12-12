import AppKit
import Foundation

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
