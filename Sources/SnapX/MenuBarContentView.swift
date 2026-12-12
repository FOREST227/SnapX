import SwiftUI

@MainActor
struct MenuBarContentView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var history: ScreenshotHistory
    /// Only the live popover animates in; snapshots and previews render settled.
    var animatesEntrance = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasEntered = false
    @State private var confirmClosePins = false
    @State private var expanded: Section?

    private enum Section { case pins, workflow }
    private let maximumHeight: CGFloat?

    init(appState: AppState, animatesEntrance: Bool = false, maximumHeight: CGFloat? = nil) {
        self.maximumHeight = maximumHeight
        self.appState = appState
        self.history = appState.history
        self.animatesEntrance = animatesEntrance
    }

    var body: some View {
        Group {
            if let maximumHeight {
                ViewThatFits(in: .vertical) {
                    palette
                    ScrollView(.vertical) { palette }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(width: AppPanelStyle.menuWidth, height: maximumHeight)
                }
                .frame(maxHeight: maximumHeight)
            } else {
                palette
            }
        }
        .opacity(isSettled ? 1 : 0)
        .offset(y: isSettled || reduceMotion ? 0 : 4)
        .onAppear {
            withAnimation(AppMotion.enter(reduceMotion)) { hasEntered = true }
        }
        .onDisappear {
            hasEntered = false
            expanded = nil
        }
        .onChange(of: appState.pinnedCount) { _, count in
            if count == 0, expanded == .pins { expanded = nil }
        }
        .alert("关闭所有钉图？", isPresented: $confirmClosePins) {
            Button("取消", role: .cancel) {}
            Button("关闭全部", role: .destructive) { appState.clearPinnedShots() }
        } message: {
            Text("未保存的钉图可能无法找回。")
        }
    }

    private var palette: some View {
        // NSPopover supplies the window material. Avoid a second layer of glass behind each row.
        VStack(spacing: 4) {
            header
            if !allPermissionsGranted { permissionNotice }
            command("框选截图", "viewfinder", appState.framedHotKeyDisplay, primary: true,
                    action: appState.startFramedCapture)
            command("全屏截图", "rectangle.inset.filled", appState.displayHotKeyDisplay,
                    action: appState.startDisplayCapture)
            command("提字与扫码", "text.viewfinder", appState.ocrHotKeyDisplay,
                    action: appState.startOCRCapture)
            divider
            command("从剪贴板钉图", "pin", appState.pasteToPinHotKeyDisplay, action: { appState.pasteClipboardToPin() })
            command("截图历史", "clock.arrow.circlepath", appState.historyHotKeyDisplay,
                    count: history.items.count, action: appState.openHistory)
            if appState.pinnedCount > 0 { pins }
            divider
            PostCapturePicker(mode: $appState.postCaptureLandingMode) { selection in
                VStack(spacing: 4) { workflow(selection) }
            }
        }
        .padding(13)
        .frame(width: AppPanelStyle.menuWidth)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var isSettled: Bool { !animatesEntrance || hasEntered }

    static func workflowCaption(timing: CaptureTimingMode, landing: PostCaptureLandingMode) -> String {
        let timingLabel = timing == .freezeFirst ? "触发即冻结" : "确认时冻结"
        let action = landing == .quickAccessCard ? "快捷卡片" : "原地标注"
        return timingLabel + " · " + action
    }

    private var header: some View {
        HStack(spacing: 9) {
            SnapXMark()
            Text("SnapX").font(.system(size: 20, weight: .bold)).tracking(-0.65)
            Spacer()
            Button(action: appState.openSettings) {
                Image(systemName: "gearshape").frame(width: 35, height: 35)
            }
            .buttonStyle(MenuRowButtonStyle(radius: 18))
            .help("打开 SnapX 设置").accessibilityLabel("设置")
            Menu {
                Text("SnapX \(appVersion)")
                Text(Self.workflowCaption(timing: appState.captureTimingMode, landing: appState.postCaptureLandingMode))
                Divider()
                Button("重启 SnapX", systemImage: "arrow.clockwise", action: appState.restart)
                Button("退出 SnapX", systemImage: "power", action: appState.quit)
            } label: {
                Image(systemName: "ellipsis").frame(width: 35, height: 35)
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain).fixedSize()
            .modifier(MenuHoverHighlight(color: .primary.opacity(0.08), radius: 18))
            .help("版本、重启与退出").accessibilityLabel("更多")
        }
        .font(.system(size: 15, weight: .medium))
        .padding(.horizontal, 6).padding(.top, 6).padding(.bottom, 10)
    }

    private var divider: some View {
        Divider().padding(.horizontal, 12).padding(.vertical, 3)
    }

    private func command(_ title: String, _ icon: String, _ shortcut: String,
                         primary: Bool = false, count: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium)).frame(width: 22)
                Text(title).font(.system(size: 15, weight: primary ? .semibold : .medium))
                if count > 0 {
                    Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel("\(count) 张")
                }
                Spacer(minLength: 2)
                Text(shortcut).font(.system(size: 13, weight: .medium)).monospacedDigit()
                    .opacity(primary ? 1 : 0.72).accessibilityLabel("快捷键 \(shortcut)")
            }
            .lineLimit(1).padding(.horizontal, 14).frame(height: primary ? 46 : 41)
            .foregroundStyle(primary ? Color.white : .primary)
        }
        .buttonStyle(MenuRowButtonStyle(primary: primary))
    }

    private func disclosure(_ section: Section, icon: String, title: String, value: String) -> some View {
        let isExpanded = expanded == section
        return Button {
            withAnimation(isExpanded ? AppMotion.exit(reduceMotion) : AppMotion.quick(reduceMotion)) {
                expanded = isExpanded ? nil : section
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 20)
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text(value).fontWeight(.semibold).monospacedDigit()
                Image(systemName: "chevron.down").font(.caption).rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
            .font(.system(size: 13)).padding(.horizontal, 15).frame(height: 35)
        }
        .buttonStyle(MenuRowButtonStyle())
        .accessibilityLabel(title).accessibilityValue("\(value)，\(isExpanded ? "已展开" : "已收起")")
    }

    @ViewBuilder private func workflow(_ selection: Binding<PostCaptureLandingMode>) -> some View {
        let quick = selection.wrappedValue == .quickAccessCard
        disclosure(.workflow, icon: quick ? "bolt.fill" : "pencil.and.outline",
                   title: "截图后", value: quick ? "立即复制原图" : "原地标注")
            .help("切换截图后的操作。快捷卡片会先复制原图。")
        if expanded == .workflow {
            ForEach(PostCaptureLandingMode.allCases) { mode in
                let selected = selection.wrappedValue == mode
                Button {
                    withAnimation(AppMotion.exit(reduceMotion)) { expanded = nil }
                    selection.wrappedValue = mode
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? AppPanelStyle.opticalHighlightText : .secondary)
                        Text(mode == .quickAccessCard ? "松手即复制原图，并显示快捷卡片" : "先标注，完成后再复制")
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 15).frame(height: 36)
                }
                .buttonStyle(MenuRowButtonStyle()).accessibilityAddTraits(selected ? .isSelected : [])
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder private var pins: some View {
        disclosure(.pins, icon: "pin.fill", title: "桌面钉图",
                   value: "\(appState.pinnedCount) 张" + (appState.arePinnedWindowsHidden ? " · 已隐藏" : ""))
        if expanded == .pins {
            VStack(spacing: 10) {
                HStack {
                    Text("不透明度").font(.callout)
                    Slider(value: pinOpacityBinding, in: 0.25 ... 1)
                        .controlSize(.small).accessibilityLabel("钉图不透明度")
                    Text("\(Int((appState.pinOpacity * 100).rounded()))%")
                        .font(.callout.monospacedDigit()).frame(width: 36, alignment: .trailing)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("鼠标穿透")
                        Text("按住 ⌥ 可临时操作钉图").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("允许钉图鼠标穿透", isOn: mousePassthroughBinding)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        .accessibilityHint("按住 Option 可临时操作钉图")
                }
                HStack {
                    Button(appState.arePinnedWindowsHidden ? "全部显示" : "全部隐藏", action: appState.togglePinnedVisibility)
                        .buttonStyle(OpticalActionStyle())
                    Spacer()
                    Button("关闭全部") { confirmClosePins = true }
                        .buttonStyle(OpticalActionStyle(.destructive))
                }
            }.padding(.horizontal, 15).padding(.vertical, 8).transition(.opacity)
        }
    }

    private var permissionNotice: some View {
        let screen = appState.permissionStatus != .granted
        let missing = screen ? (appState.isAccessibilityPermissionGranted ? "屏幕录制" : "屏幕录制与辅助功能") : "辅助功能"
        return HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AppPanelStyle.warning)
                .accessibilityHidden(true)
            Text("需要授权\(missing)").font(.callout)
            Spacer(minLength: 0)
            Button("去开启") {
                if screen { appState.requestScreenCaptureAccess() }
                else { appState.requestAccessibilityAccess() }
            }
                .buttonStyle(OpticalActionStyle())
        }.padding(.horizontal, 10).padding(.vertical, 6)
            .background { RoundedRectangle(cornerRadius: 12).fill(AppPanelStyle.warning.opacity(0.12)) }
    }

    private var pinOpacityBinding: Binding<Double> {
        Binding(get: { appState.pinOpacity }, set: { appState.updatePinOpacity($0) })
    }

    private var mousePassthroughBinding: Binding<Bool> {
        Binding(get: { appState.isMousePassthroughEnabled }, set: { appState.setMousePassthroughEnabled($0) })
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
    }

    private var allPermissionsGranted: Bool {
        appState.permissionStatus == .granted && appState.isAccessibilityPermissionGranted
    }
}

private struct MenuRowButtonStyle: ButtonStyle {
    var primary = false
    var radius: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .background(primary ? AppPanelStyle.opticalPrimarySolid : .clear, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(primary ? 0.24 : 0), lineWidth: 0.7).allowsHitTesting(false))
            .overlay(shape.fill(.black.opacity(configuration.isPressed ? 0.13 : 0)).allowsHitTesting(false))
            .modifier(MenuHoverHighlight(color: (primary ? Color.white : .primary).opacity(0.08), radius: radius))
            .contentShape(shape)
            .animation(AppMotion.exit(reduceMotion), value: configuration.isPressed)
    }
}
