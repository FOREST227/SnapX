import AppKit
import SwiftUI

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
            .font(.system(size: 19, weight: .bold, design: .serif))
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
    private typealias Metrics = ScreenshotEditorToolbarMetrics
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
    var availableWidth: CGFloat = ScreenshotEditorToolbarMetrics.contentWidth

    @Namespace private var activeToolNamespace
    private var metrics: Metrics { Metrics(availableWidth: availableWidth) }
    private var tools: [ScreenshotEditorTool] { metrics.visibleTools(selected: viewModel.activeTool) }

    var body: some View {
        if availableWidth < metrics.width {
            ScrollView(.horizontal) { row }.frame(width: availableWidth, height: Metrics.height)
        } else {
            row
        }
    }

    private var row: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: Metrics.sectionSpacing) {
                HStack(spacing: Metrics.toolSpacing) {
                    ForEach(tools) { tool in toolButton(for: tool) }
                    if metrics.usesToolMenu {
                        overflowMenu("其他标注工具", icon: "ellipsis", side: metrics.toolSide) {
                            ForEach(ScreenshotEditorTool.allCases.filter { !tools.contains($0) }) { tool in
                                Button("\(tool.title)  (\(tool.shortcutKey))", systemImage: tool.symbolName) {
                                    onSelectTool(tool)
                                }
                            }
                        }
                    }
                }
                .frame(width: metrics.drawingWidth, height: Metrics.height)
                .prismGlass(in: Capsule())
                .animation(AppMotion.quick(reduceMotion), value: viewModel.activeTool)

                editGroup
                    .padding(.horizontal, Metrics.inset)
                    .frame(height: Metrics.height)
                    .prismGlass(in: Capsule())

                HStack(spacing: Metrics.deliverySpacing) {
                    actionIconButton(icon: "xmark", title: "取消截图 (Esc)", action: onClose)
                    actionIconButton(icon: "pin", title: "复制并钉在原位 (P)", action: onPin)
                    Button(action: onDone) {
                        Label("复制", systemImage: "checkmark")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: Metrics.copyWidth)
                    }
                    .buttonStyle(OpticalActionStyle(.primary, height: 35, inset: 0, radius: 18))
                    .help("复制标注图并关闭 (Return)")
                    .accessibilityLabel("复制")
                    .accessibilityHint("将当前图像复制到剪贴板并关闭编辑器，快捷键为回车")
                    .accessibilityIdentifier("SnapX.editor.copy")
                }
                .padding(.horizontal, Metrics.inset)
                .frame(height: Metrics.height)
                .prismGlass(in: Capsule())
            }
        }
    }

    @ViewBuilder private var editGroup: some View {
        if metrics.usesEditMenu {
            overflowMenu("编辑与保存", icon: viewModel.isExtractingText ? "hourglass" : "ellipsis.circle", side: Metrics.actionSize) {
                Button("撤销 (⌘Z)", systemImage: "arrow.uturn.backward", action: onUndo).disabled(!viewModel.canUndo)
                Button("重做 (⇧⌘Z)", systemImage: "arrow.uturn.forward", action: redo).disabled(!viewModel.canRedo)
                Divider()
                Button(viewModel.isExtractingText ? "正在提字…" : "提字与扫码", systemImage: "text.viewfinder", action: onExtractText)
                    .disabled(viewModel.isExtractingText)
                Button("保存到下载文件夹", systemImage: "square.and.arrow.down", action: onSave)
            }
        } else {
            HStack(spacing: 0) {
                actionIconButton(icon: "arrow.uturn.backward", title: "撤销 (⌘Z)", isDisabled: !viewModel.canUndo, action: onUndo)
                actionIconButton(icon: "arrow.uturn.forward", title: "重做 (⇧⌘Z)", isDisabled: !viewModel.canRedo, action: redo)
                Divider().frame(width: Metrics.dividerWidth, height: 18)
                if viewModel.isExtractingText {
                    ProgressView().controlSize(.small)
                        .frame(width: Metrics.actionSize, height: Metrics.actionSize)
                        .accessibilityLabel("正在提取文字")
                        .help("正在提取文字…")
                } else {
                    actionIconButton(icon: "text.viewfinder", title: "提字与扫码", action: onExtractText)
                }
                actionIconButton(icon: "square.and.arrow.down", title: "保存到下载文件夹", action: onSave)
            }
        }
    }

    private func redo() {
        if let onRedo { onRedo() } else { viewModel.redoLastAnnotation() }
    }

    private func overflowMenu(_ title: String, icon: String, side: CGFloat, @ViewBuilder content: () -> some View) -> some View {
        Menu(content: content) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .frame(width: side, height: 35)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .frame(width: side)
        .help(title)
        .accessibilityLabel(title)
    }

    private func toolButton(for tool: ScreenshotEditorTool) -> some View {
        let isSelected = viewModel.activeTool == tool
        let expandAction = viewModel.parametersExpanded ? "收起参数" : "展开参数"
        return Button {
            onSelectTool(tool)
        } label: {
            Group {
                switch tool {
                case .line: EndpointLineToolIcon()
                case .text: RomanTextToolIcon()
                case .stepCounter: StepCounterToolIcon(number: viewModel.nextStepNumber)
                case .rectangle, .arrow, .pen, .highlight, .mosaic:
                    Image(systemName: tool.symbolName).font(.system(size: 16, weight: .medium))
                }
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .frame(width: metrics.toolSide, height: Metrics.buttonSize)
            .background {
                if isSelected {
                    Circle().fill(AppPanelStyle.opticalPrimarySolid)
                        .matchedGeometryEffect(id: "activeEditorToolPill", in: activeToolNamespace)
                }
            }
            .contentShape(Rectangle())
            .modifier(MenuHoverHighlight(color: Color.primary.opacity(isSelected ? 0 : 0.08), radius: 18))
        }
        .buttonStyle(.plain)
        .help("\(tool.title) (\(tool.shortcutKey))" + (isSelected ? " · \(expandAction)" : ""))
        .accessibilityLabel(tool.title)
        .accessibilityHint(isSelected ? expandAction : "快捷键 \(tool.shortcutKey)")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("SnapX.editor.tool.\(tool.rawValue)")
    }

    private func actionIconButton(icon: String, title: String, isDisabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.primary.opacity(isDisabled ? 0.40 : 1))
                .frame(width: Metrics.actionSize, height: Metrics.buttonSize)
                .contentShape(Rectangle())
                .modifier(MenuHoverHighlight(color: Color.primary.opacity(isDisabled ? 0 : 0.08), radius: 18))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .help(title)
        .accessibilityLabel(title)
    }
}
