import Combine
import AppKit
import Carbon.HIToolbox
import Foundation
import ServiceManagement
import SwiftUI

enum ScreenCapturePermissionStatus {
    case granted
    case needsPermission
}

@MainActor
final class AppState: ObservableObject {
    @Published private(set) var framedHotKeyConfiguration: HotKeyConfiguration
    @Published private(set) var displayHotKeyConfiguration: HotKeyConfiguration
    @Published private(set) var ocrHotKeyConfiguration: HotKeyConfiguration
    @Published private(set) var pasteToPinHotKeyConfiguration: HotKeyConfiguration
    @Published private(set) var historyHotKeyConfiguration: HotKeyConfiguration

    @Published private(set) var permissionStatus: ScreenCapturePermissionStatus = .needsPermission
    @Published private(set) var isAccessibilityPermissionGranted = false
    @Published private(set) var pinnedCount = 0
    @Published private(set) var arePinnedWindowsHidden = false
    @Published private(set) var pinOpacity = 1.0
    @Published private(set) var isMousePassthroughEnabled = false
    @Published private(set) var isLaunchAtLoginEnabled = false
    @Published private(set) var launchAtLoginStatusMessage = ""

    @Published var currentTheme: AppTheme {
        didSet {
            ThemeManager.shared.currentTheme = currentTheme
        }
    }

    @Published var captureTimingMode: CaptureTimingMode {
        didSet {
            captureCoordinator.captureTimingMode = captureTimingMode
            preferences.captureTimingMode = captureTimingMode
        }
    }

    @Published var postCaptureLandingMode: PostCaptureLandingMode {
        didSet {
            captureCoordinator.postCaptureLandingMode = postCaptureLandingMode
            preferences.postCaptureLandingMode = postCaptureLandingMode
        }
    }

    @Published var quickAccessDismissDuration: QuickAccessDismissDuration {
        didSet {
            captureCoordinator.quickAccessDismissDuration = quickAccessDismissDuration
            preferences.quickAccessDismissDuration = quickAccessDismissDuration
        }
    }

    @Published var pinnedStickerRimStyle: PinnedStickerRimStyle {
        didSet {
            pinnedWindowManager.setDefaultRimStyle(pinnedStickerRimStyle)
            preferences.pinnedStickerRimStyle = pinnedStickerRimStyle
        }
    }

    @Published var isOpticalLoupeEnabled: Bool {
        didSet {
            captureCoordinator.isOpticalLoupeEnabled = isOpticalLoupeEnabled
            preferences.isOpticalLoupeEnabled = isOpticalLoupeEnabled
        }
    }

    private var historyObservation: AnyCancellable?
    var isHistoryDiskPersistenceEnabled: Bool {
        get { history.isDiskPersistenceEnabled }
        set {
            history.setDiskPersistenceEnabled(newValue)
            preferences.isHistoryDiskPersistenceEnabled = history.isDiskPersistenceEnabled
        }
    }

    @Published var isEdgeSnappingEnabled: Bool {
        didSet {
            captureCoordinator.isEdgeSnappingEnabled = isEdgeSnappingEnabled
            preferences.isEdgeSnappingEnabled = isEdgeSnappingEnabled
        }
    }

    @Published private(set) var edgeSnappingRange: Double

    var dismissStatusPanel: (() -> Void)?

    let history: ScreenshotHistory
    private let preferences: AppPreferences
    private let permissionsManager = PermissionsManager()
    private let pinnedWindowManager = PinnedWindowManager()
    private let captureCoordinator: CaptureCoordinator
    private var hotKeyMonitors: [CaptureShortcutAction: GlobalHotKeyMonitor] = [:]
    private var isHotKeyRecordingActive = false
    private var settingsWindowController: SettingsWindowController?
    private var isConfigured = false

