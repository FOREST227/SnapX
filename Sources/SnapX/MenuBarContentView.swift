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
    @State private var confirmQuickCopy = false

    init(appState: AppState, animatesEntrance: Bool = false) {
        self.appState = appState
        self.history = appState.history
        self.animatesEntrance = animatesEntrance
    }

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.bottom, 12)

                if !allPermissionsGranted {
                    permissionNotice
                        .padding(.bottom, 12)
                }

                captureActions

                pinControls
                    .padding(.top, 12)

                Divider()
                    .padding(.top, 12)
                    .padding(.bottom, 10)

                footer
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .frame(width: AppPanelStyle.width)
            .opacity(isSettled ? 1 : 0)
            .offset(y: isSettled ? 0 : 4)
        }
        .onAppear {
            appState.refreshPermissionStates()
            withAnimation(AppMotion.enter(reduceMotion)) { hasEntered = true }
        }
        .onDisappear { hasEntered = false }
        .alert("切换到快捷卡片？", isPresented: $confirmQuickCopy) {
            Button("取消", role: .cancel) {}
            Button("切换") { appState.postCaptureLandingMode = .quickAccessCard }
        } message: {
            Text("松手后会先复制原图并加入历史。需要遮盖敏感内容时，请使用原地标注。")
        }
        .alert("关闭所有钉图？", isPresented: $confirmClosePins) {
            Button("取消", role: .cancel) {}
            Button("关闭全部", role: .destructive) { appState.clearPinnedShots() }
        } message: {
            Text("未保存的钉图可能无法找回。")
        }
    }

    private var isSettled: Bool { !animatesEntrance || hasEntered }

    static func workflowCaption(timing: CaptureTimingMode, landing: PostCaptureLandingMode) -> String {
        let timingLabel = timing == .freezeFirst ? "触发即冻结" : "确认时冻结"
        let action = landing == .quickAccessCard ? "快捷卡片" : "原地标注"
        return timingLabel + " · " + action
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "viewfinder")
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(AppPanelStyle.opticalPrimarySolid, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("SnapX")
                    .font(.system(size: 15, weight: .bold))
                Button {
                    if appState.postCaptureLandingMode == .directAnnotate {
                        confirmQuickCopy = true
                    } else {
                        appState.postCaptureLandingMode = .directAnnotate
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(Self.workflowCaption(timing: appState.captureTimingMode, landing: appState.postCaptureLandingMode))
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                        .font(.system(size: 11))
                        .foregroundStyle(AppPanelStyle.opticalHighlightText)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("切换截图后的操作。快捷卡片会先复制原图。")
                .accessibilityHint("切换原地标注或先复制原图并显示快捷卡片")
            }

            Spacer(minLength: 4)

            Text("v\(appVersion)")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .glassEffect(.clear, in: .capsule)
        }
        .padding(.horizontal, 2)
    }

    private var permissionNotice: some View {
        let missingText: String = {
            if appState.permissionStatus != .granted && !appState.isAccessibilityPermissionGranted {
                return "需要授权：屏幕录制与辅助功能"
            } else if appState.permissionStatus != .granted {
                return "需要授权：屏幕录制未开启"
            } else {
                return "需要授权：辅助功能未开启"
            }
        }()

        return HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)

            Text(missingText)
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            Button("去开启") {
                if appState.permissionStatus != .granted {
                    appState.requestScreenCaptureAccess()
                } else {
                    appState.requestAccessibilityAccess()
                }
            }
            .buttonStyle(.glassProminent)
            .tint(.orange)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassEffect(.regular.tint(.orange.opacity(0.16)), in: .rect(cornerRadius: 11))
    }

    private var captureActions: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: appState.startFramedCapture) {
                menuLabel(title: "框选截图", shortcut: appState.framedHotKeyDisplay, systemImage: "viewfinder")
                    .padding(.vertical, 2)
            }
            .buttonStyle(OpticalActionStyle(.primary, height: 36, inset: 11, radius: 10))
            .padding(.bottom, 3)

            Button(action: appState.startDisplayCapture) {
                menuLabel(title: "全屏截图", shortcut: appState.displayHotKeyDisplay, systemImage: "macwindow.on.rectangle")
            }
            .buttonStyle(MenuRowButtonStyle())

            Button(action: appState.startOCRCapture) {
                menuLabel(title: "提字与扫码", shortcut: appState.ocrHotKeyDisplay, systemImage: "text.viewfinder")
            }
            .buttonStyle(MenuRowButtonStyle())

            Button { appState.pasteClipboardToPin() } label: {
                menuLabel(title: "从剪贴板钉图", shortcut: appState.pasteToPinHotKeyDisplay, systemImage: "pin.square")
            }
            .buttonStyle(MenuRowButtonStyle())

            Button(action: appState.openHistory) {
                menuLabel(
                    title: history.items.isEmpty ? "截图历史" : "截图历史  \(history.items.count)",
                    shortcut: appState.historyHotKeyDisplay,
                    systemImage: "photo.on.rectangle.angled"
                )
            }
            .buttonStyle(MenuRowButtonStyle())
        }
    }

    private func menuLabel(title: String, shortcut: String, systemImage: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .medium))
                .frame(width: 18)
            Text(title)
            Spacer()
            Text(shortcut)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .padding(.horizontal, 6)
                .frame(height: 20)
                .background(Color.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .accessibilityLabel("快捷键 \(shortcut)")
        }
        .frame(maxWidth: .infinity)
    }

    private var pinControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label(appState.pinnedCount > 0 ? "钉图 · \(appState.pinnedCount) 张" : "钉图设置", systemImage: "pin.fill")
                    .font(.system(size: 12, weight: .semibold))

                Spacer()

                if appState.pinnedCount > 0 {
                    Button(appState.arePinnedWindowsHidden ? "全部显示" : "全部隐藏", action: appState.togglePinnedVisibility)
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(appState.pinnedCount == 0 ? .tertiary : .secondary)
                        .disabled(appState.pinnedCount == 0)
                        .help("临时隐藏或恢复全部桌面钉图")

                    Text("·")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)

                    Button("关闭全部") { confirmClosePins = true }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(appState.pinnedCount == 0 ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.red))
                        .disabled(appState.pinnedCount == 0)
                        .help("关闭所有钉图")
                } else {
                    Text("暂无钉图").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Text("不透明度")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Slider(value: pinOpacityBinding, in: 0.25 ... 1)
                    .controlSize(.small)
                    .accessibilityLabel("钉图透明度")
                Text("\(Int(appState.pinOpacity * 100))%")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }

            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("鼠标穿透")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("按住 ⌥ 可临时操作钉图")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Toggle("允许钉图鼠标穿透", isOn: mousePassthroughBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityHint("统一设置所有钉图的鼠标穿透；穿透态按住 Option 键可随时操作。")
            }
        }
        .padding(12)
        .opticalGlassSurface(cornerRadius: 14, clearStyle: true)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button(action: appState.openSettings) {
                Label("设置…", systemImage: "gearshape")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(OpticalActionStyle())
            .help("打开 SnapX 设置")

            Spacer()

            Button(action: appState.restart) {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(OpticalActionStyle(inset: 8, radius: 14))
            .help("重启 SnapX")
            .accessibilityLabel("重启 SnapX")

            Button("退出 SnapX", action: appState.quit)
                .buttonStyle(OpticalActionStyle())
                .help("退出 SnapX")
        }
    }

    private var pinOpacityBinding: Binding<Double> {
        Binding(
            get: { appState.pinOpacity },
            set: { newValue in appState.updatePinOpacity(newValue) }
        )
    }

    private var mousePassthroughBinding: Binding<Bool> {
        Binding(
            get: { appState.isMousePassthroughEnabled },
            set: { newValue in appState.setMousePassthroughEnabled(newValue) }
        )
    }

    private var appVersion: String {
        if Bundle.main.bundleIdentifier == "com.wuqicheng.snapboard",
           let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            return ver
        }
        return "0.8"
    }

    private var allPermissionsGranted: Bool {
        appState.permissionStatus == .granted && appState.isAccessibilityPermissionGranted
    }
}

struct MenuRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background {
                shape.fill(Color.primary.opacity(configuration.isPressed ? 0.12 : 0))
            }
            .modifier(MenuHoverHighlight(color: Color.primary.opacity(0.08), radius: 9))
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.5)
    }
}
