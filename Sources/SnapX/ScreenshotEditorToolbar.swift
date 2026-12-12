import AppKit
import SwiftUI

enum ScreenshotEditorToolbarMetrics {
    static let buttonSize: CGFloat = 30
    static let toolSpacing: CGFloat = 4
    static let sectionSpacing: CGFloat = 8
    static let horizontalPadding: CGFloat = 12
    static let dividerWidth: CGFloat = 1
    static let height: CGFloat = 46
    static let secondaryCapsuleHeight: CGFloat = 38
    static let secondaryTrackGap: CGFloat = 8
    static let maxOuterSubBubbleHeight: CGFloat = secondaryCapsuleHeight + secondaryTrackGap

    static let pinPillWidth: CGFloat = 60
    static let donePillWidth: CGFloat = 66

    /// Fitting width budget for Row 1: 8 tools + undo/redo/OCR + save/pin + isolated cancel/done pills.
    static var contentWidth: CGFloat {
        let toolCount = CGFloat(ScreenshotEditorTool.allCases.count)
        let toolsGroupWidth = toolCount * buttonSize + max(0, toolCount - 1) * toolSpacing
        let iconActionsWidth: CGFloat = 5 * buttonSize // undo + redo + extract + save + close
        let pillActionsWidth: CGFloat = pinPillWidth + donePillWidth
        let dividersWidth: CGFloat = 3 * dividerWidth
        let gapsWidth: CGFloat = 10 * sectionSpacing // 11 top-level items -> 10 gaps
        return toolsGroupWidth + iconActionsWidth + pillActionsWidth + dividersWidth + gapsWidth + horizontalPadding * 2
    }
}

private struct HighlighterNibIcon: View {
    var body: some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: 5, y: 2))
                path.addLine(to: CGPoint(x: 13, y: 2))
                path.addLine(to: CGPoint(x: 13, y: 7))
                path.addLine(to: CGPoint(x: 5, y: 7))
                path.closeSubpath()
            }
            .stroke(.foreground, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))

            Path { path in
                path.move(to: CGPoint(x: 5.5, y: 8.5))
                path.addLine(to: CGPoint(x: 12.5, y: 8.5))
                path.addLine(to: CGPoint(x: 12.5, y: 12))
                path.addLine(to: CGPoint(x: 5.5, y: 16))
                path.closeSubpath()
            }
            .fill(.foreground)
        }
        .frame(width: 18, height: 18)
        .rotationEffect(.degrees(40))
        .offset(x: -0.5, y: 1.5)
        .accessibilityHidden(true)
    }
}

private struct MosaicToolIcon: View {
    private let shades: [Double] = [1, 0.42, 0.72, 0.58, 0.9, 0.34, 0.4, 0.76, 1]

    var body: some View {
        VStack(spacing: 1.4) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 1.4) {
                    ForEach(0..<3, id: \.self) { column in
                        RoundedRectangle(cornerRadius: 0.8)
                            .fill(.foreground)
                            .opacity(shades[row * 3 + column])
                            .frame(width: 4, height: 4)
                    }
                }
            }
        }
        .frame(width: 15, height: 15)
        .accessibilityHidden(true)
    }
}

