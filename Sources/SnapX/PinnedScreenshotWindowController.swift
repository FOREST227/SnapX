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
    private lazy var accessories = PinnedAccessoryWindows(parent: window, state: interaction, commands: commands)
    private var targetAlphaValue: CGFloat { CGFloat(interaction.opacity) }
    private var didPlayEntranceFade = false
    private var isEntranceFading = false
    private var isClosing = false
    private var didClose = false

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
        let interaction = PinnedInteractionState(rimStyle: rimStyle, opacity: initialOpacity)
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

        window.onEscape = { [weak self] in self?.accessories.cancelOperation() }
        let root = PinnedScreenshotView(
            image: image,
            imageID: imageID,
            zoom: zoom,
            interaction: interaction,
            animateRimEntrance: isInPlaceMorph,
            commands: commands,
            onAdjustOpacityDelta: { [weak self] delta in self?.adjustIndividualOpacity(by: delta) },
            onZoom: { [weak self] percent in
                self?.accessories.showFeedback(symbol: "magnifyingglass", message: "\(percent)%")
            }
        )
        let host = PinnedTrackingHost(rootView: root)
        host.sizingOptions = []
        host.onHover = { [weak self] in self?.setControlsHovered($0) }
        // Tiny in-place captures must keep their original bitmap size, including after removing a rim.
        let bitmap = initialFrame.insetBy(dx: rim, dy: rim)
        window.minSize = CGSize(width: min(80, bitmap.width + 2), height: min(60, bitmap.height + 2))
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

    private var commands: PinnedCommands {
        PinnedCommands(
            copy: { [weak self] in self?.copyImage() },
            extractText: onExtractText == nil ? nil : { [weak self] in
                guard let self else { return }
                self.onExtractText?(self.image)
            },
            reannotate: onReannotate == nil ? nil : { [weak self] in self?.reannotateInEditor() },
            toggleInspector: { [weak self] in self?.toggleInspector() },
            selectRimStyle: { [weak self] in self?.setRimStyle($0) },
            setOpacity: { [weak self] in self?.setWindowOpacity($0) },
            togglePassthrough: { [weak self] in self?.toggleMousePassthrough() },
            fit: zoom.fit,
            actualSize: zoom.actualSize,
            close: { [weak self] in self?.closeWithFade() }
        )
    }

    func windowWillClose(_ notification: Notification) {
        guard !didClose else { return }
        didClose = true
        isClosing = true
        accessories.close()
        onClose(self)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        accessories.restoreOrDismiss()
        playEntranceFadeIfNeeded()
    }

    func setControlsHovered(_ inside: Bool) { accessories.setHovered(inside) }
    func toggleInspector() { accessories.toggleInspector() }
    func setCaptureActive(_ active: Bool) { accessories.setCaptureActive(active) }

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
            AppMotion.Phase.quick.apply(to: context)
            window.animator().alphaValue = targetAlpha
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isClosing else { return }
                self.isEntranceFading = false
                self.window?.alphaValue = self.targetAlphaValue
            }
        })
    }

    func windowDidMove(_ notification: Notification) { accessories.position() }
    func windowDidResize(_ notification: Notification) { accessories.position() }
    func windowDidChangeScreen(_ notification: Notification) { accessories.position() }

    func setWindowOpacity(_ opacity: Double) {
        interaction.opacity = min(max(opacity, 0.25), 1)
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
        accessories.showFeedback(
            symbol: "circle.lefthalf.filled",
            message: "\(Int((next * 100).rounded()))%"
        )
    }

    func setRimStyle(_ newStyle: PinnedStickerRimStyle) {
        let oldRim = interaction.rimStyle.rimWidth
        let newRim = newStyle.rimWidth
        guard interaction.rimStyle != newStyle else { return }
        guard let window, oldRim != newRim else {
            interaction.rimStyle = newStyle
            return
        }
        // Expand or contract window frame around the exact center/bitmap so image pixels stay stationary!
        let diff = newRim - oldRim
        let updatedFrame = window.frame.insetBy(dx: -diff, dy: -diff)
        let change = { [interaction] in
            interaction.rimStyle = newStyle
            window.setFrame(updatedFrame, display: false)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        if let canvas = zoom.canvas { canvas.withPinnedRimChange(change) }
        else { change() }
        window.displayIfNeeded()
        accessories.position()
    }

    func setHiddenFromDesktop(_ hidden: Bool) {
        if hidden {
            accessories.setHidden(true)
            window?.orderOut(nil)
        } else if !isClosing {
            window?.orderFrontRegardless()
            accessories.setHidden(false)
        }
    }

    func closeWithFade() {
        guard !isClosing else { return }
        isClosing = true
        accessories.close()
        guard let window,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window?.close()
            return
        }
        isEntranceFading = false
        NSAnimationContext.runAnimationGroup({ context in
            AppMotion.Phase.exit.apply(to: context)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.didClose else { return }
                self.window?.close()
            }
        })
    }

    var isMousePassthroughEnabled: Bool { interaction.isPassthrough }

    func setMousePassthrough(_ enabled: Bool) {
        interaction.isPassthrough = enabled
        applyEffectiveMousePassthrough()
    }

    func setOptionTemporaryWake(_ optionHeld: Bool) {
        guard interaction.isOptionWakeActive != optionHeld else { return }
        interaction.isOptionWakeActive = optionHeld
        if interaction.isPassthrough { applyEffectiveMousePassthrough() }
    }

    private func applyEffectiveMousePassthrough() {
        // Holding Option (⌥) temporarily wakes passthrough pins so they can never deadlock on desktop!
        window?.ignoresMouseEvents = interaction.isPassthrough && !interaction.isOptionWakeActive
        accessories.restoreOrDismiss()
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
        let copied = PasteboardHelper.copyImage(image)
        accessories.showFeedback(symbol: copied ? "checkmark.circle.fill" : "exclamationmark.triangle",
                                 message: copied ? "已复制" : "复制失败")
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
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}
