import AppKit
import SwiftUI

extension PinnedStickerRimStyle {
    /// The settings sample and desktop pin use the same opaque mat in either appearance.
    func rimFill(in scheme: ColorScheme) -> Color {
        let obsidian = Color(white: 0.12)
        return switch self {
        case .adaptive: scheme == .dark ? obsidian : .white
        case .porcelainLight: .white
        case .obsidianDark: obsidian
        case .frameless: .clear
        }
    }
}

struct PinnedScreenshotView: View {
    let image: NSImage
    let imageID: UUID
    @ObservedObject var zoom: ImageZoomState
    let interaction: PinnedInteractionState
    let animateRimEntrance: Bool
    let commands: PinnedCommands
    let onAdjustOpacityDelta: (CGFloat) -> Void
    let onZoom: (Int) -> Void

    @State private var rimRevealed = false
    @State private var didMountZoomObserver = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let style = interaction.rimStyle
        let innerRadius = style == .frameless ? style.innerCornerRadius : 10
        let outerShape = RoundedRectangle(cornerRadius: style == .frameless ? style.outerCornerRadius : 17,
                                          style: .continuous)
        ZStack {
            // Only the solid mat fades in. The bitmap never scales or moves during the transition.
            outerShape.fill(style.rimFill(in: colorScheme))
                .overlay(outerShape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.54 : 0.10), lineWidth: 1))
                .opacity(!animateRimEntrance || rimRevealed ? 1 : 0)
                .background(PinnedDragHandle(onTogglePassthrough: commands.togglePassthrough))

            ZoomableImageViewer(
                image: image,
                imageID: imageID,
                zoom: zoom,
                pinnedMode: true,
                cornerRadius: innerRadius,
                onCommandScrollOpacityDelta: onAdjustOpacityDelta
            )
            .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
            .padding(style.rimWidth)
        }
        .overlay(PinnedResizeBorder())
        .onAppear {
            withAnimation(AppMotion.enter(reduceMotion)) { rimRevealed = true }
            DispatchQueue.main.async { didMountZoomObserver = true }
        }
        .onChange(of: zoom.percent) { _, percent in
            if didMountZoomObserver { onZoom(percent) }
        }
        .help("滚轮缩放 · ⌘+滚轮调整不透明度 · 拖动边框或按住 ⌥ 拖动图片 · 双击边框切换鼠标穿透")
        .contextMenu {
            Button("适合窗口", action: commands.fit)
            Button("100% 原始像素", action: commands.actualSize)
            Divider()
            Button("复制图片", action: commands.copy)
            if let extractText = commands.extractText { Button(CaptureShortcutAction.ocrCapture.title, action: extractText) }
            if let reannotate = commands.reannotate { Button("重新标注", action: reannotate) }
            Divider()
            Menu("钉图边框") {
                ForEach(PinnedStickerRimStyle.allCases) { style in
                    Button { commands.selectRimStyle(style) } label: {
                        if interaction.rimStyle == style { Label(style.title, systemImage: "checkmark") }
                        else { Text(style.title) }
                    }
                }
            }
            Button(interaction.isPassthrough ? "关闭鼠标穿透" : "开启鼠标穿透", action: commands.togglePassthrough)
            Divider()
            Button("关闭钉图", role: .destructive, action: commands.close)
        }
    }
}
