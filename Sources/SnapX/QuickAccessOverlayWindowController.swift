import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Bottom-right non-activating Optical Liquid Glass card shown after capture when Quick Access mode is active.
/// Automatically copies the screenshot on arrival, supports native file/image drag-out into WeChat/Feishu/Finder,
/// and provides <=4 focused actions with hover/focus/VoiceOver-safe auto-dismiss.
@MainActor
final class QuickAccessOverlayWindowController: NSWindowController, NSWindowDelegate {
    private enum Phase { case ready, visible, dismissing, dismissed }
    private var phase = Phase.ready
    private let state: QuickAccessOverlayState
    private let onPin: (NSImage, CGRect?) -> Void
    private let onAnnotate: (NSImage, CGRect?) -> Void
    private let onExtractText: (NSImage) -> Void
    private let onSave: (NSImage) throws -> URL
    private let onDismissed: () -> Void
    private let sourceRect: CGRect?
    private var countdownTask: Task<Void, Never>?
    private var localKeyMonitor: Any?

    init(
        image: NSImage,
        sourceRect: CGRect?,
        dismissDuration: QuickAccessDismissDuration,
        onPin: @escaping (NSImage, CGRect?) -> Void,
        onAnnotate: @escaping (NSImage, CGRect?) -> Void,
        onExtractText: @escaping (NSImage) -> Void,
        onSave: @escaping (NSImage) throws -> URL,
        copied: Bool,
        onRetryCopy: ((NSImage) -> Bool)? = nil,
        onDismissed: @escaping () -> Void
    ) {
        self.sourceRect = sourceRect
        self.onPin = onPin
        self.onAnnotate = onAnnotate
        self.onExtractText = onExtractText
        self.onSave = onSave
        self.onDismissed = onDismissed

        let effectiveDuration: Double = NSWorkspace.shared.isVoiceOverEnabled
            ? 0
            : dismissDuration.rawValue
        let state = QuickAccessOverlayState(image: image, totalDuration: effectiveDuration, copied: copied)
        self.state = state

        let anchorPoint = sourceRect.map { CGPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(anchorPoint) } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = QuickAccessCardLayout.frame(in: visible)
        let panel = QuickAccessPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        super.init(window: panel)
        panel.delegate = self
        panel.identifier = NSUserInterfaceItemIdentifier("SnapX.quick.card")

        let rootView = QuickAccessOverlayView(
            state: state,
            width: frame.width,
            onRetryCopy: onRetryCopy,
            onDragCompleted: { [weak self] in self?.dismissAnimated() },
            onPin: { [weak self] in
                guard let self, self.phase == .visible else { return }
                let img = self.state.image
                let rect = self.sourceRect
                self.dismissImmediately()
                self.onPin(img, rect)
            },
            onAnnotate: { [weak self] in
                guard let self, self.phase == .visible else { return }
                let img = self.state.image
                let rect = self.sourceRect
                self.dismissImmediately()
                self.onAnnotate(img, rect)
            },
            onExtractText: { [weak self] in
                guard let self, self.phase == .visible else { return }
                let img = self.state.image
                self.dismissAnimated()
                self.onExtractText(img)
            },
            onSave: { [weak self] in
                guard let self, self.phase == .visible else { return }
                self.state.save(using: self.onSave)
            },
            onClose: { [weak self] in
                self?.dismissAnimated()
            }
        )
        .preferredColorScheme(ThemeManager.shared.currentTheme.colorScheme)

        let hosting = CaptureActionHostingView(rootView: rootView)
        hosting.frame = CGRect(origin: .zero, size: frame.size)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear
        panel.contentView = AppPanelStyle.makeWindowGlassRootView(wrapping: hosting, cornerRadius: QuickAccessCardLayout.radius)
        ThemeManager.shared.applyTheme(to: panel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func windowDidBecomeKey(_ notification: Notification) { state.isFocused = true }
    func windowDidResignKey(_ notification: Notification) { state.isFocused = false }
    func windowWillClose(_ notification: Notification) { dismissImmediately() }

    func present() {
        guard phase == .ready, let panel = window else { return }
        phase = .visible
        let finalOrigin = panel.frame.origin
        installScopedEscapeMonitor()
        startCountdownIfNeeded()

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrameOrigin(finalOrigin)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        } else {
            let startOrigin = CGPoint(x: finalOrigin.x + 5, y: finalOrigin.y)
            panel.setFrameOrigin(startOrigin)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                AppMotion.Phase.enter.apply(to: ctx)
                panel.animator().setFrameOrigin(finalOrigin)
                panel.animator().alphaValue = 1
            }
        }
    }

    /// Synchronously removes the card from screen before a new screen freeze so SnapX never captures its own UI.
    func dismissImmediately() {
        guard phase != .dismissed else { return }
        phase = .dismissed
        tearDownTimersAndMonitors()
        window?.delegate = nil
        window?.orderOut(nil)
        CATransaction.flush()
        onDismissed()
    }

