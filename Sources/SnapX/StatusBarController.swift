import AppKit
import SwiftUI

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let appState: AppState
    private var lastHeightLimit: CGFloat?

    init(appState: AppState) {
        self.appState = appState
        super.init()

        configureStatusItem()
        configurePopover()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applyPopoverTheme),
            name: ThemeManager.themeChangedNotification,
            object: nil
        )

        appState.dismissStatusPanel = { [weak self] in
            self?.closePopover()
        }
    }

    func tearDown() {
        NotificationCenter.default.removeObserver(self)
        appState.dismissStatusPanel = nil
        closePopover()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    func closePopover() {
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        statusItem.button?.highlight(false)
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        ThemeManager.shared.preserveSystemAppearance(for: button.window)

        let image = Self.makeStatusIcon()
        image.isTemplate = true
        image.accessibilityDescription = "SnapX"

        button.image = image
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "SnapX"
    }

    private static func makeStatusIcon() -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()

            let inset: CGFloat = 2.25
            let arm: CGFloat = 4.25
            let brackets = NSBezierPath()
            brackets.lineWidth = 1.5
            brackets.lineCapStyle = .round
            for (cornerX, cornerY) in [(inset, 18 - inset), (18 - inset, 18 - inset),
                                       (inset, inset), (18 - inset, inset)] {
                let sx: CGFloat = cornerX < 9 ? 1 : -1
                let sy: CGFloat = cornerY < 9 ? 1 : -1
                brackets.move(to: CGPoint(x: cornerX + arm * sx, y: cornerY))
                brackets.line(to: CGPoint(x: cornerX, y: cornerY))
                brackets.line(to: CGPoint(x: cornerX, y: cornerY + arm * sy))
            }
            brackets.stroke()

            let cross = NSBezierPath()
            cross.lineWidth = 1.7
            cross.lineCapStyle = .round
            cross.move(to: CGPoint(x: 6.4, y: 11.6))
            cross.line(to: CGPoint(x: 11.6, y: 6.4))
            cross.move(to: CGPoint(x: 11.6, y: 11.6))
            cross.line(to: CGPoint(x: 6.4, y: 6.4))
            cross.stroke()
            return true
        }
    }

    private func configurePopover() {
        popover.behavior = .transient
        // SwiftUI owns the entrance. Synchronous dismissal keeps chrome out of the next capture.
        popover.animates = false
        popover.delegate = self
        popover.contentSize = CGSize(width: AppPanelStyle.menuWidth, height: 368)
        applyPopoverTheme()
    }

    private func ensurePopoverContentViewController() {
        let available = statusItem.button?.window?.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height
        let limit = available.map { max(1, $0 - 44) }
        guard popover.contentViewController == nil || lastHeightLimit != limit else { return }
        lastHeightLimit = limit
        let hostingController = NSHostingController(rootView: MenuBarContentView(
            appState: appState, animatesEntrance: true, maximumHeight: limit
        ))
        hostingController.sizingOptions = [.preferredContentSize]
        hostingController.view.wantsLayer = true
        hostingController.view.layer?.backgroundColor = .clear
        popover.contentViewController = hostingController
    }

    @objc private func applyPopoverTheme() {
        popover.appearance = ThemeManager.shared.currentTheme.nsAppearance
        ThemeManager.shared.applyTheme(to: popover.contentViewController?.view.window)
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }

        appState.refreshPermissionStates()
        ensurePopoverContentViewController()
        if let contentView = popover.contentViewController?.view {
            contentView.layoutSubtreeIfNeeded()
            let fitting = contentView.fittingSize
            if fitting.width > 0, fitting.height > 0 {
                popover.contentSize = fitting
            }
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        applyPopoverTheme()
        popover.contentViewController?.view.window?.makeKey()
    }

    @objc
    private func handleStatusItemClick(_ sender: Any?) {
        if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }
}
