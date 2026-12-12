import ApplicationServices
import AppKit
import Foundation

@MainActor
final class PermissionsManager {
    var onStateChanged: ((ScreenCapturePermissionStatus, Bool) -> Void)?

    private(set) var screenCaptureStatus: ScreenCapturePermissionStatus = .needsPermission
    private(set) var isAccessibilityGranted = false

    private var applicationDidBecomeActiveObserver: NSObjectProtocol?
    private var accessibilityPermissionMonitor: Timer?
    private var pendingLaunchScreenCapturePrompt = false

    var hasScreenCapturePermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    func requestScreenCapturePermission() -> Bool {
        if hasScreenCapturePermission {
            updateStates(screenCapture: .granted, accessibility: isAccessibilityGranted)
            return true
        }
        let granted = CGRequestScreenCaptureAccess()
        updateStates(screenCapture: granted ? .granted : .needsPermission, accessibility: isAccessibilityGranted)
        return granted
    }

    func startObserving() {
        guard applicationDidBecomeActiveObserver == nil else { return }

        applicationDidBecomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePendingLaunchScreenCapturePromptIfNeeded()
            }
        }
    }

    func tearDown() {
        if let applicationDidBecomeActiveObserver {
            NotificationCenter.default.removeObserver(applicationDidBecomeActiveObserver)
            self.applicationDidBecomeActiveObserver = nil
        }

        accessibilityPermissionMonitor?.invalidate()
        accessibilityPermissionMonitor = nil
    }

    func refreshScreenCaptureStatus() {
        let next: ScreenCapturePermissionStatus = hasScreenCapturePermission ? .granted : .needsPermission
        updateStates(screenCapture: next, accessibility: isAccessibilityGranted)
    }

    func refreshAccessibilityStatus() {
        let granted = Self.checkAccessibilityPermission(prompt: false)
        updateStates(screenCapture: screenCaptureStatus, accessibility: granted)
    }

    func refreshStates() {
        let nextCapture: ScreenCapturePermissionStatus = hasScreenCapturePermission ? .granted : .needsPermission
        let nextAccessibility = Self.checkAccessibilityPermission(prompt: false)
        updateStates(screenCapture: nextCapture, accessibility: nextAccessibility)
    }

    func applyPreviewState(granted: Bool) {
        updateStates(screenCapture: granted ? .granted : .needsPermission, accessibility: granted)
    }

    func requestMissingPermissionsOnLaunchIfNeeded() {
        let needsScreenCapture = !hasScreenCapturePermission
        let needsAccessibility = !Self.checkAccessibilityPermission(prompt: false)
        guard needsScreenCapture || needsAccessibility else { return }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.requestLaunchPermissions(
                needsScreenCapture: needsScreenCapture,
                needsAccessibility: needsAccessibility
            )
        }
    }

    func requestScreenCaptureAccessFromUI() {
        let granted = CGRequestScreenCaptureAccess()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            if CGPreflightScreenCaptureAccess() {
                self.updateStates(screenCapture: .granted, accessibility: self.isAccessibilityGranted)
            } else if granted {
                self.presentRestartPrompt()
            } else {
                self.refreshScreenCaptureStatus()
            }
        }
    }

    func requestAccessibilityAccessFromUI() {
        if screenCaptureStatus == .needsPermission {
            pendingLaunchScreenCapturePrompt = true
        }

        _ = Self.checkAccessibilityPermission(prompt: true)
        refreshAccessibilityStatus()

        if pendingLaunchScreenCapturePrompt {
            startMonitoringAccessibilityPermissionIfNeeded()
        }
    }

    private func requestLaunchPermissions(needsScreenCapture: Bool, needsAccessibility: Bool) {
        NSApp.activate(ignoringOtherApps: true)

        if needsAccessibility {
            pendingLaunchScreenCapturePrompt = needsScreenCapture
            requestAccessibilityAccessFromUI()
            return
        }

        if needsScreenCapture {
            _ = requestScreenCapturePermission()
        }
    }

    private func handlePendingLaunchScreenCapturePromptIfNeeded() {
        guard pendingLaunchScreenCapturePrompt else { return }

        refreshAccessibilityStatus()
        guard isAccessibilityGranted else { return }

        accessibilityPermissionMonitor?.invalidate()
        accessibilityPermissionMonitor = nil
        pendingLaunchScreenCapturePrompt = false

        guard !hasScreenCapturePermission else {
            refreshScreenCaptureStatus()
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        _ = requestScreenCapturePermission()
    }

    private func startMonitoringAccessibilityPermissionIfNeeded() {
        guard accessibilityPermissionMonitor == nil else { return }

        accessibilityPermissionMonitor = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] timer in
            guard self != nil else {
                timer.invalidate()
                return
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.pendingLaunchScreenCapturePrompt else {
                    self.accessibilityPermissionMonitor?.invalidate()
                    self.accessibilityPermissionMonitor = nil
                    return
                }

                self.handlePendingLaunchScreenCapturePromptIfNeeded()
                if !self.pendingLaunchScreenCapturePrompt {
                    self.accessibilityPermissionMonitor?.invalidate()
                    self.accessibilityPermissionMonitor = nil
                }
            }
        }
    }

    private func updateStates(screenCapture: ScreenCapturePermissionStatus, accessibility: Bool) {
        let changed = (screenCaptureStatus != screenCapture) || (isAccessibilityGranted != accessibility)
        screenCaptureStatus = screenCapture
        isAccessibilityGranted = accessibility
        if changed {
            onStateChanged?(screenCapture, accessibility)
        }
    }

    private func presentRestartPrompt() {
        let alert = NSAlert()
        alert.messageText = "需要重启 SnapX"
        alert.informativeText = "屏幕录制权限已授予，请退出并重新打开 SnapX 使权限生效。"
        alert.addButton(withTitle: "退出")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn {
            NSApp.terminate(nil)
        }
    }

    private static func checkAccessibilityPermission(prompt: Bool) -> Bool {
        guard prompt else { return AXIsProcessTrusted() }
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }
}