    func dismissAnimated() {
        guard phase == .visible else { return }
        guard let panel = window, panel.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            dismissImmediately()
            return
        }
        phase = .dismissing
        panel.ignoresMouseEvents = true
        tearDownTimersAndMonitors()
        NSAnimationContext.runAnimationGroup({ ctx in
            AppMotion.Phase.exit.apply(to: ctx)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // The next capture may already have synchronously dismissed this card.
            Task { @MainActor [weak self] in self?.dismissImmediately() }
        })
    }

    private func installScopedEscapeMonitor() {
        guard localKeyMonitor == nil else { return }
        // Only handle Escape when the pointer is hovering over the card or the card is explicitly focused.
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  event.keyCode == UInt16(kVK_Escape),
                  (self.state.isHovered || self.window?.isKeyWindow == true) else {
                return event
            }
            self.dismissAnimated()
            return nil
        }
    }

    private func startCountdownIfNeeded() {
        countdownTask?.cancel()
        guard state.totalDuration > 0 else { return }
        countdownTask = Task { @MainActor [weak self] in
            var previous = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, !Task.isCancelled else { return }
                let now = ProcessInfo.processInfo.systemUptime
                defer { previous = now }
                if NSWorkspace.shared.isVoiceOverEnabled { continue }
                if self.state.advance(by: now - previous) {
                    self.dismissAnimated()
                    return
                }
            }
        }
    }

    private func tearDownTimersAndMonitors() {
        countdownTask?.cancel()
        countdownTask = nil
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }
}

private final class QuickAccessPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct QuickAccessOverlayView: View {
    @ObservedObject var state: QuickAccessOverlayState
    var width = QuickAccessCardLayout.idealSize.width
    var onRetryCopy: ((NSImage) -> Bool)? = nil
    let onDragCompleted: () -> Void
    let onPin: () -> Void
    let onAnnotate: () -> Void
    let onExtractText: () -> Void
    let onSave: () -> Void
    let onClose: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 12) {
            // Header: Clipboard confirmation + hover-pausing countdown + close
            HStack(spacing: width < 300 ? 8 : 14) {
                // Unoccluded Draggable Thumbnail (NSDraggingSource + NSFilePromiseProvider)
                QuickAccessDraggablePreview(
                    image: state.image,
                    onDragStateChanged: { state.isDragging = $0 },
                    onDragCompleted: onDragCompleted
                )
                .frame(width: min(98, max(42, width - 234)), height: 68)
                .background(AppPanelStyle.canvas)
                .clipShape(.rect(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(AppPanelStyle.controlBorder).allowsHitTesting(false))
                .help("拖动原图到聊天、文档或文件夹")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("原图缩略图，可拖出")
                .accessibilityValue(state.dimensionText)

                VStack(alignment: .leading, spacing: 4) {
                    Label(state.feedback.message, systemImage: state.feedback.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .accessibilityIdentifier("SnapX.quick.copyStatus")
                    Text(detail)
                        .font(.system(size: 12)).monospacedDigit()
                        .foregroundStyle(AppPanelStyle.secondaryText)
                        .help(state.saveFeedback?.message ?? state.dimensionText)
                        .accessibilityLabel(state.saveFeedback?.message ?? state.dimensionText)
                    if state.copyResult == .failed, let onRetryCopy {
                        Button("重试复制原图") { state.retryCopy(using: onRetryCopy) }
                            .font(.system(size: 12, weight: .medium))
                            .buttonStyle(.link)
                    } else if state.totalDuration > 0 {
                        countdown
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .frame(maxWidth: .infinity, alignment: .leading)
                iconButton("xmark", title: "关闭快捷卡片", action: onClose)
            }
            .frame(height: 68)

            // Four actions in a single surface, with editing as the only primary action.
            HStack(spacing: 8) {
                Button(action: onAnnotate) {
                    Label("标注", systemImage: "pencil.tip").font(.system(size: 14, weight: .semibold))
                }
                .buttonStyle(OpticalActionStyle(.primary, height: 35, inset: 13, radius: 18))
                .help("标注原图")
                .accessibilityIdentifier("SnapX.quick.annotate")
                Spacer(minLength: 0)
                iconButton("pin", title: "钉在桌面", action: onPin)
                iconButton("text.viewfinder", title: "提字与扫码", action: onExtractText)
                iconButton("square.and.arrow.down", title: "保存到下载文件夹", action: onSave)
            }
        }
        .padding(17)
        .frame(width: width, height: QuickAccessCardLayout.idealSize.height)
        .overlay {
            RoundedRectangle(cornerRadius: QuickAccessCardLayout.radius, style: .continuous)
                .strokeBorder(Color.primary.opacity(contrast == .increased ? 0.55 : 0.12))
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onHover { state.isHovered = $0 }
    }

    private var detail: String {
        switch state.saveFeedback {
        case .success: "已保存到下载文件夹"
        case .failure(let message), .warning(let message): message
        case nil: state.dimensionText
        }
    }

    private var countdown: some View {
        let text = state.isPinnedCountdown ? "保持显示" : "\(state.paused ? "已暂停" : "自动收起") \(state.secondsLeft) 秒"
        return Button { state.isPinnedCountdown.toggle() } label: {
            Label(text, systemImage: state.isPinnedCountdown ? "infinity" : state.paused ? "pause" : "timer")
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(AppPanelStyle.secondaryText)
                .frame(height: 19)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("切换保持显示或倒计时收起。悬停、拖动和聚焦时暂停。")
        .accessibilityLabel("自动收起计时")
        .accessibilityValue(text)
        .accessibilityHint(state.isPinnedCountdown ? "恢复倒计时" : "保持显示")
    }

    private func iconButton(_ icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .frame(width: 35, height: 35)
                .contentShape(Rectangle())
                .modifier(MenuHoverHighlight(color: Color.primary.opacity(0.08), radius: 18))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}
