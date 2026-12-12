import AppKit
import SwiftUI

@MainActor
final class PinnedScreenshotWindowController: NSWindowController, NSWindowDelegate {
    private let image: NSImage
    private let imageID = UUID()
    private let onExtractText: ((NSImage) -> Void)?
    private let onReannotate: ((PinnedScreenshotWindowController, NSImage, CGRect?) -> Void)?
    private let onClose: (PinnedScreenshotWindowController) -> Void
    private let zoom = ImageZoomState()
    private let interaction: PinnedInteractionState
    private var passthroughHandleWindow: NSPanel?
    private var targetAlphaValue: CGFloat = 1
    private var didPlayEntranceFade = false
    private var isEntranceFading = false
    private var isOptionWakeActive = false
    private var isHiddenFromDesktop = false

    init(
        image: NSImage,
        sourceRect: CGRect? = nil,
        rimStyle: PinnedStickerRimStyle = .frameless,
        initialOpacity: Double = 1.0,
        onExtractText: ((NSImage) -> Void)? = nil,
        onReannotate: ((PinnedScreenshotWindowController, NSImage, CGRect?) -> Void)? = nil,
        onClose: @escaping (PinnedScreenshotWindowController) -> Void
    ) {
        self.image = image
        self.onExtractText = onExtractText
        self.onReannotate = onReannotate
        self.onClose = onClose
        self.targetAlphaValue = CGFloat(min(max(initialOpacity, 0.25), 1))
        let interaction = PinnedInteractionState(rimStyle: rimStyle)
        self.interaction = interaction

        let rim = rimStyle.rimWidth
        let initialFrame: CGRect
        let isInPlaceMorph = (sourceRect != nil)

        if let sourceRect {
            // Outward -rimWidth expansion keeps the screenshot bitmap at exact 1:1 (0pt X/Y pixel delta)!
            initialFrame = sourceRect.insetBy(dx: -rim, dy: -rim)
            self.didPlayEntranceFade = true
        } else {
            let size = Self.initialWindowSize(for: image.size, rimWidth: rim)
            initialFrame = CGRect(origin: .zero, size: size)
        }

        let window = PinnedScreenshotWindow(
            contentRect: initialFrame,
            styleMask: [.borderless, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.isMovableByWindowBackground = false
        window.alphaValue = targetAlphaValue

        let root = PinnedScreenshotView(
            image: image,
            imageID: imageID,
            zoom: zoom,
            interaction: interaction,
            animateRimEntrance: isInPlaceMorph,
            onTogglePassthrough: { [weak self] in self?.toggleMousePassthrough() },
            onSelectRimStyle: { [weak self] newStyle in self?.setRimStyle(newStyle) },
            onAdjustOpacityDelta: { [weak self] delta in self?.adjustIndividualOpacity(by: delta) },
            onCopy: { [weak self] in self?.copyImage() },
            onExtractText: onExtractText != nil ? { [weak self] in
                guard let self else { return }
                self.onExtractText?(self.image)
            } : nil,
            onReannotate: onReannotate != nil ? { [weak self] in
                self?.reannotateInEditor()
            } : nil,
            onClose: { [weak self] in self?.closeWithFade() }
        )
        .frame(minWidth: 80, minHeight: 60)

        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.minSize]
        window.contentView = host
        ThemeManager.shared.applyTheme(to: window)

        if isInPlaceMorph {
            window.setFrame(initialFrame, display: true)
        } else {
            window.setContentSize(initialFrame.size)
            positionWindow(window, size: initialFrame.size)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func windowWillClose(_ notification: Notification) {
        if let handle = passthroughHandleWindow {
            window?.removeChildWindow(handle)
            handle.close()
            passthroughHandleWindow = nil
        }
        onClose(self)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        updatePassthroughHandle()
        playEntranceFadeIfNeeded()
    }

    private func playEntranceFadeIfNeeded() {
        guard !didPlayEntranceFade, let window else { return }
        didPlayEntranceFade = true
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.alphaValue = targetAlphaValue
            return
        }
        isEntranceFading = true
        window.alphaValue = 0
        let targetAlpha = targetAlphaValue
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            window.animator().alphaValue = targetAlpha
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isEntranceFading = false
                self.window?.alphaValue = self.targetAlphaValue
            }
        })
    }

    func windowDidMove(_ notification: Notification) { positionPassthroughHandle() }
    func windowDidResize(_ notification: Notification) { positionPassthroughHandle() }

    func setWindowOpacity(_ opacity: Double) {
        targetAlphaValue = CGFloat(min(max(opacity, 0.25), 1))
        if isEntranceFading {
            window?.animator().alphaValue = targetAlphaValue
        } else {
            window?.alphaValue = targetAlphaValue
        }
    }

    private func adjustIndividualOpacity(by delta: CGFloat) {
        let next = Double(min(max(targetAlphaValue + delta, 0.25), 1.0))
        isEntranceFading = false
        setWindowOpacity(next)
        interaction.presentTransientHUD(
            icon: "circle.lefthalf.filled",
            text: "\(Int((next * 100).rounded()))%"
        )
    }

    func setRimStyle(_ newStyle: PinnedStickerRimStyle) {
        let oldRim = interaction.rimStyle.rimWidth
        let newRim = newStyle.rimWidth
        guard interaction.rimStyle != newStyle else { return }
        interaction.rimStyle = newStyle
        // Expand or contract window frame around the exact center/bitmap so image pixels stay stationary!
        if let window, oldRim != newRim {
            let diff = newRim - oldRim
            let updatedFrame = window.frame.insetBy(dx: -diff, dy: -diff)
            window.setFrame(updatedFrame, display: true)
            positionPassthroughHandle()
        }
    }

    func setHiddenFromDesktop(_ hidden: Bool) {
        isHiddenFromDesktop = hidden
        if hidden {
            passthroughHandleWindow?.orderOut(nil)
            window?.orderOut(nil)
        } else {
            window?.orderFrontRegardless()
            updatePassthroughHandle()
        }
    }

    func closeWithFade() {
        guard let window,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window?.close()
            return
        }
        isEntranceFading = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                self?.window?.close()
            }
        })
    }

    var isMousePassthroughEnabled: Bool { interaction.isPassthrough }

    func setMousePassthrough(_ enabled: Bool) {
        interaction.isPassthrough = enabled
        applyEffectiveMousePassthrough()
        updatePassthroughHandle()
    }

    func setOptionTemporaryWake(_ optionHeld: Bool) {
        guard isOptionWakeActive != optionHeld else { return }
        isOptionWakeActive = optionHeld
        interaction.isOptionWakeActive = optionHeld
        applyEffectiveMousePassthrough()
    }

    private func applyEffectiveMousePassthrough() {
        // Holding Option (⌥) temporarily wakes passthrough pins so they can never deadlock on desktop!
        window?.ignoresMouseEvents = interaction.isPassthrough && !isOptionWakeActive
    }

    func toggleMousePassthrough() { setMousePassthrough(!interaction.isPassthrough) }

    private func reannotateInEditor() {
        guard let window else { return }
        let rim = interaction.rimStyle.rimWidth
        let imageGlobalRect = window.frame.insetBy(dx: rim, dy: rim)
        let img = image
        guard let onReannotate else { return }
        onReannotate(self, img, imageGlobalRect)
    }

    private func updatePassthroughHandle() {
        guard let window, !isHiddenFromDesktop else { return }
        guard interaction.isPassthrough else {
            if let handle = passthroughHandleWindow {
                window.removeChildWindow(handle)
                handle.orderOut(nil)
            }
            return
        }
        if passthroughHandleWindow == nil {
            let handle = NSPanel(
                contentRect: CGRect(x: 0, y: 0, width: 30, height: 30),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            handle.isReleasedWhenClosed = false
            handle.isOpaque = false
            handle.backgroundColor = .clear
            handle.hasShadow = false
            handle.level = .floating
            handle.hidesOnDeactivate = false
            handle.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let material = NSVisualEffectView(frame: CGRect(x: 0, y: 0, width: 30, height: 30))
            material.material = .popover
            material.blendingMode = .withinWindow
            material.state = .active
            material.wantsLayer = true
            material.layer?.cornerRadius = 7
            material.layer?.masksToBounds = true
            let button = PinnedDragHandleView(frame: material.bounds)
            button.autoresizingMask = [.width, .height]
            button.passthroughActive = true
            button.setAccessibilityLabel("鼠标穿透已开启；双击关闭，拖动移动钉图，或按住 Option 临时操作")
            button.movementWindow = window
            button.onTogglePassthrough = { [weak self] in self?.toggleMousePassthrough() }
            material.addSubview(button)
            handle.contentView = material
            passthroughHandleWindow = handle
        }
        guard let handle = passthroughHandleWindow else { return }
        if handle.parent !== window { window.addChildWindow(handle, ordered: .above) }
        handle.ignoresMouseEvents = false
        ThemeManager.shared.applyTheme(to: handle)
        positionPassthroughHandle()
        if window.isVisible { handle.orderFrontRegardless() } else { handle.orderOut(nil) }
    }

    private func positionPassthroughHandle() {
        guard interaction.isPassthrough, let window, let handle = passthroughHandleWindow else { return }
        let inset = max(6, interaction.rimStyle.rimWidth + 2)
        let origin = CGPoint(x: window.frame.minX + inset, y: window.frame.maxY - 30 - inset)
        if handle.frame.origin != origin { handle.setFrameOrigin(origin) }
    }

    func zoomIn() { zoom.zoom(1.2) }
    func zoomOut() { zoom.zoom(1 / 1.2) }
    func resetZoom() { zoom.fit() }

    private func positionWindow(_ window: NSWindow, size: CGSize) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else {
            window.center()
            return
        }
        let visible = screen.visibleFrame
        window.setFrameOrigin(CGPoint(
            x: min(max(mouse.x + 24, visible.minX), visible.maxX - size.width),
            y: min(max(mouse.y - size.height - 24, visible.minY), visible.maxY - size.height)
        ))
    }

    private func copyImage() {
        guard PasteboardHelper.copyImage(image) else { interaction.presentTransientHUD(icon: "exclamationmark.triangle", text: "复制失败"); return }
        interaction.presentTransientHUD(icon: "checkmark.circle.fill", text: "已复制")
    }

    private static func initialWindowSize(for imageSize: CGSize, rimWidth: CGFloat) -> CGSize {
        let scale = min(1, 520 / max(imageSize.width, 1), 360 / max(imageSize.height, 1))
        return CGSize(
            width: max(80, imageSize.width * scale + rimWidth * 2),
            height: max(60, imageSize.height * scale + rimWidth * 2)
        )
    }
}

