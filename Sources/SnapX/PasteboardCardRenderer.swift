import AppKit
import SwiftUI

/// Converts clipboard contents (Image, Finder image file URL, #HEX color code, or text/code snippet)
/// into a crisp NSImage ready to be pinned onto the desktop via Paste-to-Pin (⌘⇧V).
enum PasteboardCardRenderer {
    enum Payload {
        case image(NSImage)
        case colorSwatch(hex: String, color: NSColor)
        case textSnippet(String)
    }

    @MainActor
    static func extractPayload(from pasteboard: NSPasteboard = AppResources.clipboard) -> Payload? {
        // 1. Direct NSImage data on pasteboard
        if let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           let first = images.first,
           first.size.width >= 1, first.size.height >= 1 {
            return .image(first)
        }

        // 2. Copied image file URL (e.g. from Finder)
        if let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] {
            for url in urls {
                if let image = NSImage(contentsOf: url), image.size.width >= 1, image.size.height >= 1 {
                    return .image(image)
                }
            }
        }

        // 3. Color code (#RRGGBB / #RGB) or plain text / code snippet
        if let rawText = pasteboard.string(forType: .string) {
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let parsed = parseHexColor(trimmed) {
                return .colorSwatch(hex: parsed.normalizedHex, color: parsed.color)
            }
            return .textSnippet(rawText)
        }

        return nil
    }

    @MainActor
    static func renderImageForPinning(from pasteboard: NSPasteboard = AppResources.clipboard) -> NSImage? {
        guard let payload = extractPayload(from: pasteboard) else { return nil }
        switch payload {
        case let .image(image):
            return image
        case let .colorSwatch(hex, color):
            return renderColorSwatchCard(hex: hex, color: color)
        case let .textSnippet(text):
            return renderTextCard(text: text)
        }
    }

    static func parseHexColor(_ raw: String) -> (normalizedHex: String, color: NSColor)? {
        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = candidate.hasPrefix("#") ? String(candidate.dropFirst()) : candidate
        // Only treat standalone 6-char (with optional #) or #RGB strings as color swatches
        let expanded: String
        if candidate.hasPrefix("#"), stripped.count == 3, stripped.allSatisfy(\.isHexDigit) {
            expanded = stripped.map { "\($0)\($0)" }.joined()
        } else if stripped.count == 6, stripped.allSatisfy(\.isHexDigit), (candidate.hasPrefix("#") || stripped.uppercased() == stripped) {
            expanded = stripped
        } else {
            return nil
        }

        guard let value = UInt32(expanded, radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        let color = NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        return ("#" + expanded.uppercased(), color)
    }

    @MainActor
    static func renderColorSwatchCard(hex: String, color: NSColor) -> NSImage? {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let rInt = Int((srgb.redComponent * 255).rounded())
        let gInt = Int((srgb.greenComponent * 255).rounded())
        let bInt = Int((srgb.blueComponent * 255).rounded())

        let view = HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: srgb))
                .frame(width: 64, height: 64)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 5) {
                Text(hex)
                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.white)
                Text("sRGB(\(rInt), \(gInt), \(bInt))")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color(white: 0.78))
                Text("剪贴板色卡 · SnapX")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color(white: 0.56))
            }
            Spacer(minLength: 4)
        }
        .padding(14)
        .frame(width: 256, height: 92)
        .background(Color(red: 0.07, green: 0.10, blue: 0.15))

        let renderer = ImageRenderer(content: view)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2.0
        return renderer.nsImage
    }

    @MainActor
    static func renderTextCard(text: String) -> NSImage? {
        let normalizedLines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        let maxLines = 24
        let clippedLines = Array(normalizedLines.prefix(maxLines))
        let displayString = clippedLines.joined(separator: "\n")
            + (normalizedLines.count > maxLines ? "\n…（共 \(normalizedLines.count) 行）" : "")

        let looksLikeCode = text.contains("{") || text.contains("func ") || text.contains("let ")
            || text.contains("import ") || text.contains("->") || text.contains("    ")
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua

        let view = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: looksLikeCode ? "chevron.left.forwardslash.chevron.right" : "doc.text")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isDark ? Color(red: 0.22, green: 0.74, blue: 0.97) : Color(red: 0.01, green: 0.41, blue: 0.63))
                Text(looksLikeCode ? "代码参考贴纸" : "文本参考贴纸")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isDark ? Color(white: 0.75) : Color(white: 0.32))
                Spacer(minLength: 12)
                Text("\(normalizedLines.count) 行")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(isDark ? Color(white: 0.55) : Color(white: 0.45))
            }
            Divider()
                .overlay(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
            Text(displayString)
                .font(looksLikeCode
                      ? .system(size: 12.5, weight: .regular, design: .monospaced)
                      : .system(size: 13.5, weight: .regular))
                .lineSpacing(3.5)
                .foregroundStyle(isDark ? Color(white: 0.94) : Color(red: 0.06, green: 0.09, blue: 0.16))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(minWidth: 260, maxWidth: 520, alignment: .leading)
        .background(isDark ? Color(red: 0.08, green: 0.11, blue: 0.16) : Color(red: 0.99, green: 0.99, blue: 1.0))

        let renderer = ImageRenderer(content: view)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2.0
        return renderer.nsImage
    }
}
