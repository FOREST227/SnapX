import AppKit
import Carbon.HIToolbox
import SwiftUI

enum SettingsTabPage: String, CaseIterable, Identifiable {
    case capture
    case workflowAndPin
    case shortcuts
    case generalAndPrivacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .capture:
            "截图与取色"
        case .workflowAndPin:
            "标注与钉图"
        case .shortcuts:
            "快捷键"
        case .generalAndPrivacy:
            "通用与隐私"
        }
    }

    var shortTitle: String {
        switch self {
        case .capture:
            "取景"
        case .workflowAndPin:
            "钉图"
        case .shortcuts:
            "快捷键"
        case .generalAndPrivacy:
            "通用"
        }
    }

    var icon: String {
        switch self {
        case .capture:
            "viewfinder"
        case .workflowAndPin:
            "macwindow.on.rectangle"
        case .shortcuts:
            "command"
        case .generalAndPrivacy:
            "checkmark.shield"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var appState: AppState
    var windowControlsInset: CGFloat = 0
    var usesGlassWindowChrome: Bool = false
    var usesTabbedToolbarLayout: Bool = false
    var fixedWidth: CGFloat? = AppPanelStyle.width

    @State private var selectedTab: SettingsTabPage = .workflowAndPin
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabHighlightNamespace

    var body: some View {
        VStack(spacing: 0) {
            if usesTabbedToolbarLayout {
                opticalToolbarHeader
                Rectangle()
                    .fill(AppPanelStyle.cardSurfaceBorder)
                    .frame(height: 1)
            } else if windowControlsInset > 0 {
                SettingsWindowDragArea()
                    .frame(height: windowControlsInset)
                    .accessibilityHidden(true)
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    if usesTabbedToolbarLayout {
                        switch selectedTab {
                        case .capture:
                            tabbedCapturePage
                        case .workflowAndPin:
                            tabbedWorkflowAndPinPage
                        case .shortcuts:
                            shortcutSection
                        case .generalAndPrivacy:
                            generalSection
                            permissionSection
                        }
                    } else {
                        compactStackedSettings
                    }
                }
                .padding(.horizontal, usesTabbedToolbarLayout ? 22 : AppPanelStyle.padding)
                .padding(.vertical, usesTabbedToolbarLayout ? 20 : AppPanelStyle.padding)
                .background(SettingsScrollAppearance().allowsHitTesting(false).accessibilityHidden(true))
            }
            .id(selectedTab)
            .modifier(SettingsPlainScrollEdges())
            .clipped()
        }
        .frame(
            minWidth: AppPanelStyle.width,
            idealWidth: fixedWidth ?? AppPanelStyle.settingsIdealWidth,
            maxWidth: fixedWidth ?? .infinity
        )
        .frame(minHeight: usesTabbedToolbarLayout ? 420 : 520, idealHeight: usesTabbedToolbarLayout ? AppPanelStyle.settingsIdealHeight : 680)
        .background {
            if !usesGlassWindowChrome {
                AppPanelStyle.background
            }
        }
        .ignoresSafeArea(.container, edges: (usesTabbedToolbarLayout || windowControlsInset > 0) ? .top : [])
        .onAppear(perform: refreshStatus)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshStatus()
        }
    }

    // MARK: - Top NSToolbar-Style Optical Glass Icon Tab Bar (Matches fusion_02)

    private var opticalToolbarHeader: some View {
        ZStack {
            SettingsWindowDragArea()
                .accessibilityHidden(true)

            GlassEffectContainer(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        Spacer().frame(width: 76)
                        Spacer(minLength: 8)
                        HStack(spacing: 6) {
                            ForEach(SettingsTabPage.allCases) { tab in
                                toolbarIconTabButton(tab, compact: false)
                            }
                        }
                        .padding(4)
                        .glassEffect(.clear, in: .capsule)
                        Spacer(minLength: 8)
                        Spacer().frame(width: 76)
                    }

                    HStack(spacing: 2) {
                        Spacer().frame(width: 68)
                        ForEach(SettingsTabPage.allCases) { tab in
                            toolbarIconTabButton(tab, compact: true)
                        }
                        Spacer(minLength: 4)
                    }
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 64)
        .animation(AppMotion.quick(reduceMotion), value: selectedTab)
    }

    private func toolbarIconTabButton(_ tab: SettingsTabPage, compact: Bool) -> some View {
        let isSelected = (selectedTab == tab)
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: compact ? 3 : 6) {
                Image(systemName: tab.icon)
                    .font(.system(size: compact ? 11 : 12.5, weight: isSelected ? .bold : .medium))
                Text(compact ? tab.shortTitle : tab.title)
                    .font(.system(size: compact ? 10 : 12, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, compact ? 6 : 11)
            .padding(.vertical, compact ? 5 : 7)
            .background {
                if isSelected {
                    Capsule().fill(AppPanelStyle.opticalPrimarySolid)
                        .matchedGeometryEffect(id: "activeSettingsTab", in: tabHighlightNamespace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Wide Tabbed Pages (Exact Match to fusion_02 & Scheme A)

    private var tabbedCapturePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection(title: "截图触发与画面冻结", detail: "选择按下快捷键时屏幕画面的锁定方式") {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        ForEach(CaptureTimingMode.allCases) { mode in
                            CaptureTimingVisualCard(
                                mode: mode,
                                isSelected: appState.captureTimingMode == mode
                            ) {
                                appState.captureTimingMode = mode
                            }
                        }
                    }
                    VStack(spacing: 10) {
                        ForEach(CaptureTimingMode.allCases) { mode in
                            CaptureTimingVisualCard(
                                mode: mode,
                                isSelected: appState.captureTimingMode == mode
                            ) {
                                appState.captureTimingMode = mode
                            }
                        }
                    }
                }
            }

            loupeAndSnapSection
        }
    }

    private var tabbedWorkflowAndPinPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 0) {
                // Row 1: Post-Capture Landing Mode (Inline Pills matching fusion_02)
                ResponsiveInlineSettingRow(
                    title: "截图后",
                    subtitle: appState.postCaptureLandingMode.description
                ) {
                    OpticalInlinePillSelector(
                        items: PostCaptureLandingMode.allCases,
                        selection: $appState.postCaptureLandingMode,
                        title: \.title
                    )
                    .accessibilityLabel("截图后")
                }
                .padding(14)

                rowDivider

                // Row 2: Quick Access Auto-Dismiss Delay (Inline Pills matching fusion_02)
                ResponsiveInlineSettingRow(
                    title: "卡片自动收起",
                    subtitle: appState.postCaptureLandingMode == .quickAccessCard ? "悬停或拖动时暂停计时。" : "选择快捷卡片后生效。"
                ) {
                    OpticalInlinePillSelector(
                        items: QuickAccessDismissDuration.allCases,
                        selection: $appState.quickAccessDismissDuration,
                        title: \.title
                    )
                    .accessibilityLabel("卡片自动收起")
                }
                .padding(14)
                .disabled(appState.postCaptureLandingMode != .quickAccessCard)

                rowDivider

                // Row 3: Default Sticker Rim Style (Inline Pills matching fusion_02)
                ResponsiveInlineSettingRow(
                    title: "默认钉图边框",
                    subtitle: "右键点击钉图可单独更改。"
                ) {
                    OpticalInlinePillSelector(
                        items: PinnedStickerRimStyle.allCases,
                        selection: $appState.pinnedStickerRimStyle,
                        title: \.shortTitle
                    )
                    .accessibilityLabel("默认钉图边框")
                }
                .padding(14)
            }
            .settingsGroup()

            PinStylePreview(style: appState.pinnedStickerRimStyle)
                .padding(.horizontal, 8)
        }
    }

    // MARK: - Compact Stacked Fallback (Preserves 320pt SettingsLayoutTests Invariants)

    private var compactStackedSettings: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsSection(title: "截图与冻结时机") {
                VStack(spacing: 0) {
                    ForEach(CaptureTimingMode.allCases) { mode in
                        CaptureTimingModeButton(mode: mode, isSelected: appState.captureTimingMode == mode) {
                            appState.captureTimingMode = mode
                        }
                        if mode != CaptureTimingMode.allCases.last { rowDivider }
                    }
                }
                .settingsGroup()
            }

            loupeAndSnapSection
            compactWorkflowAndPinSection
            shortcutSection
            generalSection
            permissionSection
        }
    }

    private var compactWorkflowAndPinSection: some View {
        SettingsSection(title: "标注与钉图") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(PostCaptureLandingMode.allCases) { mode in
                    LandingModeOptionButton(
                        mode: mode,
                        isSelected: appState.postCaptureLandingMode == mode
                    ) {
                        appState.postCaptureLandingMode = mode
                    }
                    rowDivider
                }

                HStack(spacing: 12) {
                    Text("快捷卡片延时")
                        .font(.system(size: 13))
                    Spacer()
                    Picker("自动收起延时", selection: $appState.quickAccessDismissDuration) {
                        ForEach(QuickAccessDismissDuration.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                .padding(12)
                .disabled(appState.postCaptureLandingMode != .quickAccessCard)

                rowDivider

                HStack(spacing: 12) {
                    Text("默认钉图边框")
                        .font(.system(size: 13))
                    Spacer()
                    Picker("钉图默认衬边", selection: $appState.pinnedStickerRimStyle) {
                        ForEach(PinnedStickerRimStyle.allCases) { style in
                            Text(style.shortTitle).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                .padding(12)
            }
            .settingsGroup()
        }
    }

    // MARK: - Shared Sections

    private var loupeAndSnapSection: some View {
        SettingsSection(title: "取色与边缘吸附") {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("取色放大镜")
                            .font(.system(size: 13, weight: .medium))
                        Text(appState.captureTimingMode == .freezeFirst ? "7 × 7 像素网格。C 复制 HEX，⇧C 复制 Display P3。" : "取色需要预先冻结画面。请先选择「触发时冻结」。")
                            .panelDescription(size: 11.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("启用像素取色放大镜", isOn: $appState.isOpticalLoupeEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(14)

                rowDivider

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Text("智能边缘与圆角吸附")
                            .font(.system(size: 13, weight: .medium))
                        Spacer(minLength: 0)
                        Toggle("启用智能边缘吸附", isOn: $appState.isEdgeSnappingEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    VStack(spacing: 6) {
                        HStack {
                            Text("吸附范围")
                            Spacer()
                            Text("\(Int(appState.edgeSnappingRange))pt")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Button {
                                appState.setEdgeSnappingRange(EdgeSnapRange.defaultValue)
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                                    .frame(width: 20, height: 20)
                            }
                            .buttonStyle(.borderless)
                            .disabled(appState.edgeSnappingRange == EdgeSnapRange.defaultValue)
                            .help("恢复默认 16pt")
                            .accessibilityLabel("恢复默认吸附范围 16pt")
                        }
                        .font(.system(size: 12))
                        Slider(value: Binding(get: { appState.edgeSnappingRange },
                                              set: { appState.setEdgeSnappingRange($0.rounded()) }),
                               in: EdgeSnapRange.allowed)
                            .controlSize(.small)
                            .accessibilityLabel("吸附范围")
                            .accessibilityValue("\(Int(appState.edgeSnappingRange))点")
                        HStack {
                            Text("4pt · 精细")
                            Spacer()
                            Text("32pt · 宽松")
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    }
                    .disabled(!appState.isEdgeSnappingEnabled)
                    Text("靠近边界时自动贴合窗口或聊天圆角气泡；按住 Option (⌥) 可临时自由框选。")
                        .panelDescription(size: 11.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
            }
            .settingsGroup()
        }
    }

    private var shortcutSection: some View {
        SettingsSection(title: "全局快捷键") {
            VStack(spacing: 0) {
                ForEach(CaptureShortcutAction.allCases) { action in
                    HotKeyEditorRow(
                        action: action,
                        currentConfiguration: appState.hotKeyConfiguration(for: action),
                        onSave: { try appState.updateHotKey(for: action, configuration: $0) },
                        onReset: { try appState.resetHotKey(for: action) },
                        onRecordingChanged: { appState.setHotKeyRecordingActive($0) }
                    )
                    if action != CaptureShortcutAction.allCases.last { rowDivider }
                }
            }
            .settingsGroup()
            Text("点击按键框录入，至少包含一个修饰键。录入时全局快捷键暂停，Esc 取消。")
                .padding(.horizontal, 2)
                .panelDescription(size: 11.5)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @State private var confirmHistoryErase = false

    private var generalSection: some View {
        SettingsSection(title: "通用与历史隐私") {
            VStack(spacing: 0) {
                ResponsiveInlineSettingRow(
                    title: "界面外观",
                    subtitle: "选择浅色、深色或跟随系统。"
                ) {
                    ThemeSegmentedControl(selection: $appState.currentTheme)
                        .frame(maxWidth: 240)
                }
                .padding(14)

                rowDivider

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("登录时自动启动")
                            .font(.system(size: 13, weight: .medium))
                        Text(appState.launchAtLoginStatusMessage.isEmpty
                             ? "登录 Mac 后自动在菜单栏常驻运行 SnapX"
                             : appState.launchAtLoginStatusMessage)
                            .panelDescription(size: 11.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Toggle("登录时启动 SnapX", isOn: Binding(
                        get: { appState.isLaunchAtLoginEnabled },
                        set: { appState.setLaunchAtLoginEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .padding(14)

                rowDivider

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("历史记录跨重启保存")
                            .font(.system(size: 13, weight: .medium))
                        Text(appState.isHistoryDiskPersistenceEnabled
                             ? "最多保留 50 张；仅保存开启后的截图"
                             : "新截图仅保留到退出。开启后不补存本次私密截图。")
                            .panelDescription(size: 11.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Toggle("历史记录跨重启本地持久化", isOn: Binding(
                        get: { appState.isHistoryDiskPersistenceEnabled },
                        set: { enabled in
                            if enabled { appState.isHistoryDiskPersistenceEnabled = true }
                            else { confirmHistoryErase = true }
                        }))
                        .alert("关闭并清除已保存的历史？", isPresented: $confirmHistoryErase) {
                            Button("取消", role: .cancel) {}
                            Button("清除并关闭", role: .destructive) { appState.isHistoryDiskPersistenceEnabled = false }
                        } message: {
                            Text("本地历史文件将删除。超过内存预算或无法读取的旧图也会从列表移除。请先另存重要内容。")
                        }
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .padding(14)
            }
            .font(.system(size: 13))
            .settingsGroup()
        }
    }

    private var permissionSection: some View {
        SettingsSection(title: "系统权限") {
            VStack(spacing: 0) {
                PermissionSettingRow(title: "屏幕录制", detail: "用于截取屏幕内容",
                    isGranted: appState.permissionStatus == .granted) {
                    SystemSettingsNavigator.openPrivacyPane("Privacy_ScreenCapture")
                }
                rowDivider
                PermissionSettingRow(title: "辅助功能", detail: "用于优先响应含 ⌘ 的全局快捷键",
                    isGranted: appState.isAccessibilityPermissionGranted) {
                    SystemSettingsNavigator.openPrivacyPane("Privacy_Accessibility")
                }
            }
            .settingsGroup()
            Text("授权后返回此页面，状态会自动刷新。")
                .padding(.horizontal, 2)
                .panelDescription(size: 11.5)
        }
    }

    private var rowDivider: some View {
        Rectangle().fill(AppPanelStyle.cardSurfaceBorder).frame(height: 0.8).padding(.leading, 14)
    }

    private func refreshStatus() {
        appState.refreshPermissionStates()
        appState.refreshLaunchAtLoginState()
    }
}

/// Synthetic sample only: changing the border must never access real history.
private struct PinStylePreview: View {
    let style: PinnedStickerRimStyle
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var rim: Color {
        switch style {
        case .adaptive: scheme == .dark ? Color(white: 0.22) : .white
        case .porcelainLight: Color(white: 0.99)
        case .obsidianDark: Color(white: 0.09)
        case .frameless: .clear
        }
    }
    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: style.outerCornerRadius, style: .continuous)
                .fill(rim)
            ZStack {
                LinearGradient(colors: [AppPanelStyle.opticalPrimarySolid, Color(red: 0.04, green: 0.14, blue: 0.24)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach([12, 23, 16, 29, 24, 34, 19, 27], id: \.self) { height in
                        Capsule().fill(Color.white.opacity(0.87)).frame(width: 6, height: CGFloat(height))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: style.innerCornerRadius, style: .continuous))
            .padding(style.rimWidth)
        }
        .frame(width: 140, height: 80)
        .shadow(color: .black.opacity(0.16), radius: 5, y: 2)
        .animation(AppMotion.quick(reduceMotion), value: style)
        .accessibilityHidden(true)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                preview
                VStack(alignment: .leading, spacing: 7) {
                    Text("边框预览 · \(style.shortTitle)").font(.system(size: 13, weight: .semibold))
                    Label("⌘ + 滚轮调节单张不透明度", systemImage: "circle.lefthalf.filled")
                    Label("按住 ⌥ 临时操作穿透中的钉图", systemImage: "cursorarrow")
                }
                .font(.system(size: 12))
                .foregroundStyle(AppPanelStyle.secondaryText)
                .fixedSize()
                Spacer(minLength: 0)
            }
            Text("⌘ + 滚轮调节不透明度。穿透时按住 ⌥ 临时操作。")
                .panelDescription(size: 12)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ResponsiveInlineSettingRow<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .panelDescription(size: 11.5)
                        .lineLimit(2)
                        .frame(minWidth: 165, idealWidth: 235, maxWidth: .infinity, alignment: .leading)
                }
                trailing()
                    .fixedSize()
            }

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(subtitle)
                        .panelDescription(size: 11.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                trailing()
            }
        }
    }
}

private struct CaptureTimingVisualCard: View {
    let mode: CaptureTimingMode
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: mode == .freezeFirst ? "snowflake" : "viewfinder")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : .secondary)
                    .frame(width: 36, height: 36)
                    .glassEffect(isSelected ? .regular.tint(.accentColor) : .clear, in: .rect(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 3) {
                    Text(mode == .freezeFirst ? "触发时立即冻结" : "选区确认时冻结")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    Text(mode == .freezeFirst ? "适合临时菜单、悬停气泡" : "适合视频帧与实时动态内容")
                        .panelDescription(size: 11.5)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(isSelected ? .regular.tint(.accentColor.opacity(0.14)).interactive() : .clear.interactive(), in: .rect(cornerRadius: 14))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
            content()
        }
    }
}

private extension View {
    func settingsGroup() -> some View {
        glassEffect(.clear, in: .rect(cornerRadius: 14))
    }
}

private struct LandingModeOptionButton: View {
    let mode: PostCaptureLandingMode
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(isSelected ? AnyShapeStyle(AppPanelStyle.opticalPrimarySolid) : AnyShapeStyle(.tertiary))
                VStack(alignment: .leading, spacing: 4) {
                    Text(mode.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    Text(mode.description)
                        .panelDescription(size: 11.5)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityValue(isSelected ? "已选中" : "未选中")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct CaptureTimingModeButton: View {
    let mode: CaptureTimingMode
    let isSelected: Bool
    let action: () -> Void

    private var steps: [String] {
        mode == .freezeFirst ? ["触发", "冻结", "框选"] : ["触发", "框选", "冻结"]
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(isSelected ? AnyShapeStyle(AppPanelStyle.opticalPrimarySolid) : AnyShapeStyle(.tertiary))
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(mode.title).font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        Spacer(minLength: 0)
                        Text(steps.joined(separator: " → "))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    Text(mode.description)
                        .panelDescription(size: 11.5)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityValue(isSelected ? "已选中" : "未选中")
        .accessibilityHint(mode.description)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct ThemeSegmentedControl: View {
    @Binding var selection: AppTheme

    var body: some View {
        Picker("界面外观", selection: $selection) {
            ForEach(AppTheme.allCases) { theme in
                Text(theme.displayName).tag(theme)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

private struct PermissionSettingRow: View {
    let title: String
    let detail: String
    let isGranted: Bool
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Circle()
                        .fill(isGranted ? AppPanelStyle.success : AppPanelStyle.warning)
                        .frame(width: 6, height: 6)
                        .help(isGranted ? "已授权" : "未授权")
                    if !isGranted {
                        Text("未授权")
                            .font(.system(size: 11.5))
                            .foregroundStyle(AppPanelStyle.warning)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(title)\(isGranted ? "已授权" : "未授权")")
                Text(detail)
                    .panelDescription(size: 11.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(isGranted ? "管理" : "去授权", action: openSettings)
                .buttonStyle(.glass)
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("在系统设置中管理\(title)权限")
        }
        .padding(14)
    }
}

/// 监听键盘输入，录制用户自定义的快捷键组合。同一时间只允许一个录制器工作。
@MainActor
final class ShortcutRecorder: ObservableObject {
    private static weak var activeRecorder: ShortcutRecorder?
    static var isAnyRecording: Bool { activeRecorder?.isRecording == true }

    @Published private(set) var isRecording = false

    var onCapture: ((UInt32, HotKeyModifiers) -> Void)?
    var onCancel: (() -> Void)?
    var onRecordingChanged: ((Bool) -> Void)?

    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    nonisolated init() {}

    func start() {
        guard !isRecording else { return }
        if let active = Self.activeRecorder, active !== self {
            active.stop()
        }
        Self.activeRecorder = self
        isRecording = true
        onRecordingChanged?(true)
        let window = NSApp?.keyWindow
        for name in [NSApplication.didResignActiveNotification, NSWindow.willCloseNotification,
                     NSWindow.didResignKeyNotification] {
            let isAppNotification = name == NSApplication.didResignActiveNotification
            guard isAppNotification || window != nil else { continue }
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: isAppNotification ? nil : window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stop()
                    self?.onCancel?()
                }
            })
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else {
                return event
            }
            MainActor.assumeIsolated {
                self.handle(event)
            }
            return nil
        }
    }

    func stop() {
        guard isRecording else { return }
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        isRecording = false
        if Self.activeRecorder === self {
            Self.activeRecorder = nil
        }
        onRecordingChanged?(false)
    }

    func handle(_ event: NSEvent) {
        guard isRecording, !event.isARepeat else { return }

        let modifiers = HotKeyModifiers(eventFlags: event.modifierFlags)
        if Int(event.keyCode) == kVK_Escape && modifiers.isEmpty {
            stop()
            onCancel?()
            return
        }

        onCapture?(UInt32(event.keyCode), modifiers)
    }
}

private extension HotKeyModifiers {
    init(eventFlags: NSEvent.ModifierFlags) {
        var value: HotKeyModifiers = []
        if eventFlags.contains(.control) { value.insert(.control) }
        if eventFlags.contains(.option) { value.insert(.option) }
        if eventFlags.contains(.shift) { value.insert(.shift) }
        if eventFlags.contains(.command) { value.insert(.command) }
        self = value
    }
}

private struct HotKeyEditorRow: View {
    let action: CaptureShortcutAction
    let currentConfiguration: HotKeyConfiguration
    let onSave: (HotKeyConfiguration) throws -> Void
    let onReset: () throws -> Void
    let onRecordingChanged: (Bool) -> Void

    @StateObject private var recorder = ShortcutRecorder()
    @State private var errorMessage = ""
    @State private var inputDraft = ShortcutInputDraft()
    @State private var didSave = false
    @State private var feedbackTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var displayedConfiguration: HotKeyConfiguration {
        inputDraft.displayed(over: currentConfiguration)
    }

    private var shortcutParts: [String] {
        displayedConfiguration.modifiers.symbolString.map { String($0) } + [HotKeyKey.label(for: displayedConfiguration.keyCode)]
    }

    private var shortcutAccessibilityValue: String {
        if recorder.isRecording { return "等待按键" }
        if !errorMessage.isEmpty {
            return "未保存，\(displayedConfiguration.displayString)。当前生效：\(currentConfiguration.displayString)"
        }
        return (didSave ? "已保存，" : "") + currentConfiguration.displayString
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(action.title)
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: toggleRecording) {
                    Group {
                        if recorder.isRecording {
                            Text("请按组合键…")
                        } else if didSave {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(AppPanelStyle.success)
                                .transition(reduceMotion ? .identity : .scale(scale: 0.85).combined(with: .opacity))
                        } else {
                            HStack(spacing: 6) {
                                ForEach(Array(shortcutParts.enumerated()), id: \.offset) { _, part in
                                    Text(part)
                                }
                            }
                        }
                    }
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 108, height: 27)
                    .background(AppPanelStyle.controlFill, in: RoundedRectangle(cornerRadius: AppPanelStyle.controlCornerRadius, style: .continuous))
                    .overlay {
                        if !errorMessage.isEmpty {
                            RoundedRectangle(cornerRadius: AppPanelStyle.controlCornerRadius, style: .continuous)
                                .strokeBorder(AppPanelStyle.warning, lineWidth: 1.5)
                        } else if recorder.isRecording {
                            ShortcutRecordingOutline()
                        } else {
                            RoundedRectangle(cornerRadius: AppPanelStyle.controlCornerRadius, style: .continuous)
                                .strokeBorder(didSave ? AppPanelStyle.success : AppPanelStyle.controlBorder,
                                              lineWidth: didSave ? 1.5 : 1)
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: didSave)
                    .contentShape(RoundedRectangle(cornerRadius: AppPanelStyle.controlCornerRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("点击录入快捷键；Esc 取消录入或撤销无效输入")
                .accessibilityLabel("设置\(action.title)快捷键")
                .accessibilityValue(shortcutAccessibilityValue)

                Group {
                    if !errorMessage.isEmpty {
                        ShortcutErrorIndicator(message: errorMessage, actionTitle: action.title,
                            onReset: restoreDefaults, onCancel: cancelRecording)
                    } else {
                        Button {
                            if recorder.isRecording { cancelRecording() } else { restoreDefaults() }
                        } label: {
                            Image(systemName: recorder.isRecording ? "xmark" : "arrow.counterclockwise")
                                .font(.system(size: 12))
                                .frame(width: 26, height: 30)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(AppPanelStyle.secondaryText)
                        .disabled(!recorder.isRecording && currentConfiguration == action.defaultConfiguration)
                        .opacity(!recorder.isRecording && currentConfiguration == action.defaultConfiguration ? 0.4 : 1)
                        .help(recorder.isRecording ? "取消录入" : "恢复默认快捷键")
                        .accessibilityLabel(recorder.isRecording ? "取消录入" : "恢复\(action.title)默认快捷键")
                    }
                }
                .frame(width: 26, height: 30)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(ShortcutDraftEscapeHandler(enabled: !errorMessage.isEmpty, onCancel: cancelRecording)
            .allowsHitTesting(false).accessibilityHidden(true))
        .onDisappear {
            feedbackTask?.cancel()
            didSave = false
            recorder.stop()
        }
    }

    private func toggleRecording() {
        if recorder.isRecording { cancelRecording(); return }
        feedbackTask?.cancel()
        didSave = false
        errorMessage = ""
        inputDraft.cancel()
        recorder.onCapture = { keyCode, modifiers in
            do {
                try inputDraft.submit(HotKeyConfiguration(keyCode: keyCode, modifiers: modifiers), save: onSave)
                recorder.stop()
                showSavedFeedback()
            } catch {
                recorder.stop()
                didSave = false
                errorMessage = error.localizedDescription
            }
        }
        recorder.onCancel = { inputDraft.cancel(); errorMessage = "" }
        recorder.onRecordingChanged = onRecordingChanged
        recorder.start()
    }

    private func cancelRecording() {
        recorder.stop()
        inputDraft.cancel()
        errorMessage = ""
    }

    private func restoreDefaults() {
        do {
            try inputDraft.submit(action.defaultConfiguration) { _ in try onReset() }
            showSavedFeedback()
        } catch {
            didSave = false
            errorMessage = error.localizedDescription
        }
    }

    private func showSavedFeedback() {
        errorMessage = ""
        feedbackTask?.cancel()
        didSave = true
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            didSave = false
        }
    }
}

private struct ShortcutRecordingOutline: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        RoundedRectangle(cornerRadius: AppPanelStyle.controlCornerRadius, style: .continuous)
            .strokeBorder(AppPanelStyle.opticalPrimarySolid, lineWidth: 2)
            .opacity(pulse && !reduceMotion ? 0.45 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: pulse)
            .onAppear { pulse = !reduceMotion }
            .onChange(of: reduceMotion) { pulse = !reduceMotion }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct ShortcutErrorIndicator: View {
    let message: String
    let actionTitle: String
    let onReset: () -> Void
    let onCancel: () -> Void
    @State private var showsDetails = false

    var body: some View {
        Button { showsDetails.toggle() } label: {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(AppPanelStyle.warning)
                .frame(width: 26, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(message)
        .accessibilityLabel("查看\(actionTitle)快捷键错误")
        .accessibilityValue(message)
        .onDisappear { showsDetails = false }
        .popover(isPresented: $showsDetails, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 10) {
                Label("快捷键未更改", systemImage: "exclamationmark.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppPanelStyle.warning)
                Text(message)
                    .font(.system(size: 12))
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("恢复默认") { showsDetails = false; onReset() }
                    Spacer()
                    Button("知道了") { showsDetails = false }
                }
                .buttonStyle(PanelNeutralButtonStyle())
            }
            .padding(14)
            .frame(width: 260)
            .background(ShortcutDraftEscapeHandler(enabled: true) {
                showsDetails = false
                onCancel()
            }.allowsHitTesting(false).accessibilityHidden(true))
        }
    }
}
