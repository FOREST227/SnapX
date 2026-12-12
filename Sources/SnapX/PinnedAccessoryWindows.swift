import AppKit
import SwiftUI

/// Keep pointer tracking active even while the user is comparing a pin with another app.
final class PinnedTrackingHost<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .enabledDuringMouseDrag],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if event.trackingArea === tracking { onHover?(true) }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === tracking { onHover?(false) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class PinnedAccessoryPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onResign: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }

    override func resignKey() {
        super.resignKey()
        if parent != nil { onResign?() }
    }

    private var pendingExit: UUID?

    func reveal(above owner: NSWindow, animated: Bool) {
        guard parent !== owner || !isVisible || pendingExit != nil else { return }
        let reversing = pendingExit != nil
        pendingExit = nil
        let fade = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reversing { alphaValue = fade ? 0 : 1 }
        if parent !== owner { owner.addChildWindow(self, ordered: .above) }
        orderFrontRegardless()
        contentView?.layoutSubtreeIfNeeded()
        guard fade else { alphaValue = 1; return }
        NSAnimationContext.runAnimationGroup { context in
            AppMotion.Phase.enter.apply(to: context)
            animator().alphaValue = 1
        }
    }

    func detach(animated: Bool = false) {
        guard parent != nil || isVisible else { return }
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            pendingExit = nil
            parent?.removeChildWindow(self)
            orderOut(nil)
            return
        }
        let token = UUID()
        pendingExit = token
        NSAnimationContext.runAnimationGroup({ context in
            AppMotion.Phase.exit.apply(to: context)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.pendingExit == token else { return }
                self.detach()
            }
        })
    }
}

/// Nonactivating child windows let the image and its alpha remain independent of the controls.
@MainActor
final class PinnedAccessoryWindows {
    private enum Surface: String { case toolbar, inspector, handle, feedback }
    private weak var parent: NSWindow?
    private let state: PinnedInteractionState
    private let commands: PinnedCommands
    private var panels: [Surface: PinnedAccessoryPanel] = [:]
    private var dismissTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var captureActive = false
    private var hidden = false
    private var closing = false
    private var controlsVisible = false

    init(parent: NSWindow?, state: PinnedInteractionState, commands: PinnedCommands) {
        self.parent = parent
        self.state = state
        self.commands = commands
    }

    private var canPresent: Bool { !hidden && !closing && !captureActive && parent?.isVisible == true }
    private var sleeping: Bool { state.isPassthrough && !state.isOptionWakeActive }

    private var placement: PinnedAccessoryLayout? {
        guard let parent, let screen = parent.screen ?? NSScreen.main else { return nil }
        return PinnedAccessoryLayout(pin: parent.frame, visible: screen.visibleFrame)
    }

    func setCaptureActive(_ active: Bool) {
        guard captureActive != active else { return }
        captureActive = active
        restoreOrDismiss()
    }

    func setHidden(_ isHidden: Bool) {
        hidden = isHidden
        restoreOrDismiss()
    }

    func close() {
        guard !closing else { return }
        closing = true
        dismissAll()
        panels.values.forEach { $0.close() }
        panels.removeAll()
    }

    func restoreOrDismiss() {
        guard canPresent else { dismissAll(); return }
        let waking = state.isPassthrough && state.isOptionWakeActive && !controlsVisible
        if sleeping {
            dismissControls()
            dismissFeedback()
        } else {
            let overHandle = panels[.handle]?.isVisible == true && panels[.handle]?.frame.contains(NSEvent.mouseLocation) == true
            panels[.handle]?.detach()
            if overHandle || parent?.frame.contains(NSEvent.mouseLocation) == true || NSWorkspace.shared.isVoiceOverEnabled {
                controlsVisible = true
            }
        }
        position()
        if waking && controlsVisible { showFeedback(symbol: "option", message: "临时操作") }
    }