private struct EndpointLineToolIcon: View {
    var body: some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: 4, y: 14))
                path.addLine(to: CGPoint(x: 14, y: 4))
            }
            .stroke(.foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            Circle().fill(.foreground).frame(width: 3.8, height: 3.8).offset(x: -5, y: 5)
            Circle().fill(.foreground).frame(width: 3.8, height: 3.8).offset(x: 5, y: -5)
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

private struct RomanTextToolIcon: View {
    var body: some View {
        Text("T")
            .font(.system(size: 14.5, weight: .bold, design: .serif))
            .accessibilityHidden(true)
    }
}

private struct StepCounterToolIcon: View {
    let number: Int
    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(.foreground, lineWidth: 1.5)
                .frame(width: 16.5, height: 16.5)
            Text("\(min(number, 99))")
                .font(.system(size: number >= 10 ? 8.5 : 10, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

/// Row 1: Primary Non-Jumping Optical Glass Capsule Toolbar (matches fusion_01 & fusion_03).
struct ScreenshotEditorToolbarView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var viewModel: ScreenshotEditorViewModel
    let onSelectTool: (ScreenshotEditorTool) -> Void
    let onUndo: () -> Void
    var onRedo: (() -> Void)? = nil
    let onExtractText: () -> Void
    let onSave: () -> Void
    let onPin: () -> Void
    let onClose: () -> Void
    let onDone: () -> Void

    @Namespace private var activeToolNamespace

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: ScreenshotEditorToolbarMetrics.sectionSpacing) {
                HStack(spacing: ScreenshotEditorToolbarMetrics.toolSpacing) {
                    ForEach(ScreenshotEditorTool.allCases) { tool in
                        toolButton(for: tool)
                    }
                }
                .animation(AppMotion.quick(reduceMotion), value: viewModel.activeTool)

                toolbarDivider

                actionIconButton(icon: "arrow.uturn.backward", title: "撤销 (⌘Z)", isDisabled: !viewModel.canUndo, action: onUndo)
                actionIconButton(
                    icon: "arrow.uturn.forward",
                    title: "重做 (⇧⌘Z)",
                    isDisabled: !viewModel.canRedo,
                    action: { onRedo?() ?? viewModel.redoLastAnnotation() }
                )

                if viewModel.isExtractingText {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: ScreenshotEditorToolbarMetrics.buttonSize, height: ScreenshotEditorToolbarMetrics.buttonSize)
                        .accessibilityLabel("正在提取文字")
                        .help("正在提取文字…")
                } else {
                    actionIconButton(icon: "text.viewfinder", title: "提取文字 / 扫码", action: onExtractText)
                }

                toolbarDivider

                actionIconButton(icon: "arrow.down.to.line", title: "保存到下载文件夹", action: onSave)
                pinPillButton

                toolbarDivider

                closeCircleButton
                donePillButton
            }
            .padding(.horizontal, ScreenshotEditorToolbarMetrics.horizontalPadding)
            .frame(height: ScreenshotEditorToolbarMetrics.height)
            .opticalGlassSurface(cornerRadius: 999)
        }
    }

    private func toolButton(for tool: ScreenshotEditorTool) -> some View {
        let isSelected = viewModel.activeTool == tool
        return Button {
            onSelectTool(tool)
        } label: {
            Group {
                switch tool {
                case .highlight:
                    HighlighterNibIcon()
                case .mosaic:
                    MosaicToolIcon()
                case .line:
                    EndpointLineToolIcon()
                case .text:
                    RomanTextToolIcon()
                case .stepCounter:
                    StepCounterToolIcon(number: viewModel.nextStepNumber)
                case .rectangle, .arrow, .pen:
                    Image(systemName: tool.symbolName)
                        .font(.system(size: 14, weight: .semibold))
                }
            }
            .frame(width: 18, height: 18)
            .foregroundStyle(isSelected ? .white : Color.primary)
            .frame(width: ScreenshotEditorToolbarMetrics.buttonSize, height: ScreenshotEditorToolbarMetrics.buttonSize)
            .background {
                if isSelected {
                    Circle()
                        .fill(AppPanelStyle.opticalPrimarySolid)
                        .overlay(Circle().strokeBorder(.white.opacity(0.30), lineWidth: 1))
                        .matchedGeometryEffect(id: "activeEditorToolPill", in: activeToolNamespace)
                }
            }
            .modifier(MenuHoverHighlight(color: Color.primary.opacity(isSelected ? 0 : 0.08), radius: 15))
        }
        .buttonStyle(.plain)
        .help("\(tool.title) (\(tool.shortcutKey))")
        .accessibilityLabel(tool.title)
        .accessibilityHint("快捷键 \(tool.shortcutKey)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var pinPillButton: some View {
        Button(action: onPin) {
            HStack(spacing: 4) {
                Image(systemName: "pin")
                    .font(.system(size: 11.5, weight: .semibold))
                Text("钉住")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Color.primary)
            .frame(width: ScreenshotEditorToolbarMetrics.pinPillWidth, height: ScreenshotEditorToolbarMetrics.buttonSize)
            .background(AppPanelStyle.controlFill, in: Capsule())
            .modifier(MenuHoverHighlight(color: Color.primary.opacity(0.09), radius: 15))
        }
        .buttonStyle(.plain)
        .help("复制并钉在原位 (P)")
        .accessibilityLabel("复制并钉住")
    }

    private var closeCircleButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(AppPanelStyle.secondaryText)
                .frame(width: ScreenshotEditorToolbarMetrics.buttonSize, height: ScreenshotEditorToolbarMetrics.buttonSize)
                .modifier(MenuHoverHighlight(color: Color.primary.opacity(0.10), radius: 15))
        }
        .buttonStyle(.plain)
        .help("取消截图 (Esc)")
        .accessibilityLabel("取消")
    }

    private var donePillButton: some View {
        Button(action: onDone) {
            HStack(spacing: 4) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11.5, weight: .bold))
                Text("完成")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(width: ScreenshotEditorToolbarMetrics.donePillWidth, height: ScreenshotEditorToolbarMetrics.buttonSize)
        }
        .buttonStyle(OpticalActionStyle(.primary, height: ScreenshotEditorToolbarMetrics.buttonSize, inset: 0, radius: 15))
        .help("复制到剪贴板并完成 (Return)")
        .accessibilityLabel("复制并完成")
    }

    private var toolbarDivider: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.14))
            .frame(width: ScreenshotEditorToolbarMetrics.dividerWidth, height: 18)
    }

    private func actionIconButton(
        icon: String,
        title: String,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(
                    isDisabled
                        ? (colorScheme == .dark ? Color.white.opacity(0.28) : Color.primary.opacity(0.26))
                        : Color.primary.opacity(0.88)
                )
                .frame(width: ScreenshotEditorToolbarMetrics.buttonSize, height: ScreenshotEditorToolbarMetrics.buttonSize)
                .modifier(MenuHoverHighlight(color: Color.primary.opacity(0.08), radius: 15))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Row 2: Outer-Track Secondary Parameter Capsule (Inline 7 Color Swatches + Live Contextual Sliders, 0pt Main Bar Jump).
/// Matches fusion_01 Stage 1 (`[ 🔴 🟠 🟡 🟢 🔵 🟣 ⚪️ | 描边 ━━━●━━━ 4 pt | ... ]`).
struct ScreenshotEditorSecondaryCapsuleView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var viewModel: ScreenshotEditorViewModel
    let hasActiveTextDraft: Bool
    let onCommitTextDraft: () -> Void

    private var highlightTransparencyPercent: Int {
        Int(((1 - viewModel.highlightOpacity) * 100).rounded())
    }

    var body: some View {
        HStack(spacing: 10) {
            // 1. Inline 7 Color Swatches
            if viewModel.activeTool.supportsColorSelection {
                HStack(spacing: 7) {
                    ForEach(ScreenshotAnnotationColor.allCases) { color in
                        let isSelected = viewModel.selectedColor == color
                        Button {
                            viewModel.selectedColor = color
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(color.swiftUIColor)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                color == .black
                                                    ? Color.white.opacity(colorScheme == .dark ? 0.42 : 0.16)
                                                    : Color.black.opacity(color == .white ? 0.25 : 0.12),
                                                lineWidth: 0.9
                                            )
                                    )
                                    .frame(width: 16, height: 16)

                                if isSelected {
                                    Circle()
                                        .strokeBorder(colorScheme == .dark ? Color.white : AppPanelStyle.opticalPrimarySolid, lineWidth: 2)
                                        .frame(width: 22, height: 22)
                                }
                            }
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(color.localizedName)
                        .accessibilityLabel(color.localizedName)
                        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    }
                }

            } else {
                Label(viewModel.solidRedaction ? "实色遮盖" : "像素模糊",
                      systemImage: viewModel.solidRedaction ? "rectangle.fill" : "square.grid.3x3.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppPanelStyle.opticalHighlightText)
                    .frame(minWidth: 84)
            }

            capsuleDivider

            // 2. Contextual Tool Parameter Controls
            contextualParameters
        }
        .padding(.horizontal, 14)
        .frame(height: ScreenshotEditorToolbarMetrics.secondaryCapsuleHeight)
        .opticalGlassSurface(cornerRadius: 999)
        .tint(AppPanelStyle.opticalAccentBright)
    }

    @ViewBuilder
    private var contextualParameters: some View {
        switch viewModel.activeTool {
        case .rectangle, .arrow, .line, .pen:
            HStack(spacing: 8) {
                Text("描边")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppPanelStyle.secondaryText)
                Slider(value: Binding(
                    get: { viewModel.strokeLineWidth },
                    set: { viewModel.strokeLineWidth = $0.rounded() }
                ), in: 2...12)
                    .controlSize(.small)
                    .frame(width: 96)
                    .accessibilityLabel("描边粗细")
                Text("\(Int(viewModel.strokeLineWidth)) pt")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .frame(width: 34, alignment: .trailing)

                capsuleDivider

                Text("\(viewModel.activeTool.title) · 按 \(viewModel.activeTool.shortcutKey) 选择")
                    .font(.system(size: 11))
                    .foregroundStyle(AppPanelStyle.descriptionText)
                    .lineLimit(1)
            }

        case .highlight:
            HStack(spacing: 8) {
                Text("透明度")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppPanelStyle.secondaryText)
                Slider(value: Binding(
                    get: { 1 - viewModel.highlightOpacity },
                    set: { viewModel.highlightOpacity = 1 - ($0 * 100).rounded() / 100 }
                ), in: 0.15...0.85)
                .controlSize(.small)
                .frame(width: 82)
                .accessibilityLabel("高亮透明度")
                Text("\(highlightTransparencyPercent)%")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)

                capsuleDivider

                Text("笔刷")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppPanelStyle.secondaryText)
                Slider(value: Binding(
                    get: { viewModel.highlightBrushSize },
                    set: { viewModel.highlightBrushSize = $0.rounded() }
                ), in: 8...64)
                    .controlSize(.small)
                    .frame(width: 82)
                    .accessibilityLabel("荧光笔笔刷大小")
                Text("\(Int(viewModel.highlightBrushSize)) pt")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
            }

        case .mosaic:
            HStack(spacing: 8) {
                Text("笔刷")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppPanelStyle.secondaryText)
                Slider(value: Binding(
                    get: { viewModel.mosaicBrushSize },
                    set: { viewModel.mosaicBrushSize = $0.rounded() }
                ), in: 8...100)
                .controlSize(.small)
                .frame(width: 120)
                .accessibilityLabel("马赛克笔刷大小")
                Text("\(Int(viewModel.mosaicBrushSize)) pt")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .frame(width: 40, alignment: .trailing)

                capsuleDivider

                Toggle("实色遮盖", isOn: $viewModel.solidRedaction)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("仅影响接下来绘制的笔迹。普通马赛克不是实色遮挡。")
                Text(viewModel.solidRedaction ? "新笔迹不透明" : "敏感信息请用实色")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(AppPanelStyle.descriptionText)
                    .lineLimit(1)
            }

        case .text:
            HStack(spacing: 8) {
                Text("字号")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AppPanelStyle.secondaryText)
                Slider(value: Binding(
                    get: { viewModel.textFontSize },
                    set: { viewModel.textFontSize = ($0 / 2).rounded() * 2 }
                ), in: 12...72)
                    .controlSize(.small)
                    .frame(width: 88)
                    .accessibilityLabel("文字字号")
                Text("\(Int(viewModel.textFontSize)) pt")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .frame(width: 38, alignment: .trailing)

                capsuleDivider

                HStack(spacing: 4) {
                    textFormatToggle(icon: "bold", title: "加粗", isOn: viewModel.textIsBold) { viewModel.textIsBold.toggle() }
                    textFormatToggle(icon: "italic", title: "斜体", isOn: viewModel.textIsItalic) { viewModel.textIsItalic.toggle() }
                    textFormatToggle(icon: "underline", title: "下划线", isOn: viewModel.textIsUnderline) { viewModel.textIsUnderline.toggle() }
                }

                if hasActiveTextDraft {
                    capsuleDivider
                    Button("完成输入", action: onCommitTextDraft)
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(AppPanelStyle.opticalPrimarySolid, in: Capsule())
                }
            }

        case .stepCounter:
            HStack(spacing: 8) {
                Text("当前序号 #\(viewModel.nextStepNumber)")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(AppPanelStyle.opticalHighlightText)

                capsuleDivider

                Text("点击放置 · ⌘Z 回退序号")
                    .font(.system(size: 11))
                    .foregroundStyle(AppPanelStyle.descriptionText)
                    .lineLimit(1)
            }
        }
    }

    private var capsuleDivider: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.14))
            .frame(width: 1, height: 15)
    }

    private func textFormatToggle(icon: String, title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: isOn ? .bold : .semibold))
                .foregroundStyle(isOn ? .white : Color.primary)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isOn ? AppPanelStyle.opticalPrimarySolid : Color.primary.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}