private final class PinnedScreenshotWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class PinnedInteractionState: ObservableObject {
    @Published var isPassthrough = false
    @Published var isOptionWakeActive = false
    @Published var rimStyle: PinnedStickerRimStyle
    @Published var transientHUD: (icon: String, text: String)?

    private var hudDismissTask: Task<Void, Never>?

    init(rimStyle: PinnedStickerRimStyle) {
        self.rimStyle = rimStyle
    }

    func presentTransientHUD(icon: String, text: String) {
        hudDismissTask?.cancel()
        transientHUD = (icon: icon, text: text)
        hudDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 750_000_000)
            guard !Task.isCancelled else { return }
            self?.transientHUD = nil
        }
    }
}

enum PinControlLayout: Equatable {
    case minimal, compact, regular

    static func resolve(_ size: CGSize) -> Self {
        guard size.width >= 120, size.height >= 100 else { return .minimal }
        return size.width >= 240 ? .regular : .compact
    }
}

private struct PinnedScreenshotView: View {
    let image: NSImage
    let imageID: UUID
    @ObservedObject var zoom: ImageZoomState
    @ObservedObject var interaction: PinnedInteractionState
    let animateRimEntrance: Bool
    let onTogglePassthrough: () -> Void
    let onSelectRimStyle: (PinnedStickerRimStyle) -> Void
    let onAdjustOpacityDelta: (CGFloat) -> Void
    let onCopy: () -> Void
    let onExtractText: (() -> Void)?
    let onReannotate: (() -> Void)?
    let onClose: () -> Void

