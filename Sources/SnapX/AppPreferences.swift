import Foundation

enum PostCaptureLandingMode: String, CaseIterable, Identifiable, Codable {
    case directAnnotate
    case quickAccessCard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .directAnnotate:
            "原地标注"
        case .quickAccessCard:
            "快捷卡片"
        }
    }

    var description: String {
        switch self {
        case .directAnnotate:
            "先编辑，完成或钉住时再复制。需要遮盖内容时建议选择此项。"
        case .quickAccessCard:
            "松手即复制原图并加入历史，右下角显示快捷卡片。"
        }
    }

    var icon: String {
        switch self {
        case .directAnnotate:
            "square.and.pencil"
        case .quickAccessCard:
            "pip.enter"
        }
    }
}

enum PinnedStickerRimStyle: String, CaseIterable, Identifiable, Codable {
    case adaptive
    case porcelainLight
    case obsidianDark
    case frameless

    var id: String { rawValue }

    var title: String {
        switch self {
        case .adaptive:
            "自适应边框"
        case .porcelainLight:
            "白瓷边（8 pt）"
        case .obsidianDark:
            "深曜边（8 pt）"
        case .frameless:
            "无框"
        }
    }

    var shortTitle: String {
        switch self {
        case .adaptive:
            "自适应"
        case .porcelainLight:
            "白瓷"
        case .obsidianDark:
            "深曜"
        case .frameless:
            "无框"
        }
    }

    var rimWidth: CGFloat {
        switch self {
        case .adaptive, .porcelainLight, .obsidianDark:
            8
        case .frameless:
            1
        }
    }

    var outerCornerRadius: CGFloat {
        switch self {
        case .adaptive, .porcelainLight, .obsidianDark:
            15
        case .frameless:
            8
        }
    }

    var innerCornerRadius: CGFloat {
        switch self {
        case .adaptive, .porcelainLight, .obsidianDark:
            8
        case .frameless:
            7
        }
    }
}

enum QuickAccessDismissDuration: Double, CaseIterable, Identifiable, Codable {
    case threeSeconds = 3.0
    case fiveSeconds = 5.0
    case persistent = 0.0

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .threeSeconds:
            "3 秒"
        case .fiveSeconds:
            "5 秒"
        case .persistent:
            "不收起"
        }
    }
}

struct AppPreferences {
    enum Key {
        static let captureTimingMode = "captureTimingMode"
        static let experimentalEdgeSnapping = "experimentalEdgeSnapping"
        static let edgeSnappingRange = EdgeSnapRange.preferenceKey
        static let appTheme = "app_theme"
        static let toolShortcutHintShownCount = "SnapXToolShortcutHintShownCount"
        static let postCaptureLandingMode = "postCaptureLandingMode"
        static let pinnedStickerRimStyle = "pinnedStickerRimStyle"
        static let quickAccessDismissDuration = "quickAccessDismissDuration"
        static let isOpticalLoupeEnabled = "isOpticalLoupeEnabled"
        static let isHistoryDiskPersistenceEnabled = "isHistoryDiskPersistenceEnabled"
    }

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var captureTimingMode: CaptureTimingMode {
        get {
            defaults.string(forKey: Key.captureTimingMode)
                .flatMap(CaptureTimingMode.init(rawValue:)) ?? .freezeFirst
        }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Key.captureTimingMode)
        }
    }

    var isEdgeSnappingEnabled: Bool {
        get { defaults.bool(forKey: Key.experimentalEdgeSnapping) }
        nonmutating set { defaults.set(newValue, forKey: Key.experimentalEdgeSnapping) }
    }

    var edgeSnappingRange: Double {
        get { EdgeSnapRange.load(from: defaults) }
        nonmutating set {
            defaults.set(EdgeSnapRange.normalized(newValue), forKey: Key.edgeSnappingRange)
        }
    }

    var appTheme: AppTheme {
        get {
            let saved = defaults.string(forKey: Key.appTheme) ?? AppTheme.system.rawValue
            return AppTheme(rawValue: saved) ?? .system
        }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Key.appTheme)
        }
    }

    var toolShortcutHintShownCount: Int {
        get { defaults.integer(forKey: Key.toolShortcutHintShownCount) }
        nonmutating set { defaults.set(newValue, forKey: Key.toolShortcutHintShownCount) }
    }

    var postCaptureLandingMode: PostCaptureLandingMode {
        get {
            defaults.string(forKey: Key.postCaptureLandingMode)
                .flatMap(PostCaptureLandingMode.init(rawValue:)) ?? .directAnnotate
        }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Key.postCaptureLandingMode)
        }
    }

    var pinnedStickerRimStyle: PinnedStickerRimStyle {
        get {
            defaults.string(forKey: Key.pinnedStickerRimStyle)
                .flatMap(PinnedStickerRimStyle.init(rawValue:)) ?? .adaptive
        }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Key.pinnedStickerRimStyle)
        }
    }

    var quickAccessDismissDuration: QuickAccessDismissDuration {
        get {
            guard defaults.object(forKey: Key.quickAccessDismissDuration) != nil else {
                return .fiveSeconds
            }
            return QuickAccessDismissDuration(rawValue: defaults.double(forKey: Key.quickAccessDismissDuration)) ?? .fiveSeconds
        }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Key.quickAccessDismissDuration)
        }
    }

    var isOpticalLoupeEnabled: Bool {
        get {
            guard defaults.object(forKey: Key.isOpticalLoupeEnabled) != nil else { return true }
            return defaults.bool(forKey: Key.isOpticalLoupeEnabled)
        }
        nonmutating set {
            defaults.set(newValue, forKey: Key.isOpticalLoupeEnabled)
        }
    }

    var isHistoryDiskPersistenceEnabled: Bool {
        get {
            guard defaults.object(forKey: Key.isHistoryDiskPersistenceEnabled) != nil else { return false }
            return defaults.bool(forKey: Key.isHistoryDiskPersistenceEnabled)
        }
        nonmutating set {
            defaults.set(newValue, forKey: Key.isHistoryDiskPersistenceEnabled)
        }
    }

    func loadHotKeyConfiguration(for action: CaptureShortcutAction) -> HotKeyConfiguration {
        let decoder = JSONDecoder()
        guard let data = defaults.data(forKey: action.userDefaultsKey),
              let configuration = try? decoder.decode(HotKeyConfiguration.self, from: data),
              HotKeyKey.isSupported(keyCode: configuration.keyCode),
              !configuration.modifiers.isEmpty else {
            return action.defaultConfiguration
        }

        if let legacy = action.legacyDefaultConfiguration, configuration == legacy {
            let migrated = action.defaultConfiguration
            saveHotKeyConfiguration(migrated, for: action)
            return migrated
        }

        return configuration
    }

    func saveHotKeyConfiguration(_ configuration: HotKeyConfiguration, for action: CaptureShortcutAction) {
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: action.userDefaultsKey)
    }
}
