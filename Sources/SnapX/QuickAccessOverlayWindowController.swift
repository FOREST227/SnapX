import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

/// Bottom-right non-activating Optical Liquid Glass card shown after capture when Quick Access mode is active.
/// Automatically copies the screenshot on arrival, supports native file/image drag-out into WeChat/Feishu/Finder,
/// and provides <=4 focused actions with hover/focus/VoiceOver-safe auto-dismiss.
@MainActor
final class QuickAccessOverlayWindowController: NSWindowController {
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
        let state = QuickAccessOverlayState(image: image, totalDuration: effectiveDuration)
        self.state = state

        let cardSize = CGSize(width: 312, height: 224)
        let panel = QuickAccessPanel(
            contentRect: CGRect(origin: .zero, size: cardSize),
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
        if !copied { state.feedback = .failure("复制失败，请重新复制或保存"); state.isPinnedCountdown = true }

        let rootView = QuickAccessOverlayView(
            state: state,
            onDragCompleted: { [weak self] in self?.dismissAnimated() },
            onPin: { [weak self] in
                guard let self else { return }
                let img = self.state.image
                let rect = self.sourceRect
                self.dismissImmediately()
                self.onPin(img, rect)
            },
            onAnnotate: { [weak self] in
                guard let self else { return }
                let img = self.state.image
                let rect = self.sourceRect
                self.dismissImmediately()
                self.onAnnotate(img, rect)
            },
            onExtractText: { [weak self] in
                guard let self else { return }
                let img = self.state.image
                self.dismissAnimated()
                self.onExtractText(img)
            },
            onSave: { [weak self] in
                guard let self else { return }
                do {
                    let url = try self.onSave(self.state.image)
                    self.state.feedback = .success("已保存到 " + url.lastPathComponent)
                } catch {
                    self.state.isPinnedCountdown = true
                    self.state.feedback = .failure("保存失败，请重试")
                }
            },
            onClose: { [weak self] in
                self?.dismissAnimated()
            }
        )
        .preferredColorScheme(ThemeManager.shared.currentTheme.colorScheme)

        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = CGRect(origin: .zero, size: cardSize)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = .clear
        panel.contentView = AppPanelStyle.makeWindowGlassRootView(wrapping: hosting, cornerRadius: 20)
        ThemeManager.shared.applyTheme(to: panel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        guard let panel = window else { return }
        let fitSize = panel.contentView?.fittingSize ?? CGSize(width: 312, height: 224)
        let finalSize = CGSize(width: max(300, fitSize.width), height: max(196, fitSize.height))
        panel.setContentSize(finalSize)

        let anchorPoint = sourceRect.map { CGPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(anchorPoint) } ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let finalOrigin = CGPoint(
            x: visible.maxX - finalSize.width - 18,
            y: visible.minY + 18
        )

        installScopedEscapeMonitor()
        startCountdownIfNeeded()

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.setFrameOrigin(finalOrigin)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        } else {
            let startOrigin = CGPoint(x: finalOrigin.x + 16, y: finalOrigin.y)
            panel.setFrameOrigin(startOrigin)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                panel.animator().setFrameOrigin(finalOrigin)
                panel.animator().alphaValue = 1
            }
        }
    }

    /// Synchronously removes the card from screen before a new screen freeze so SnapX never captures its own UI.
    func dismissImmediately() {
        tearDownTimersAndMonitors()
        window?.orderOut(nil)
        CATransaction.flush()
        onDismissed()
    }

    func dismissAnimated() {
        tearDownTimersAndMonitors()
        guard let panel = window, panel.isVisible else {
            onDismissed()
            return
        }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            onDismissed()
            return
        }
        let exitOrigin = CGPoint(x: panel.frame.origin.x + 14, y: panel.frame.origin.y)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrameOrigin(exitOrigin)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                self?.window?.orderOut(nil)
                self?.onDismissed()
            }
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
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self, !Task.isCancelled else { return }
                let isFocused = self.window?.isKeyWindow == true
                if self.state.isHovered || self.state.isDragging || isFocused || self.state.isPinnedCountdown {
                    continue
                }
                self.state.remainingSeconds = max(0, self.state.remainingSeconds - 0.1)
                if self.state.remainingSeconds <= 0.01 {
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

@MainActor
final class QuickAccessOverlayState: ObservableObject {
    let image: NSImage
    let totalDuration: Double
    @Published var remainingSeconds: Double
    @Published var isHovered = false
    @Published var isDragging = false
    @Published var isPinnedCountdown = false
    @Published var feedback: OpticalFeedback = .success("已复制到剪贴板")

    init(image: NSImage, totalDuration: Double) {
        self.image = image
        self.totalDuration = totalDuration
        self.remainingSeconds = totalDuration
        self.isPinnedCountdown = (totalDuration <= 0)
    }

    var dimensionText: String {
        if let cg = image.cgImageRepresentation {
            return "\(cg.width) × \(cg.height)"
        }
        return "\(Int(image.size.width)) × \(Int(image.size.height))"
    }
}

private struct QuickAccessOverlayView: View {
    @ObservedObject var state: QuickAccessOverlayState
    let onDragCompleted: () -> Void
    let onPin: () -> Void
    let onAnnotate: () -> Void
    let onExtractText: () -> Void
    let onSave: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header: Clipboard confirmation + hover-pausing countdown + close
            HStack(spacing: 6) {
                Image(systemName: state.feedback.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(state.feedback.tint)
                    .accessibilityHidden(true)
                Text(state.feedback.message)
                    .help(state.feedback.message)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    state.isPinnedCountdown.toggle()
                } label: {
                    Text(timerLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(state.isHovered || state.isPinnedCountdown ? AppPanelStyle.accent : AppPanelStyle.descriptionText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("点击切换常驻或倒计时自动收起")
                .accessibilityLabel("自动收起计时：\(timerLabel)")

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("收起快捷卡片")
                .accessibilityLabel("关闭快捷卡片")
            }

            // Unoccluded Draggable Thumbnail (NSDraggingSource + NSFilePromiseProvider)
            QuickAccessDraggablePreview(
                image: state.image,
                onDragStateChanged: { state.isDragging = $0 },
                onDragCompleted: onDragCompleted
            )
            .frame(maxWidth: .infinity)
            .frame(height: 112)
            .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AppPanelStyle.controlBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            )

            HStack(spacing: 4) {
                Image(systemName: "hand.draw")
                    .font(.system(size: 10))
                    .accessibilityHidden(true)
                Text("按住缩略图直接拖入微信 / 飞书 / 文档 · \(state.dimensionText)")
                    .font(.system(size: 10.5))
                    .lineLimit(1)
            }
            .foregroundStyle(AppPanelStyle.descriptionText)

            // Cowan <= 4 Actions: Native macOS 26 .glassProminent + .glass buttons
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    Button(action: onPin) {
                        Label("钉在桌面", systemImage: "pin.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.regular)

                    QuickSecondaryActionButton(title: "标注", icon: "square.and.pencil", action: onAnnotate)
                    QuickSecondaryActionButton(title: "提字", icon: "text.viewfinder", action: onExtractText)

                    Button(action: onSave) {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.glass)
                    .controlSize(.regular)
                    .help("保存到下载文件夹")
                    .accessibilityLabel("保存截图")
                }
            }
        }
        .padding(14)
        .frame(width: 320)
        .onHover { state.isHovered = $0 }
    }

    private var timerLabel: String {
        if state.isPinnedCountdown || state.totalDuration <= 0 {
            return "常驻"
        }
        if state.isHovered || state.isDragging {
            return String(format: "已暂停 %.1fs", state.remainingSeconds)
        }
        return String(format: "%.1fs", state.remainingSeconds)
    }
}

private struct QuickSecondaryActionButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .medium))
                Text(title).font(.system(size: 11.5, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.regular)
    }
}