    @State private var isHovering = false
    @State private var rimRevealed = false
    @State private var didMountZoomObserver = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var usesLightPorcelainMat: Bool {
        interaction.rimStyle == .porcelainLight
    }

    private var usesRefractiveLiquidGlassRim: Bool {
        !reduceTransparency && (interaction.rimStyle == .adaptive || interaction.rimStyle == .obsidianDark)
    }

    private var rimFillColor: Color {
        if reduceTransparency && interaction.rimStyle != .frameless {
            return interaction.rimStyle == .obsidianDark ? Color(white: 0.12) : Color(nsColor: .windowBackgroundColor)
        }
        switch interaction.rimStyle {
        case .frameless:
            return Color.clear
        case .porcelainLight:
            return Color(red: 0.985, green: 0.990, blue: 0.996) // Crisp Warm-White Porcelain
        case .obsidianDark:
            return Color(red: 0.06, green: 0.11, blue: 0.19).opacity(0.32)
        case .adaptive:
            return colorScheme == .dark
                ? Color(red: 0.08, green: 0.15, blue: 0.24).opacity(0.18)
                : Color.white.opacity(0.24)
        }
    }

    private var controlsVisible: Bool {
        (isHovering || interaction.isOptionWakeActive || NSWorkspace.shared.isVoiceOverEnabled) && (!interaction.isPassthrough || interaction.isOptionWakeActive)
    }

