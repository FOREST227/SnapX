import AppKit
import Foundation

@MainActor
enum PasteboardHelper {
    // Fail closed before clearing any contents, including explicitly
    // injected destinations. No clipboard data is needed to check the name.
    static func permitsWrite(to name: NSPasteboard.Name) -> Bool {
        #if SNAPX_ISOLATED_TESTS
        return name != .general
        #else
        return true
        #endif
    }

    @discardableResult
    static func copyImage(_ image: NSImage, to pasteboard: NSPasteboard = AppResources.clipboard) -> Bool {
        copyImages([image], to: pasteboard)
    }

    @discardableResult
    static func copyImages(_ images: [NSImage], to pasteboard: NSPasteboard = AppResources.clipboard) -> Bool {
        guard !images.isEmpty else { return false }
        guard permitsWrite(to: pasteboard.name) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects(images)
    }

    @discardableResult
    static func copyText(_ text: String, to pasteboard: NSPasteboard = AppResources.clipboard) -> Bool {
        guard permitsWrite(to: pasteboard.name) else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}

enum SystemSettingsNavigator {
    @MainActor
    static func openPrivacyPane(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
