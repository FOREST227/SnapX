import AppKit

/// Only the running app opts into live resources. Test processes default to isolated services.
@MainActor
enum AppResources {
    private static var live = false
    private static let scratch = NSPasteboard.withUniqueName()
    private static let suite = "SnapX.Preview." + UUID().uuidString
    static var clipboard: NSPasteboard { live ? .general : scratch }
    static var preferences: UserDefaults {
        live ? .standard : UserDefaults(suiteName: suite)!
    }
    static var downloads: URL? {
        live ? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first : nil
    }
    static func activate() {
        #if !SNAPX_ISOLATED_TESTS
        live = true
        #endif
    }
}
