import SwiftUI

/// Shared by the wide sidebar and narrow, single-column presentation.
struct SettingsChoiceList<Option: Identifiable & Equatable>: View {
    let options: [Option]
    @Binding var selection: Option
    let twoColumns: Bool
    let presentation: (Option) -> (icon: String, title: String, detail: String)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Group {
            if twoColumns {
                HStack(alignment: .top, spacing: SettingsPaneLayout.columnSpacing) { choices }
            } else {
                VStack(spacing: 10) { choices }
            }
        }
        .animation(AppMotion.quick(reduceMotion), value: selection)
    }

    private var choices: some View {
        ForEach(options) { option in
            let value = presentation(option)
            let selected = option == selection
            let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
            Button { if !selected { selection = option } } label: {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 10) {
                        Image(systemName: value.icon).font(.system(size: 20)).frame(height: 23)
                        if !twoColumns { Text(value.title).font(.headline) }
                        Spacer(minLength: 0)
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 15)).foregroundStyle(selected ? Color.primary : Color.secondary)
                    }
                    if twoColumns { Text(value.title).font(.headline) }
                    Text(value.detail).font(.callout).foregroundStyle(AppPanelStyle.descriptionText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(15).frame(maxWidth: .infinity, minHeight: twoColumns ? 126 : 82, alignment: .topLeading)
                .background(selected ? AppPanelStyle.opticalPrimarySolid.opacity(0.11) : AppPanelStyle.cardSurfaceFill, in: shape)
                .overlay {
                    shape.strokeBorder(selected ? AppPanelStyle.opticalHighlightText : .primary.opacity(contrast == .increased ? 0.55 : 0.1),
                                       lineWidth: selected ? 1.6 : 1)
                }
                .contentShape(shape)
            }
            .buttonStyle(.plain).modifier(MenuHoverHighlight(color: .primary.opacity(0.05), radius: 15))
            .accessibilityLabel(value.title).accessibilityHint(value.detail)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

struct SettingsWorkflow: View {
    @ObservedObject var appState: AppState
    let twoColumns: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("截图后").font(.headline)
            PostCapturePicker(mode: $appState.postCaptureLandingMode) { selection in
                SettingsChoiceList(options: PostCaptureLandingMode.allCases,
                                   selection: selection, twoColumns: twoColumns) { mode in
                    switch mode {
                    case .directAnnotate: ("pencil.tip", "原地标注", "先编辑，复制或钉住时再写入剪贴板。")
                    case .quickAccessCard: ("bolt", "松手即复制", "立即复制原图并加入历史，显示快捷卡片。")
                    }
                }
            }
            Group {
                if appState.postCaptureLandingMode == .quickAccessCard {
                    ViewThatFits(in: .horizontal) {
                        HStack {
                            Text("自动收起卡片").fixedSize()
                            Spacer(minLength: 12)
                            duration
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("自动收起卡片")
                            duration
                        }
                    }
                } else {
                    Label("需要遮挡敏感信息时，建议先标注再复制。", systemImage: "lock")
                        .foregroundStyle(AppPanelStyle.descriptionText).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .animation(AppMotion.quick(reduceMotion), value: appState.postCaptureLandingMode)
            Divider()
            Text("钉图边框").font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { preview; borderControl.fixedSize() }
                VStack(alignment: .leading, spacing: 14) { preview; borderControl }
            }
            HStack(spacing: 12) {
                Text("钉图不透明度")
                Slider(value: Binding(get: { appState.pinOpacity }, set: appState.updatePinOpacity), in: 0.25 ... 1)
                    .controlSize(.small).accessibilityLabel("钉图不透明度")
                Text("\(Int((appState.pinOpacity * 100).rounded()))%")
                    .monospacedDigit().frame(width: 42, alignment: .trailing)
            }
            .help("调整所有钉图的不透明度。按住 ⌘ 滚动可单独调整。")
        }
    }

    private var duration: some View {
        OpticalInlinePillSelector(items: QuickAccessDismissDuration.allCases,
                                  selection: $appState.quickAccessDismissDuration, title: \.title)
            .accessibilityLabel("自动收起卡片")
            .accessibilityHint("悬停或拖动时暂停计时")
            .help("悬停或拖动时暂停计时。")
    }

    private var preview: some View {
        PinStylePreview(style: appState.pinnedStickerRimStyle).opacity(appState.pinOpacity)
    }

    private var borderControl: some View {
        VStack(alignment: .leading, spacing: 9) {
            OpticalInlinePillSelector(items: PinnedStickerRimStyle.allCases,
                                      selection: $appState.pinnedStickerRimStyle, title: \.shortTitle)
                .accessibilityLabel("默认钉图边框")
            Text("可在单张钉图上单独调整。")
            Text("穿透时按住 ⌥ 可临时操作。")
        }
        .font(.callout).foregroundStyle(AppPanelStyle.descriptionText)
    }
}

/// Synthetic sample only: changing the border must never access real history.
private struct PinStylePreview: View {
    let style: PinnedStickerRimStyle
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            let water = Color(red: 0.20, green: 0.53, blue: 0.69)
            let sky = Color(red: 0.99, green: 0.91, blue: 0.78)
            let shore = Color(red: 0.04, green: 0.17, blue: 0.27)
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Gradient(colors: [water, sky, water]), startPoint: .zero,
                                               endPoint: CGPoint(x: 0, y: size.height)))
            context.fill(Path(ellipseIn: CGRect(x: 34, y: 15, width: 13, height: 13)),
                         with: .color(Color(red: 1, green: 0.68, blue: 0.37)))
            for layer in 0...3 {
                var ridge = Path()
                ridge.move(to: CGPoint(x: 0, y: 47))
                for x in 0...123 {
                    let y = 30 + Double(layer) * 5 - abs(Double(x) - 63) * 0.23
                        + sin(Double(x) * 0.12 + Double(layer)) * 3 + sin(Double(x) * 0.47) * 0.9
                    ridge.addLine(to: CGPoint(x: Double(x), y: y))
                }
                ridge.addLine(to: CGPoint(x: size.width, y: 47))
                ridge.closeSubpath()
                context.fill(ridge, with: .color(shore.opacity(0.13 + 0.18 * Double(layer))))
            }
            var sail = Path()
            sail.move(to: CGPoint(x: 76, y: 42))
            sail.addLine(to: CGPoint(x: 76, y: 54))
            sail.addLine(to: CGPoint(x: 69, y: 54))
            sail.closeSubpath()
            context.fill(sail, with: .color(.white))
            context.fill(Path(CGRect(x: 68, y: 55, width: 13, height: 2)), with: .color(shore))
        }
        .frame(width: 123, height: 72)
        .clipShape(.rect(cornerRadius: style.innerCornerRadius))
        .padding(style.rimWidth)
        .background(style.rimFill(in: scheme), in: .rect(cornerRadius: style.outerCornerRadius))
        .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
        .frame(width: 139, height: 88)
        .animation(AppMotion.quick(reduceMotion), value: style)
        .accessibilityHidden(true)
    }
}
