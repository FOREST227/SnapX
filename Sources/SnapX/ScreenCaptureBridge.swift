import AppKit
import SnapXCore
@preconcurrency import ScreenCaptureKit

enum ScreenCaptureBridge {
    static func windowList() async -> [WindowCaptureInfoSnapshot]? {
        await firstReply { reply in
            let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            reply((info as? [[String: Any]])?.compactMap(WindowCaptureInfoSnapshot.init(windowInfo:)))
        }
    }

    static func captureDisplay(_ displayID: CGDirectDisplayID) async -> CGImage? {
        await firstReply { reply in
            SCScreenshotManager.captureImage(in: CGDisplayBounds(displayID)) { image, _ in reply(image) }
        }
    }

    static func captureDisplayBelowWindow(_ displayID: CGDirectDisplayID, belowWindowID: CGWindowID) async -> CGImage? {
        await firstReply { reply in
            // Collect window IDs at or above belowWindowID so ScreenCaptureKit composites only windows strictly underneath it.
            let excludedIDs: Set<CGWindowID> = {
                guard let infoList = CGWindowListCopyWindowInfo([.optionOnScreenAboveWindow, .optionIncludingWindow], belowWindowID) as? [[String: Any]] else {
                    return [belowWindowID]
                }
                var ids: Set<CGWindowID> = [belowWindowID]
                for entry in infoList {
                    if let num = entry[kCGWindowNumber as String] as? UInt32 {
                        ids.insert(num)
                    }
                }
                return ids
            }()

            SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, _ in
                guard let content,
                      let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
                    reply(nil)
                    return
                }
                let excludedWindows = content.windows.filter { excludedIDs.contains($0.windowID) }
                guard excludedWindows.contains(where: { $0.windowID == belowWindowID }) else { reply(nil); return }
                let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)
                let config = SCStreamConfiguration()
                let scale = max(1, Int((CGFloat(CGDisplayPixelsWide(displayID)) / max(CGFloat(scDisplay.width), 1)).rounded()))
                config.width = scDisplay.width * scale
                config.height = scDisplay.height * scale
                config.showsCursor = false
                SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, _ in
                    reply(image)
                }
            }
        }
    }
}
