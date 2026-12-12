import AppKit

@MainActor
final class PinnedWindowManager {
    var onCountChanged: ((Int) -> Void)?
    var onVisibilityChanged: ((Bool) -> Void)?
    var onReannotateRequested: ((NSImage, CGRect?, @escaping (Bool) -> Void) -> Void)?
    private weak var editingPin: PinnedScreenshotWindowController?
    var onExtractTextRequested: ((NSImage) -> Void)?

    private var windowControllers: [PinnedScreenshotWindowController] = []
    private(set) var opacity: Double = 1.0
    private(set) var isMousePassthroughEnabled = false
    private(set) var defaultRimStyle: PinnedStickerRimStyle = .adaptive
    private(set) var areAllHidden = false
    private var captureActive = false

    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?

    func pin(image: NSImage, sourceRect: CGRect? = nil, rimStyle: PinnedStickerRimStyle? = nil) {
        if areAllHidden {
            setAllHidden(false)
        }
        let resolvedRim = rimStyle ?? defaultRimStyle
        let controller = PinnedScreenshotWindowController(
            image: image,
            sourceRect: sourceRect,
            rimStyle: resolvedRim,
            initialOpacity: opacity,
            onExtractText: { [weak self] img in
                self?.onExtractTextRequested?(img)
            },
            onReannotate: { [weak self] original, img, rect in
                guard let self, let edit = self.onReannotateRequested else { return }
                original.setHiddenFromDesktop(true)
                self.editingPin = original
                edit(img, rect) { [weak self, weak original] replaced in
                    guard let self, let original,
                          self.windowControllers.contains(where: { $0 === original }) else { return }
                    if self.editingPin === original { self.editingPin = nil }
                    if replaced { original.close() }
                    else { original.setHiddenFromDesktop(self.areAllHidden) }
                }
            },
            onClose: { [weak self] closed in
                self?.remove(closed)
            }
        )

        controller.setCaptureActive(captureActive)
        controller.setOptionTemporaryWake(NSEvent.modifierFlags.contains(.option))
        controller.setMousePassthrough(isMousePassthroughEnabled)
        windowControllers.append(controller)
        installOptionWakeMonitorsIfNeeded()
        onCountChanged?(windowControllers.count)
        controller.showWindow(nil)
        controller.window?.orderFrontRegardless()
    }

    func closeAll() {
        let current = windowControllers
        current.forEach { $0.close() }
        if areAllHidden {
            areAllHidden = false
            onVisibilityChanged?(false)
        }
    }

    func setAllHidden(_ hidden: Bool) {
        guard areAllHidden != hidden else { return }
        areAllHidden = hidden
        for controller in windowControllers {
            controller.setHiddenFromDesktop(hidden || editingPin === controller)
        }
        onVisibilityChanged?(hidden)
    }

    /// Keep the reference images on screen, but remove transient controls before freezing pixels.
    func setCaptureActive(_ active: Bool) {
        guard captureActive != active else { return }
        captureActive = active
        windowControllers.forEach { $0.setCaptureActive(active) }
    }

    func setOpacity(_ value: Double) {
        let normalized = min(max(value, 0.25), 1)
        opacity = normalized
        windowControllers.forEach { $0.setWindowOpacity(normalized) }
    }

    func setDefaultRimStyle(_ style: PinnedStickerRimStyle) {
        defaultRimStyle = style
        windowControllers.forEach { $0.setRimStyle(style) }
    }

    func setMousePassthrough(_ enabled: Bool) {
        isMousePassthroughEnabled = enabled
        windowControllers.forEach { $0.setMousePassthrough(enabled) }
    }

    private func remove(_ controller: PinnedScreenshotWindowController) {
        windowControllers.removeAll { $0 === controller }
        if windowControllers.isEmpty {
            tearDownOptionWakeMonitors()
            if areAllHidden {
                areAllHidden = false
                onVisibilityChanged?(false)
            }
        }
        onCountChanged?(windowControllers.count)
    }

    private func installOptionWakeMonitorsIfNeeded() {
        guard localFlagsMonitor == nil, globalFlagsMonitor == nil else { return }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleModifierFlagsChanged(event.modifierFlags)
            return event
        }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags
            Task { @MainActor [weak self] in
                self?.handleModifierFlagsChanged(flags)
            }
        }
    }

    private func tearDownOptionWakeMonitors() {
        if let localFlagsMonitor {
            NSEvent.removeMonitor(localFlagsMonitor)
            self.localFlagsMonitor = nil
        }
        if let globalFlagsMonitor {
            NSEvent.removeMonitor(globalFlagsMonitor)
            self.globalFlagsMonitor = nil
        }
    }

    private func handleModifierFlagsChanged(_ flags: NSEvent.ModifierFlags) {
        let optionHeld = flags.contains(.option)
        for controller in windowControllers {
            controller.setOptionTemporaryWake(optionHeld)
        }
    }
}
