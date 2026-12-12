import AppKit
import SwiftUI

/// The bitmap, toolbar and inspector have different lifetimes and observe just the values they draw.
@MainActor @Observable
final class PinnedInteractionState {
    var rimStyle: PinnedStickerRimStyle
    var opacity: Double
    var isPassthrough = false
    var isOptionWakeActive = false
    var layout = PinControlLayout.regular
    var inspectorVisible = false
    var feedback: (symbol: String, message: String)?

    init(rimStyle: PinnedStickerRimStyle, opacity: Double) {
        self.rimStyle = rimStyle
        self.opacity = min(max(opacity, 0.25), 1)
    }
}

@MainActor
struct PinnedCommands {
    let copy: () -> Void
    let extractText: (() -> Void)?
    let reannotate: (() -> Void)?
    let toggleInspector: () -> Void
    let selectRimStyle: (PinnedStickerRimStyle) -> Void
    let setOpacity: (Double) -> Void
    let togglePassthrough: () -> Void
    let fit: () -> Void
    let actualSize: () -> Void
    let close: () -> Void
}

private struct PinButton: View {
    let symbol: String
    let title: String
    let selected: Bool
    let action: (() -> Void)?

    init(_ symbol: String, _ title: String, selected: Bool = false, action: (() -> Void)?) {
        self.symbol = symbol
        self.title = title
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button { action?() } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .frame(width: PinControlLayout.button, height: PinControlLayout.button)
                .contentShape(Rectangle())
                .foregroundStyle(selected ? AppPanelStyle.opticalHighlightText : Color.primary)
                .background(Color.primary.opacity(selected ? 0.10 : 0), in: Circle())
                .modifier(MenuHoverHighlight(color: Color.primary.opacity(0.08), radius: 18))
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
        .opacity(action == nil ? 0.45 : 1)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PinImageCommands: View {
    let commands: PinnedCommands
    var includeCopy = true
    var body: some View {
        if includeCopy { PinButton("doc.on.doc", "复制原图", action: commands.copy) }
        PinButton("text.viewfinder", "提取文字或扫码", action: commands.extractText)
        PinButton("pencil.tip", "重新标注", action: commands.reannotate)
    }
}

struct PinnedActionBar: View {
    let state: PinnedInteractionState
    let commands: PinnedCommands

    var body: some View {
        HStack(spacing: PinControlLayout.spacing) {
            switch state.layout {
            case .regular:
                PinImageCommands(commands: commands)
                Divider().frame(width: 1, height: 16)
            case .compact:
                PinButton("doc.on.doc", "复制原图", action: commands.copy)
            case .minimal:
                EmptyView()
            }
            PinButton(state.layout == .regular ? "slider.horizontal.3" : "ellipsis",
                      state.layout == .regular ? "钉图外观与缩放" : "更多钉图操作",
                      selected: state.inspectorVisible, action: commands.toggleInspector)
            PinButton("xmark", "关闭钉图", action: commands.close)
        }
        .padding(PinControlLayout.inset)
        .prismGlass(in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(state.isPassthrough && state.isOptionWakeActive ? "钉图操作，按住 Option 临时操作" : "钉图操作")
    }
}

struct PinnedInspector: View {
    let state: PinnedInteractionState
    let commands: PinnedCommands

    var body: some View {
        VStack(spacing: 9) {
            Picker("钉图边框", selection: Binding(get: { state.rimStyle }, set: { commands.selectRimStyle($0) })) {
                ForEach(PinnedStickerRimStyle.allCases) { style in
                    Text(style.shortTitle).tag(style)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .accessibilityLabel("钉图边框")
            HStack(spacing: 10) {
                Text("不透明度")
                Slider(value: Binding(get: { state.opacity }, set: { commands.setOpacity($0) }), in: 0.25...1, step: 0.01)
                    .accessibilityLabel("此钉图不透明度")
                    .accessibilityValue(opacityText)
                Text(opacityText).monospacedDigit().frame(width: 42, alignment: .trailing).accessibilityHidden(true)
            }
            .font(.system(size: 13, weight: .medium))
            Divider()
            HStack(spacing: 5) {
                if state.layout != .regular {
                    PinImageCommands(commands: commands, includeCopy: state.layout == .minimal)
                }
                PinButton("arrow.up.left.and.arrow.down.right", "适合窗口", action: commands.fit)
                PinButton("1.magnifyingglass", "100% 原始像素", action: commands.actualSize)
                Spacer(minLength: 0)
                PinButton(state.isPassthrough ? "cursorarrow.rays" : "cursorarrow",
                          state.isPassthrough ? "关闭鼠标穿透" : "开启鼠标穿透",
                          selected: state.isPassthrough, action: commands.togglePassthrough)
            }
        }
        .padding(.horizontal, 16)
        .frame(width: PinnedAccessoryLayout.inspectorSize.width, height: PinnedAccessoryLayout.inspectorSize.height)
        .prismGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var opacityText: String { "\(Int((state.opacity * 100).rounded()))%" }
}

struct PinnedFeedback: View {
    let state: PinnedInteractionState

    var body: some View {
        HStack(spacing: 6) {
            if let feedback = state.feedback {
                Image(systemName: feedback.symbol).foregroundStyle(AppPanelStyle.opticalHighlightText)
                Text(feedback.message).monospacedDigit().lineLimit(1)
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .frame(width: PinnedAccessoryLayout.feedbackSize.width, height: PinnedAccessoryLayout.feedbackSize.height)
        .prismGlass(in: Capsule())
        .accessibilityElement(children: .combine)
    }
}