    init(defaults: UserDefaults = AppResources.preferences, history: ScreenshotHistory = .sessionOnly()) {
        self.history = history
        let preferences = AppPreferences(defaults: defaults)
        self.preferences = preferences
        self.captureCoordinator = CaptureCoordinator(pinnedWindowManager: pinnedWindowManager, history: history)

        framedHotKeyConfiguration = preferences.loadHotKeyConfiguration(for: .framed)
        displayHotKeyConfiguration = preferences.loadHotKeyConfiguration(for: .display)
        ocrHotKeyConfiguration = preferences.loadHotKeyConfiguration(for: .ocrCapture)
        pasteToPinHotKeyConfiguration = preferences.loadHotKeyConfiguration(for: .pasteToPin)
        historyHotKeyConfiguration = preferences.loadHotKeyConfiguration(for: .history)
        currentTheme = ThemeManager.shared.currentTheme

        let savedEdgeSnapping = preferences.isEdgeSnappingEnabled
        let savedTimingMode = preferences.captureTimingMode
        let savedSnapRange = preferences.edgeSnappingRange
        let savedLandingMode = preferences.postCaptureLandingMode
        let savedDismissDuration = preferences.quickAccessDismissDuration
        let savedRimStyle = preferences.pinnedStickerRimStyle
        let savedLoupe = preferences.isOpticalLoupeEnabled

        isEdgeSnappingEnabled = savedEdgeSnapping
        captureTimingMode = savedTimingMode
        edgeSnappingRange = savedSnapRange
        postCaptureLandingMode = savedLandingMode
        quickAccessDismissDuration = savedDismissDuration
        pinnedStickerRimStyle = savedRimStyle
        isOpticalLoupeEnabled = savedLoupe


        captureCoordinator.isEdgeSnappingEnabled = savedEdgeSnapping
        captureCoordinator.captureTimingMode = savedTimingMode
        captureCoordinator.edgeSnappingRange = CGFloat(savedSnapRange)
        captureCoordinator.postCaptureLandingMode = savedLandingMode
        captureCoordinator.quickAccessDismissDuration = savedDismissDuration
        captureCoordinator.isOpticalLoupeEnabled = savedLoupe
        pinnedWindowManager.setDefaultRimStyle(savedRimStyle)

        historyObservation = history.$isDiskPersistenceEnabled.dropFirst().sink { [weak self] _ in
            self?.objectWillChange.send()
        }

        permissionsManager.onStateChanged = { [weak self] captureStatus, accessibilityGranted in
            guard let self else { return }
            if self.permissionStatus != captureStatus {
                self.permissionStatus = captureStatus
            }
            if self.isAccessibilityPermissionGranted != accessibilityGranted {
                self.isAccessibilityPermissionGranted = accessibilityGranted
            }
        }

        pinnedWindowManager.onCountChanged = { [weak self] count in
            self?.pinnedCount = count
        }

        pinnedWindowManager.onVisibilityChanged = { [weak self] hidden in
            self?.arePinnedWindowsHidden = hidden
        }

        pinnedWindowManager.onReannotateRequested = { [weak self] image, sourceRect, finish in
            self?.captureCoordinator.presentEditorForExistingImage(image, sourceRect: sourceRect, onFinish: finish)
        }

        pinnedWindowManager.onExtractTextRequested = { [weak self] image in
            self?.captureCoordinator.performSilentOCR(on: image, presentWindowIfRich: true)
        }
    }

    var framedHotKeyDisplay: String { framedHotKeyConfiguration.displayString }
    var displayHotKeyDisplay: String { displayHotKeyConfiguration.displayString }
    var ocrHotKeyDisplay: String { ocrHotKeyConfiguration.displayString }
    var pasteToPinHotKeyDisplay: String { pasteToPinHotKeyConfiguration.displayString }
    var historyHotKeyDisplay: String { historyHotKeyConfiguration.displayString }

    var hotKeySummaryDisplay: String {
        "\(framedHotKeyDisplay) / \(displayHotKeyDisplay)"
    }

