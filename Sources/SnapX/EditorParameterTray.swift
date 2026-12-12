import SwiftUI

/// Row 2: Outer-Track Secondary Parameter Capsule (Inline Color Swatches + Live Contextual Sliders, 0pt Main Bar Jump).
struct ScreenshotEditorSecondaryCapsuleView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var viewModel: ScreenshotEditorViewModel
    let hasActiveTextDraft: Bool
    let onCommitTextDraft: () -> Void
    var availableWidth: CGFloat = ScreenshotEditorToolbarMetrics.contentWidth
    var opensAbove = false
    @Namespace private var tray

    private var tool: ScreenshotEditorTool { viewModel.activeTool }
    private var toolName: String {
        switch tool {
        case .arrow: "箭头"
        case .mosaic: "遮盖"
        case .stepCounter: "序号"
        default: tool.title
        }
    }

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            Group {
                if viewModel.parametersExpanded {
                    ViewThatFits(in: .horizontal) {
                        options.fixedSize()
                        ScrollView(.horizontal) { options.fixedSize() }
                            .frame(width: max(1, availableWidth - 32), height: 35)
                            .id(tool)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: ScreenshotEditorToolbarMetrics.secondaryCapsuleHeight)
                } else {
                    collapsedButton
                }
            }
            .prismGlass(in: Capsule())
            .glassEffectID("editor.parameters", in: tray)
            .glassEffectTransition(reduceMotion ? .identity : .matchedGeometry)
        }
        .font(.system(size: 13))
        .tint(AppPanelStyle.opticalHighlightText)
        .animation(AppMotion.quick(reduceMotion), value: viewModel.parametersExpanded)
        .animation(AppMotion.quick(reduceMotion), value: tool)
    }

    private var collapsedButton: some View {
        Button {
            viewModel.parametersExpanded = true
        } label: {
            HStack(spacing: 8) {
                if tool.supportsColorSelection {
                    swatch(viewModel.selectedColor, diameter: 13)
                } else {
                    Image(systemName: viewModel.solidRedaction ? "rectangle.fill" : "square.grid.3x3.fill")
                }
                Text(tool == .mosaic ? (viewModel.solidRedaction ? "实色遮盖" : "马赛克") : toolName)
                Image(systemName: opensAbove ? "chevron.up" : "chevron.down").font(.caption)
            }
            .padding(.horizontal, 14)
            .frame(height: 31)
            .contentShape(Capsule())
            .modifier(MenuHoverHighlight(color: Color.primary.opacity(0.08), radius: 16))
        }
        .buttonStyle(.plain)
        .help("展开\(toolName)参数")
        .accessibilityLabel("展开\(toolName)参数")
        .accessibilityValue(tool.supportsColorSelection ? viewModel.selectedColor.localizedName : (viewModel.solidRedaction ? "实色" : "马赛克"))
        .accessibilityIdentifier("SnapX.editor.parameters.expand")
    }

    private var options: some View {
        HStack(spacing: 8) {
            Text(toolName).fontWeight(.semibold)
            divider
            if tool.supportsColorSelection {
                // Keep all nine existing colors available, including yellow and dark red.
                HStack(spacing: 0) {
                    ForEach(ScreenshotAnnotationColor.allCases) { color in
                        let selected = viewModel.selectedColor == color
                        Button { viewModel.selectedColor = color } label: {
                            swatch(color, diameter: 17)
                                .overlay {
                                    if selected {
                                        Circle().strokeBorder(.primary, lineWidth: 1.5).frame(width: 23, height: 23)
                                    }
                                }
                                .frame(width: 25, height: 31)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(color.localizedName)
                        .accessibilityLabel(color.localizedName)
                        .accessibilityAddTraits(selected ? [.isSelected] : [])
                    }
                }
                divider
            }
            contextualParameters
        }
    }

    private func swatch(_ color: ScreenshotAnnotationColor, diameter: CGFloat) -> some View {
        Circle().fill(color.swiftUIColor)
            .frame(width: diameter, height: diameter)
            .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
    }

    private var divider: some View { Divider().frame(height: 16) }

    @ViewBuilder private var contextualParameters: some View {
        switch tool {
        case .rectangle, .arrow, .line, .pen:
            measurement("描边粗细", value: $viewModel.strokeLineWidth, range: 2...12)
        case .highlight:
            Image(systemName: "circle.lefthalf.filled").accessibilityHidden(true).help("透明度")
            measurement("高亮透明度", value: Binding(
                get: { ((1 - viewModel.highlightOpacity) * 100).rounded() },
                set: { viewModel.highlightOpacity = 1 - $0 / 100 }
            ), range: 15...85, unit: "%")
            divider
            measurement("高亮笔刷大小", value: $viewModel.highlightBrushSize, range: 8...64)
        case .mosaic:
            Toggle("实色遮盖", isOn: $viewModel.solidRedaction)
                .toggleStyle(.switch).controlSize(.small)
                .help("仅影响接下来绘制的笔迹。普通马赛克不是实色遮挡。")
            Text(viewModel.solidRedaction ? "新笔迹不透明" : "模糊不等于遮盖")
                .foregroundStyle(AppPanelStyle.secondaryText)
            divider
            measurement("遮盖笔刷大小", value: $viewModel.mosaicBrushSize, range: 8...100)
        case .text:
            measurement("文字字号", value: $viewModel.textFontSize, range: 12...72, step: 2)
            divider
            HStack(spacing: 2) {
                textFormatToggle("bold", title: "加粗", isOn: $viewModel.textIsBold)
                textFormatToggle("italic", title: "斜体", isOn: $viewModel.textIsItalic)
                textFormatToggle("underline", title: "下划线", isOn: $viewModel.textIsUnderline)
            }
            if hasActiveTextDraft {
                Button("完成输入", action: onCommitTextDraft)
                    .buttonStyle(OpticalActionStyle(.neutral, height: 28, radius: 14))
            }
        case .stepCounter:
            Text("下一步 \(viewModel.nextStepNumber)").fontWeight(.semibold).monospacedDigit()
            divider
            Text("点击放置 · ⌘Z 回退序号").foregroundStyle(AppPanelStyle.secondaryText)
        }
    }

    private func measurement<Value: BinaryFloatingPoint>(
        _ name: String, value: Binding<Value>, range: ClosedRange<Value>, step: Value.Stride = 1, unit: String = " pt"
    ) -> some View where Value.Stride: BinaryFloatingPoint {
        let text = "\(Int(value.wrappedValue.rounded()))\(unit)"
        return HStack(spacing: 5) {
            Slider(value: value, in: range, step: step)
                .controlSize(.small).frame(width: 77)
                .accessibilityLabel(name)
                .accessibilityValue(text)
                .help(name)
            Text(text).monospacedDigit().frame(width: 44, alignment: .trailing).accessibilityHidden(true)
        }
    }

    private func textFormatToggle(_ icon: String, title: String, isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isOn.wrappedValue ? Color.white : Color.primary)
                .frame(width: 26, height: 26)
                .background(isOn.wrappedValue ? AppPanelStyle.opticalPrimarySolid : AppPanelStyle.controlFill, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn.wrappedValue ? [.isSelected] : [])
    }
}