    func position() {
        guard canPresent, sleeping || controlsVisible || state.feedback != nil, let placement else { return }
        if sleeping {
            show(.handle, frame: placement.handle) {
                PinnedDragHandle(passthroughActive: true, onTogglePassthrough: commands.togglePassthrough)
                    .frame(width: PinnedAccessoryLayout.handleSize.width, height: PinnedAccessoryLayout.handleSize.height)
                    .prismGlass(in: Circle())
            }
            return
        }
        if controlsVisible {
            if state.layout != placement.layout { state.layout = placement.layout }
            show(.toolbar, frame: placement.toolbar) { PinnedActionBar(state: state, commands: commands) }
            if state.inspectorVisible {
                show(.inspector, frame: placement.inspector) { PinnedInspector(state: state, commands: commands) }
            }
        }
        if state.feedback != nil {
            let occupied = controlsVisible ? placement.toolbar : nil
            if let frame = placement.feedback(avoiding: occupied), !state.inspectorVisible || !frame.intersects(placement.inspector) {
                show(.feedback, frame: frame) { PinnedFeedback(state: state) }
            } else {
                panels[.feedback]?.detach()
            }
        }
    }

    func toggleInspector() {
        guard canPresent, controlsVisible, !sleeping else { return }
        state.inspectorVisible.toggle()
        if !state.inspectorVisible { panels[.inspector]?.detach() }
        position()
    }

    func cancelOperation() {
        guard canPresent, !sleeping else { return }
        if state.inspectorVisible { toggleInspector() }
        else { commands.close() }
    }

    func setHovered(_ inside: Bool) {
        dismissTask?.cancel()
        dismissTask = nil
        guard canPresent, !sleeping else { return }
        if inside {
            guard !controlsVisible else { return }
            controlsVisible = true
            position()
        } else if controlsVisible && !NSWorkspace.shared.isVoiceOverEnabled {
            dismissTask = Task { @MainActor [weak self] in
                // Only recheck while straddling the gap or actively dragging a control.
                repeat {
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled, let self, self.canPresent, !self.sleeping else { return }
                    if !self.waitForPointer(at: NSEvent.mouseLocation) { return }
                } while !Task.isCancelled
            }
        }
    }

    private func waitForPointer(at point: CGPoint) -> Bool {
        guard let parent, let bar = panels[.toolbar], bar.isVisible else { return false }
        let inspector = state.inspectorVisible ? panels[.inspector] : nil
        if parent.frame.contains(point) || bar.frame.contains(point) || inspector?.frame.contains(point) == true {
            return false
        }
        if NSEvent.pressedMouseButtons & 1 != 0 || PinnedAccessoryLayout.bridges(point, from: parent.frame, to: bar.frame) {
            return true
        }
        if let inspector, PinnedAccessoryLayout.bridges(point, from: bar.frame, to: inspector.frame)
            || PinnedAccessoryLayout.bridges(point, from: parent.frame, to: inspector.frame) { return true }
        if !bar.isKeyWindow && inspector?.isKeyWindow != true { dismissControls(animated: true) }
        return false
    }

    func showFeedback(symbol: String, message: String) {
        guard canPresent, !sleeping else { return }
        feedbackTask?.cancel()
        state.feedback = (symbol, message)
        position()
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled else { return }
            self?.dismissFeedback()
        }
    }

    private func dismissFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        state.feedback = nil
        panels[.feedback]?.detach()
    }

    private func dismissControls(animated: Bool = false) {
        dismissTask?.cancel()
        dismissTask = nil
        controlsVisible = false
        state.inspectorVisible = false
        panels[.inspector]?.detach(animated: animated)
        panels[.toolbar]?.detach(animated: animated)
    }

    private func dismissAll() {
        dismissControls()
        dismissFeedback()
        panels[.handle]?.detach()
    }

    private func show<Content: View>(_ surface: Surface, frame: CGRect, @ViewBuilder content: () -> Content) {
        guard let parent else { return }
        let panel: PinnedAccessoryPanel
        if let existing = panels[surface] {
            panel = existing
            if panel.frame != frame { panel.setFrame(frame, display: true) }
        } else {
            panel = PinnedAccessoryPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                         backing: .buffered, defer: false)
            panel.identifier = NSUserInterfaceItemIdentifier("SnapX.pin.\(surface.rawValue)")
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = parent.level
            panel.hidesOnDeactivate = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.ignoresMouseEvents = surface == .feedback
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.onEscape = { [weak self] in self?.cancelOperation() }
            let host = PinnedTrackingHost(rootView: content())
            if surface == .toolbar || surface == .inspector {
                host.onHover = { [weak self] in self?.setHovered($0) }
                panel.onResign = { [weak self] in self?.setHovered(false) }
            }
            host.sizingOptions = []
            panel.contentView = host
            ThemeManager.shared.applyTheme(to: panel)
            panels[surface] = panel
        }
        panel.reveal(above: parent, animated: surface != .handle)
    }
}