    var body: some View {
        let rimWidth = interaction.rimStyle.rimWidth
        let outerRadius = interaction.rimStyle.outerCornerRadius
        let innerRadius = interaction.rimStyle.innerCornerRadius
        let outerShape = RoundedRectangle(cornerRadius: outerRadius, style: .continuous)

        ZStack {
            // Outward Sticker Mat Background (Real Hardware NSGlassEffectView Liquid Glass Rim!)
            ZStack {
                if usesRefractiveLiquidGlassRim {
                    NativeLiquidGlassBackdropView(
                        cornerRadius: outerRadius,
                        clearStyle: false,
                        tintColor: interaction.rimStyle == .obsidianDark
                            ? NSColor.black.withAlphaComponent(0.28)
                            : nil
                    )
                    .clipShape(outerShape)
                } else {
                    outerShape.fill(rimFillColor)
                }
            }
            .overlay {
                if !usesRefractiveLiquidGlassRim {
                    outerShape.strokeBorder(
                        usesLightPorcelainMat
                            ? Color(red: 0.06, green: 0.09, blue: 0.16).opacity(0.18)
                            : Color.primary.opacity(0.24),
                        lineWidth: 1.1
                    )
                }
            }
            .opacity(!animateRimEntrance || rimRevealed ? 1 : 0)
            .scaleEffect(!animateRimEntrance || rimRevealed || reduceMotion ? 1 : 0.985)
            .background(StickerRimWindowDragView())

            // Crisp Screenshot Viewport Locked at Center (Exact 0pt offset during In-Place Morph!)
            ZoomableImageViewer(
                image: image,
                imageID: imageID,
                zoom: zoom,
                pinnedMode: true,
                cornerRadius: innerRadius,
                onCommandScrollOpacityDelta: onAdjustOpacityDelta
            )
            .clipShape(RoundedRectangle(cornerRadius: innerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
                    .strokeBorder(
                        usesLightPorcelainMat ? Color.black.opacity(0.10) : Color.white.opacity(0.28),
                        lineWidth: 0.9
                    )
                    .allowsHitTesting(false)
            )
            .padding(rimWidth)
        }
        .overlay(PinnedResizeBorder())
        .overlay {
            GeometryReader { geometry in
                let layout = PinControlLayout.resolve(geometry.size)
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        PinnedDragHandle(onTogglePassthrough: onTogglePassthrough)
                            .frame(width: 26, height: 26)
                            .opticalGlassSurface(cornerRadius: 999, interactive: true)
                            .help("拖动钉图，双击切换鼠标穿透")
                        if interaction.isOptionWakeActive && interaction.isPassthrough && layout == .regular {
                            Text("⌥ 临时操作")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9).frame(height: 24)
                                .background(AppPanelStyle.opticalPrimarySolid, in: Capsule())
                        }
                        Spacer(minLength: 0)
                        if layout != .minimal {
                            control("arrow.counterclockwise", "适合窗口", action: zoom.fit)
                                .opticalGlassSurface(cornerRadius: 999, interactive: true)
                        } else if geometry.size.width >= 106 {
                            Menu {
                                Button("复制", action: onCopy)
                                if let onExtractText { Button("提字", action: onExtractText) }
                                if let onReannotate { Button("再标注", action: onReannotate) }
                                Button("适合窗口", action: zoom.fit)
                            } label: {
                                Image(systemName: "ellipsis").frame(width: 24, height: 24)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .frame(width: 26)
                            .accessibilityLabel("更多钉图操作")
                            .opticalGlassSurface(cornerRadius: 999)
                        }
                        control("xmark", "关闭钉图", action: onClose)
                            .opticalGlassSurface(cornerRadius: 999, interactive: true)
                    }
                    Spacer(minLength: 0)
                    // Bottom Hover Quick-Action Liquid Glass Capsule (复制 / 提字 / 再标注)
                    if layout != .minimal {
                        HStack(spacing: 4) {
                            if layout == .regular {
                                bottomCapsuleButton(symbol: "doc.on.doc", title: "复制", action: onCopy)
                                if let onExtractText { bottomCapsuleButton(symbol: "text.viewfinder", title: "提字", action: onExtractText) }
                                if let onReannotate { bottomCapsuleButton(symbol: "square.and.pencil", title: "再标注", action: onReannotate) }
                            } else {
                                control("doc.on.doc", "复制原图", action: onCopy)
                                if let onExtractText { control("text.viewfinder", "提取文字", action: onExtractText) }
                                if let onReannotate { control("square.and.pencil", "再标注", action: onReannotate) }
                            }
                        }
                        .padding(4)
                        .opticalGlassSurface(cornerRadius: 999)
                    }
                }
                .padding(layout == .minimal ? 6 : max(8, rimWidth + 2))
                .opacity(controlsVisible ? 1 : 0)
                .allowsHitTesting(controlsVisible)
                .accessibilityHidden(!controlsVisible)
                .animation(AppMotion.quick(reduceMotion), value: controlsVisible)
            }
        }
        // Centered Transient Zoom / Opacity Liquid Glass HUD Pill
        .overlay {
            if let hud = interaction.transientHUD {
                HStack(spacing: 5) {
                    Image(systemName: hud.icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(AppPanelStyle.opticalHighlightText)
                    Text(hud.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6.5)
                .opticalGlassSurface(cornerRadius: 999, interactive: false)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: interaction.transientHUD != nil)
        .onAppear {
            if animateRimEntrance {
                withAnimation(AppMotion.enter(reduceMotion)) {
                    rimRevealed = true
                }
            } else {
                rimRevealed = true
            }
            DispatchQueue.main.async {
                didMountZoomObserver = true
            }
        }
        .onChange(of: zoom.percent) { _, newPercent in
            guard didMountZoomObserver else { return }
            interaction.presentTransientHUD(icon: "magnifyingglass", text: "\(newPercent)%")
        }
        .onHover { isHovering = $0 }
        .onChange(of: interaction.isPassthrough) {
            if !interaction.isOptionWakeActive { isHovering = false }
        }
        .help("滚轮缩放 · ⌘+滚轮调节单张不透明度 · 按住衬边或 ⌥ 拖动窗口 · 双击图钉切换穿透（穿透态按住 ⌥ 可临时唤醒）")
        .contextMenu {
            Button("适合窗口", action: zoom.fit)
            Button("100% 原始像素", action: zoom.actualSize)
            Divider()
            Button("复制图片", action: onCopy)
            if let onExtractText {
                Button("提取文字 / 扫码", action: onExtractText)
            }
            if let onReannotate {
                Button("重新标注", action: onReannotate)
            }
            Divider()
            Menu("钉图边框") {
                ForEach(PinnedStickerRimStyle.allCases) { style in
                    Button {
                        onSelectRimStyle(style)
                    } label: {
                        if interaction.rimStyle == style {
                            Label(style.title, systemImage: "checkmark")
                        } else {
                            Text(style.title)
                        }
                    }
                }
            }
            Button(interaction.isPassthrough ? "关闭鼠标穿透" : "开启鼠标穿透", action: onTogglePassthrough)
            Divider()
            Button("关闭钉图", role: .destructive, action: onClose)
        }
    }

    private func control(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 26)
                .foregroundStyle(Color.primary)
                .contentShape(Rectangle())
                .modifier(MenuHoverHighlight(color: Color.primary.opacity(0.12), radius: 13))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func bottomCapsuleButton(symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3.5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Capsule())
            .modifier(MenuHoverHighlight(color: Color.primary.opacity(0.12), radius: 13))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Allows dragging the pinned window directly by grabbing its 8pt porcelain/obsidian sticker rim.
private struct StickerRimWindowDragView: NSViewRepresentable {
    func makeNSView(context: Context) -> StickerRimDragNSView { StickerRimDragNSView() }
    func updateNSView(_ nsView: StickerRimDragNSView, context: Context) {}
}

private final class StickerRimDragNSView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}
