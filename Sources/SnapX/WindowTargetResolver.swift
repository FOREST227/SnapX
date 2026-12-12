import AppKit
import CoreGraphics
import Foundation
import QuartzCore

struct WindowCaptureInfoSnapshot: Sendable, Equatable {
    let windowID: CGWindowID
    let bounds: CGRect
    let ownerPID: Int32
    let layer: Int
    let alpha: Double
    let sharingState: Int
    let ownerName: String
    let windowName: String?
    let isOnScreen: Bool

    init?(windowInfo: [String: Any]) {
        guard let windowID = (windowInfo[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
              let boundsDictionary = windowInfo[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDictionary) else {
            return nil
        }

        self.windowID = windowID
        self.bounds = bounds
        self.ownerPID = (windowInfo[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
        self.layer = (windowInfo[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
        self.alpha = (windowInfo[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
        self.sharingState = (windowInfo[kCGWindowSharingState as String] as? NSNumber)?.intValue ?? 1
        self.ownerName = (windowInfo[kCGWindowOwnerName as String] as? String) ?? "Unknown App"
        self.windowName = windowInfo[kCGWindowName as String] as? String
        self.isOnScreen = (windowInfo[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true
    }

    func toWindowSelection(excludingProcessID processID: pid_t) -> WindowCaptureSelection? {
        guard ownerPID != processID,
              layer == 0,
              alpha > 0.01,
              sharingState != 0,
              isOnScreen,
              bounds.width >= 60,
              bounds.height >= 60 else {
            return nil
        }

        return WindowCaptureSelection(
            windowID: windowID,
            bounds: bounds,
            ownerName: ownerName,
            windowName: windowName
        )
    }
}

struct HighlightedCaptureTarget: Equatable {
    let highlightRect: CGRect
    let cropRect: CGRect
    let displayName: String
    let captureRequest: ScreenshotCaptureRequest
}

@MainActor
final class WindowTargetResolver {
    private static var cachedDockDisplayName: String?

    private let screen: NSScreen
    private let displayBounds: CGRect
    private let desktopTopEdge: CGFloat
    private let currentProcessID = ProcessInfo.processInfo.processIdentifier
    private let hasFrozenWindowSnapshot: Bool
    private let windowInfoCacheInterval: CFTimeInterval = 0.2

    private var frozenWindows: [WindowCaptureInfoSnapshot]?
    private var preparedWindowTargets: [HighlightedCaptureTarget]?
    private var windowInfoCacheTime: CFTimeInterval = 0

    init(
        screen: NSScreen,
        displayBounds: CGRect,
        desktopTopEdge: CGFloat,
        frozenWindows: [WindowCaptureInfoSnapshot]?
    ) {
        self.screen = screen
        self.displayBounds = displayBounds
        self.desktopTopEdge = desktopTopEdge
        self.frozenWindows = frozenWindows
        self.hasFrozenWindowSnapshot = frozenWindows != nil
    }

    func invalidateLiveTargets() {
        if !hasFrozenWindowSnapshot { preparedWindowTargets = nil }
    }

    func reset() {
        frozenWindows = nil
        preparedWindowTargets = nil
    }

    func target(at point: CGPoint, in containerBounds: CGRect) -> HighlightedCaptureTarget? {
        if let systemSurface = systemSurfaceCaptureTarget(at: point, in: containerBounds) {
            return systemSurface
        }

        for target in resolvedWindowTargets() where target.highlightRect.contains(point) {
            return target
        }

        return nil
    }

    func makeScreenSelection(with rect: CGRect) -> ScreenSelection? {
        guard screen.displayID != 0 else { return nil }
        return ScreenSelection(
            displayID: screen.displayID,
            rect: rect,
            scaleFactor: screen.backingScaleFactor, logicalSize: screen.frame.size
        )
    }

    private func resolvedWindowTargets() -> [HighlightedCaptureTarget] {
        if hasFrozenWindowSnapshot {
            if let preparedWindowTargets {
                return preparedWindowTargets
            }
            let built = buildWindowTargets(from: frozenWindows ?? [])
            preparedWindowTargets = built
            frozenWindows = nil
            return built
        }

        let now = CACurrentMediaTime()
        if let preparedWindowTargets, (now - windowInfoCacheTime) < windowInfoCacheInterval {
            return preparedWindowTargets
        }

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let rawList = (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []
        let snapshots = rawList.compactMap(WindowCaptureInfoSnapshot.init(windowInfo:))
        let built = buildWindowTargets(from: snapshots)
        preparedWindowTargets = built
        windowInfoCacheTime = now
        return built
    }

    private func buildWindowTargets(from snapshots: [WindowCaptureInfoSnapshot]) -> [HighlightedCaptureTarget] {
        var targets: [HighlightedCaptureTarget] = []
        targets.reserveCapacity(min(snapshots.count, 32))

        for snapshot in snapshots {
            guard let selection = snapshot.toWindowSelection(excludingProcessID: currentProcessID)?
                .clipped(to: displayBounds) else {
                continue
            }

            let localRect = ScreenGeometry.screenLocalFlippedRect(
                fromCGGlobalRect: selection.bounds,
                in: screen.frame,
                desktopTopEdge: desktopTopEdge
            )
            targets.append(HighlightedCaptureTarget(
                highlightRect: localRect.integral,
                cropRect: selection.bounds.offsetBy(dx: -displayBounds.minX, dy: -displayBounds.minY),
                displayName: selection.displayName,
                captureRequest: .window(selection)
            ))
        }

        return targets
    }

    private func systemSurfaceCaptureTarget(at point: CGPoint, in containerBounds: CGRect) -> HighlightedCaptureTarget? {
        if let menuBarRect = menuBarHighlightRect(in: containerBounds),
           menuBarRect.contains(point),
           let selection = makeScreenSelection(with: menuBarRect) {
            return HighlightedCaptureTarget(
                highlightRect: menuBarRect.integral,
                cropRect: menuBarRect,
                displayName: "菜单栏",
                captureRequest: .area(selection)
            )
        }

        if let dockRect = dockHighlightRect(in: containerBounds),
           dockRect.contains(point),
           let selection = makeScreenSelection(with: dockRect) {
            return HighlightedCaptureTarget(
                highlightRect: dockRect.integral,
                cropRect: dockRect,
                displayName: Self.resolveDockDisplayName(),
                captureRequest: .area(selection)
            )
        }

        return nil
    }

    private func menuBarHighlightRect(in containerBounds: CGRect) -> CGRect? {
        let topInset = screen.frame.maxY - screen.visibleFrame.maxY
        guard topInset > 0 else { return nil }
        return CGRect(x: 0, y: 0, width: containerBounds.width, height: topInset).integral
    }

    private func dockHighlightRect(in containerBounds: CGRect) -> CGRect? {
        let frame = screen.frame
        let visibleFrame = screen.visibleFrame

        let leftInset = visibleFrame.minX - frame.minX
        let rightInset = frame.maxX - visibleFrame.maxX
        let bottomInset = visibleFrame.minY - frame.minY
        let topInset = frame.maxY - visibleFrame.maxY

        if bottomInset >= leftInset, bottomInset >= rightInset, bottomInset > 0 {
            return CGRect(x: 0, y: containerBounds.height - bottomInset, width: containerBounds.width, height: bottomInset).integral
        }
        if leftInset >= rightInset, leftInset > 0 {
            return CGRect(x: 0, y: topInset, width: leftInset, height: containerBounds.height - topInset).integral
        }
        if rightInset > 0 {
            return CGRect(x: containerBounds.width - rightInset, y: topInset, width: rightInset, height: containerBounds.height - topInset).integral
        }
        return nil
    }

    private static func resolveDockDisplayName() -> String {
        if let cachedDockDisplayName { return cachedDockDisplayName }
        guard let windowInfoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return "Dock"
        }
        for windowInfo in windowInfoList {
            let ownerName = (windowInfo[kCGWindowOwnerName as String] as? String) ?? ""
            let windowName = (windowInfo[kCGWindowName as String] as? String) ?? ""
            if windowName == "Dock", !ownerName.isEmpty {
                cachedDockDisplayName = ownerName
                return ownerName
            }
        }
        cachedDockDisplayName = "Dock"
        return "Dock"
    }
}