    func setEdgeSnappingRange(_ value: Double) {
        let normalized = EdgeSnapRange.normalized(value)
        edgeSnappingRange = normalized
        captureCoordinator.edgeSnappingRange = CGFloat(normalized)
        preferences.edgeSnappingRange = normalized
    }

    func configureApplication() {
        guard !isConfigured else { return }
        isConfigured = true

        NSApp.setActivationPolicy(.accessory)
        syncCaptureCoordinatorHotKeyHint()
        permissionsManager.startObserving()

        refreshPermissionStates()
        refreshLaunchAtLoginState()

        permissionsManager.requestMissingPermissionsOnLaunchIfNeeded()
        registerHotKeys()
    }

    func tearDown() {
        hotKeyMonitors.values.forEach { $0.unregister() }
        hotKeyMonitors.removeAll()
        permissionsManager.tearDown()
    }

    func refreshPermissionStatus() {
        permissionsManager.refreshScreenCaptureStatus()
    }

    func refreshAccessibilityPermissionStatus() {
        permissionsManager.refreshAccessibilityStatus()
    }

    func refreshPermissionStates() {
        permissionsManager.refreshStates()
    }

    /// Test/preview hook for panel layout snapshots; not used by the app.
    func applyPanelPreviewState(permissionsGranted: Bool, pinnedCount: Int) {
        permissionsManager.applyPreviewState(granted: permissionsGranted)
        self.pinnedCount = pinnedCount
    }

    func requestScreenCaptureAccess() {
        dismissStatusPanel?()
        permissionsManager.requestScreenCaptureAccessFromUI()
    }

    func requestAccessibilityAccess() {
        dismissStatusPanel?()
        permissionsManager.requestAccessibilityAccessFromUI()
    }

    func startFramedCapture() {
        beginCaptureFlow {
            captureCoordinator.beginFramedSelectionMode()
        }
    }

    func startDisplayCapture() {
        beginCaptureFlow {
            captureCoordinator.beginDisplaySelectionMode()
        }
    }

    func startOCRCapture() {
        beginCaptureFlow {
            captureCoordinator.beginOCRSelectionMode()
        }
    }

    func pasteClipboardToPin(from pasteboard: NSPasteboard = AppResources.clipboard) {
        dismissStatusPanel?()
        guard let image = PasteboardCardRenderer.renderImageForPinning(from: pasteboard) else {
            NSSound.beep()
            FloatingToastHUD.shared.show(
                message: "剪贴板暂无可成钉的图片、色值或文本",
                symbol: "exclamationmark.triangle.fill",
                isWarning: true
            )
            return
        }
        pinnedWindowManager.pin(image: image)
    }

    func reannotateImage(_ image: NSImage, sourceRect: CGRect? = nil) {
        dismissStatusPanel?()
        captureCoordinator.presentEditorForExistingImage(image, sourceRect: sourceRect)
    }

    func extractTextFromImage(_ image: NSImage) {
        dismissStatusPanel?()
        captureCoordinator.performSilentOCR(on: image, presentWindowIfRich: true)
    }

    private func beginCaptureFlow(_ action: () -> Void) {
        dismissStatusPanel?()

        if permissionsManager.hasScreenCapturePermission || permissionsManager.requestScreenCapturePermission() {
            permissionsManager.refreshScreenCaptureStatus()
            action()
            return
        }

        permissionsManager.refreshScreenCaptureStatus()
    }

    func clearPinnedShots() {
        pinnedWindowManager.closeAll()
    }

    func togglePinnedVisibility() {
        guard pinnedCount > 0 else { return }
        pinnedWindowManager.setAllHidden(!arePinnedWindowsHidden)
    }

    func pinImage(_ image: NSImage, sourceRect: CGRect? = nil) {
        pinnedWindowManager.pin(image: image, sourceRect: sourceRect)
    }

