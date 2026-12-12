import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // Only the app composition root may opt into the user's on-disk history.
    private(set) lazy var appState = AppState(history: ScreenshotHistory(
        storageDirectory: ScreenshotHistory.defaultStorageDirectory(),
        isPersistenceEnabled: AppPreferences(defaults: AppResources.preferences).isHistoryDiskPersistenceEnabled
    ))
    private var statusBarController: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if SNAPX_ISOLATED_TESTS
        return
        #else
        AppResources.activate()
        installCrashHandlers()

        appState.configureApplication()
        statusBarController = StatusBarController(appState: appState)

        // Defer the crash-log prompt so the status bar is ready first
        DispatchQueue.main.async {
            checkForPreviousCrashLog()
        }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState.tearDown()
        statusBarController?.tearDown()
        statusBarController = nil
    }
}