/// AppKit NSView supporting multi-representation drag-and-drop (async PNG file promise + NSImage)
/// so WeChat, Feishu, browsers, and Finder all accept drops without blocking the main thread.
private struct QuickAccessDraggablePreview: NSViewRepresentable {
    let image: NSImage
    let onDragStateChanged: (Bool) -> Void
    let onDragCompleted: () -> Void

    func makeNSView(context: Context) -> DraggableScreenshotThumbnailView {
        let view = DraggableScreenshotThumbnailView()
        view.image = image
        view.onDragStateChanged = onDragStateChanged
        view.onDragCompleted = onDragCompleted
        return view
    }

    func updateNSView(_ nsView: DraggableScreenshotThumbnailView, context: Context) {
        nsView.image = image
        nsView.onDragStateChanged = onDragStateChanged
        nsView.onDragCompleted = onDragCompleted
    }
}

private final class DraggableScreenshotThumbnailView: NSView, NSDraggingSource, NSFilePromiseProviderDelegate {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }
    var onDragStateChanged: ((Bool) -> Void)?
    var onDragCompleted: (() -> Void)?

    private var mouseDownPoint: CGPoint?
    private var didStartDrag = false
    private let filePromiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        let insetBounds = bounds.insetBy(dx: 8, dy: 8)
        let scale = min(insetBounds.width / image.size.width, insetBounds.height / image.size.height)
        let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let drawRect = CGRect(
            x: insetBounds.midX - drawSize.width / 2,
            y: insetBounds.midY - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownPoint, let image else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 4 else { return }
        didStartDrag = true
        onDragStateChanged?(true)

        let promiseProvider = NSFilePromiseProvider(fileType: UTType.png.identifier, delegate: self)
        if let cgImage = image.cgImageRepresentation {
            promiseProvider.userInfo = DragImageBox(cgImage)
        }

        let dragItem = NSDraggingItem(pasteboardWriter: promiseProvider)
        let thumbSize = CGSize(width: min(160, bounds.width * 0.8), height: min(100, bounds.height * 0.8))
        dragItem.setDraggingFrame(CGRect(origin: CGPoint(x: current.x - thumbSize.width / 2, y: current.y - thumbSize.height / 2), size: thumbSize), contents: image)

        // Also place direct PNG image data onto the dragging pasteboard for chat apps that prefer raw image pasteboard types
        let session = beginDraggingSession(with: [dragItem], event: event, source: self)
        if let cgImage = image.cgImageRepresentation, let pngData = cgImage.pngData() {
            session.draggingPasteboard.setData(pngData, forType: .png)
        }
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        didStartDrag = false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        Task { @MainActor [weak self] in
            self?.onDragStateChanged?(false)
            if operation != [] {
                self?.onDragCompleted?()
            }
        }
    }

    nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "SnapX-\(formatter.string(from: Date())).png"
    }

    nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        filePromiseQueue
    }

    nonisolated func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let box = filePromiseProvider.userInfo as? DragImageBox,
              let data = box.cgImage.pngData() else {
            completionHandler(NSError(domain: "SnapXDragError", code: 1))
            return
        }
        do {
            try data.write(to: url, options: .atomic)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

private final class DragImageBox: NSObject, Sendable {
    let cgImage: CGImage
    init(_ cgImage: CGImage) { self.cgImage = cgImage }
}