    func updatePinOpacity(_ opacity: Double) {
        let normalizedOpacity = min(max(opacity, 0.25), 1)
        guard abs(pinOpacity - normalizedOpacity) > 0.001 else { return }

        pinOpacity = normalizedOpacity
        pinnedWindowManager.setOpacity(normalizedOpacity)
    }

    func setMousePassthroughEnabled(_ enabled: Bool) {
        guard isMousePassthroughEnabled != enabled else { return }

        isMousePassthroughEnabled = enabled
        pinnedWindowManager.setMousePassthrough(enabled)
    }

    func quit() {
        dismissStatusPanel?()
        NSApp.terminate(nil)
    }

    func openHistory() {
        dismissStatusPanel?()
        HistoryWindowController.present(appState: self)
    }

    func openSettings() {
        dismissStatusPanel?()
        refreshLaunchAtLoginState()
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController(appState: self)
        }
        settingsWindowController?.present()
    }

    func restart() {
        do {
            dismissStatusPanel?()
            try relaunchApplication()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                NSApp.terminate(nil)
            }
        } catch {
            presentAlert(title: "无法重启 SnapX", message: error.localizedDescription)
        }
    }

    func refreshLaunchAtLoginState() {
        let service = SMAppService.mainApp
        switch service.status {
        case .enabled:
            isLaunchAtLoginEnabled = true
            launchAtLoginStatusMessage = "已启用开机启动。"

        case .requiresApproval:
            isLaunchAtLoginEnabled = true
            launchAtLoginStatusMessage = "已请求启用，请前往“系统设置 > 通用 > 登录项”批准。"

        case .notRegistered:
            isLaunchAtLoginEnabled = false
            launchAtLoginStatusMessage = "未启用开机启动。"

        case .notFound:
            isLaunchAtLoginEnabled = false
            launchAtLoginStatusMessage = "当前运行环境不支持开机启动，请使用打包后的 .app。"

        @unknown default:
            isLaunchAtLoginEnabled = false
            launchAtLoginStatusMessage = "无法确认开机启动状态。"
        }
    }

    func setLaunchAtLoginEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            presentAlert(
                title: enabled ? "无法启用开机启动" : "无法关闭开机启动",
                message: error.localizedDescription
            )
        }

        refreshLaunchAtLoginState()
    }

    func updateHotKey(for action: CaptureShortcutAction, configuration: HotKeyConfiguration) throws {
        guard !configuration.modifiers.isEmpty else {
            throw HotKeyConfigurationError.missingModifiers
        }

        guard HotKeyKey.isSupported(keyCode: configuration.keyCode) else {
            throw HotKeyConfigurationError.unsupportedKey
        }

        let otherAction = CaptureShortcutAction.allCases.first { $0 != action && hotKeyConfiguration(for: $0) == configuration }
        if let otherAction {
            throw HotKeyConfigurationError.duplicateShortcut(actionTitle: otherAction.title)
        }

        let previousMonitor = hotKeyMonitors.removeValue(forKey: action)
        previousMonitor?.unregister()
        let monitor = makeHotKeyMonitor(for: action, configuration: configuration)
        switch monitor.register() {
        case let .failed(status):
            monitor.unregister()
            if let previousMonitor {
                _ = previousMonitor.register()
                hotKeyMonitors[action] = previousMonitor
            }
            throw HotKeyConfigurationError.registrationFailed(status: status)
        case .requiresAccessibilityPermission:
            refreshAccessibilityPermissionStatus()
        case .registered:
            break
        }

        setHotKeyConfiguration(configuration, for: action)
        preferences.saveHotKeyConfiguration(configuration, for: action)
        syncCaptureCoordinatorHotKeyHint()
        if isHotKeyRecordingActive {
            monitor.unregister()
        } else {
            hotKeyMonitors[action] = monitor
        }
    }

    func resetHotKey(for action: CaptureShortcutAction) throws {
        try updateHotKey(for: action, configuration: action.defaultConfiguration)
    }

    func setHotKeyRecordingActive(_ active: Bool) {
        isHotKeyRecordingActive = active
        if active {
            hotKeyMonitors.values.forEach { $0.unregister() }
            hotKeyMonitors.removeAll()
        } else {
            registerHotKeys()
        }
    }

    func hotKeyConfiguration(for action: CaptureShortcutAction) -> HotKeyConfiguration {
        switch action {
        case .framed:
            framedHotKeyConfiguration
        case .display:
            displayHotKeyConfiguration
        case .ocrCapture:
            ocrHotKeyConfiguration
        case .pasteToPin:
            pasteToPinHotKeyConfiguration
        case .history:
            historyHotKeyConfiguration
        }
    }

    private func registerHotKeys() {
        guard !isHotKeyRecordingActive else { return }
        hotKeyMonitors.values.forEach { $0.unregister() }
        hotKeyMonitors.removeAll()
        syncCaptureCoordinatorHotKeyHint()

        var requiresAccessibilityPermission = false
        var registrationFailureStatus: OSStatus?

        hotKeyMonitors = Dictionary(uniqueKeysWithValues: CaptureShortcutAction.allCases.map { action in
            let monitor = makeHotKeyMonitor(for: action, configuration: hotKeyConfiguration(for: action))
            switch monitor.register() {
            case .registered:
                break
            case .requiresAccessibilityPermission:
                requiresAccessibilityPermission = true
            case let .failed(status):
                registrationFailureStatus = status
            }
            return (action, monitor)
        })

        if let registrationFailureStatus {
            presentAlert(
                title: "无法注册全局快捷键",
                message: "系统未能完成快捷键注册，错误代码：\(registrationFailureStatus)。"
            )
        } else if requiresAccessibilityPermission {
            refreshAccessibilityPermissionStatus()
        }
    }

    private func handleHotKeyAction(_ action: CaptureShortcutAction) {
        guard !isHotKeyRecordingActive else { return }
        switch action {
        case .framed:
            startFramedCapture()
        case .display:
            startDisplayCapture()
        case .ocrCapture:
            startOCRCapture()
        case .pasteToPin:
            pasteClipboardToPin()
        case .history:
            openHistory()
        }
    }

    private func makeHotKeyMonitor(for action: CaptureShortcutAction, configuration: HotKeyConfiguration) -> GlobalHotKeyMonitor {
        GlobalHotKeyMonitor(
            identifier: action.hotKeyIdentifier,
            keyCode: configuration.keyCode,
            modifiers: configuration.modifiers
        ) { [weak self] in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleHotKeyAction(action)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleHotKeyAction(action)
                }
            }
        }
    }

    private func setHotKeyConfiguration(_ configuration: HotKeyConfiguration, for action: CaptureShortcutAction) {
        switch action {
        case .framed:
            framedHotKeyConfiguration = configuration
        case .display:
            displayHotKeyConfiguration = configuration
        case .ocrCapture:
            ocrHotKeyConfiguration = configuration
        case .pasteToPin:
            pasteToPinHotKeyConfiguration = configuration
        case .history:
            historyHotKeyConfiguration = configuration
        }
    }

    private func syncCaptureCoordinatorHotKeyHint() {
        captureCoordinator.framedHotKeyHint = framedHotKeyDisplay
    }

    private func relaunchApplication() throws {
        if Bundle.main.bundleURL.pathExtension == "app" {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-n", Bundle.main.bundleURL.path]
            try process.run()
            return
        }

        let executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        let process = Process()
        process.executableURL = executableURL
        process.arguments = Array(CommandLine.arguments.dropFirst())

        let currentDirectory = FileManager.default.currentDirectoryPath
        if !currentDirectory.isEmpty {
            process.currentDirectoryURL = URL(fileURLWithPath: currentDirectory, isDirectory: true)
        }

        try process.run()
    }

    private func presentAlert(title: String, message: String) {
        NSSound.beep()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好的")
        alert.runModal()
    }
}
