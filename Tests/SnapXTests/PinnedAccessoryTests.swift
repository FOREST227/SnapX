import AppKit
import SwiftUI
import XCTest
@testable import SnapX

final class PinnedAccessoryTests: XCTestCase {
    func testAdaptiveMatMatchesTheExplicitStyleForEachAppearance() {
        for scheme in [ColorScheme.light, .dark] {
            XCTAssertEqual(PinnedStickerRimStyle.porcelainLight.rimFill(in: scheme), .white)
            XCTAssertEqual(PinnedStickerRimStyle.obsidianDark.rimFill(in: scheme), Color(white: 0.12))
            XCTAssertEqual(PinnedStickerRimStyle.frameless.rimFill(in: scheme), .clear)
            let explicit: PinnedStickerRimStyle = scheme == .dark ? .obsidianDark : .porcelainLight
            XCTAssertEqual(PinnedStickerRimStyle.adaptive.rimFill(in: scheme), explicit.rimFill(in: scheme))
        }
    }

    func testBarFlipsUpAndClampsHorizontallyOnOffsetDisplay() {
        let screen = CGRect(x: -1512, y: 134, width: 1512, height: 930)
        for x in [screen.minX, screen.midX - 20, screen.maxX - 50] {
            for y in [screen.minY, screen.minY + 60, screen.minY + 61, screen.maxY - 50] {
                let pin = CGRect(x: x, y: y, width: 50, height: 50)
                let placement = PinnedAccessoryLayout(pin: pin, visible: screen)
                XCTAssertEqual(placement.layout, .minimal)
                XCTAssertEqual(placement.toolbar.size, CGSize(width: 88, height: 47))
                XCTAssertTrue(screen.contains(placement.toolbar))
                XCTAssertTrue(screen.contains(placement.inspector))
                XCTAssertFalse(placement.inspector.intersects(placement.toolbar))
                XCTAssertFalse(placement.inspector.intersects(pin))
                if y - screen.minY < 61 {
                    XCTAssertEqual(placement.toolbar.minY, pin.maxY + 14)
                } else {
                    XCTAssertEqual(placement.toolbar.maxY, pin.minY - 14)
                }
            }
        }
    }

    func testRegularAndCompactBarsLeaveEveryPixelExposed() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 868)
        for width: CGFloat in [120, 239, 240, 502] {
            let pin = CGRect(x: 416, y: 280, width: width, height: 305)
            let placement = PinnedAccessoryLayout(pin: pin, visible: screen)
            XCTAssertEqual(placement.layout, width < 240 ? .compact : .regular)
            XCTAssertEqual(placement.toolbar.width, width < 240 ? 129 : 218)
            XCTAssertEqual(placement.toolbar.midX, pin.midX, accuracy: 0.5)
            XCTAssertEqual(placement.toolbar.maxY, pin.minY - 14)
            XCTAssertEqual(placement.inspector.maxY, placement.toolbar.minY - 14)
            let hud = try XCTUnwrap(placement.feedback(avoiding: placement.toolbar))
            for frame in [placement.toolbar, placement.inspector, placement.handle, hud] {
                XCTAssertTrue(screen.contains(frame))
                XCTAssertFalse(frame.intersects(pin))
            }
            XCTAssertFalse(hud.intersects(placement.toolbar))
        }
    }

    func testTallPinsUseSidesBeforeFallingBackToMinimalOverlay() {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 500)
        let tallPin = CGRect(x: 250, y: 0, width: 300, height: 500)
        let tall = PinnedAccessoryLayout(pin: tallPin, visible: screen)
        XCTAssertEqual(tall.toolbar.minX, tallPin.maxX + 14)
        let widePin = tallPin.insetBy(dx: -100, dy: 0)
        let wide = PinnedAccessoryLayout(pin: widePin, visible: screen)
        XCTAssertEqual(wide.layout, .minimal)
        XCTAssertFalse(wide.toolbar.intersects(widePin))
        let full = PinnedAccessoryLayout(pin: screen, visible: screen)
        XCTAssertEqual(full.layout, .minimal)
        XCTAssertTrue(screen.contains(full.toolbar))
        XCTAssertTrue(screen.contains(full.inspector))
        XCTAssertFalse(full.inspector.intersects(full.toolbar))
    }

    func testSlowPointerCanCrossBothGapsAndReachAllCorners() {
        let screen = CGRect(x: -1200, y: -900, width: 1200, height: 900)
        let pin = CGRect(x: -900, y: -440, width: 400, height: 200)
        let placement = PinnedAccessoryLayout(pin: pin, visible: screen)
        for (a, b) in [(pin, placement.toolbar), (placement.toolbar, placement.inspector)] {
            let gap = CGPoint(x: a.midX, y: a.minY - 7)
            XCTAssertTrue(PinnedAccessoryLayout.bridges(gap, from: a, to: b))
            XCTAssertTrue(PinnedAccessoryLayout.bridges(gap, from: b, to: a))
            XCTAssertFalse(PinnedAccessoryLayout.bridges(CGPoint(x: screen.minX, y: gap.y), from: a, to: b))
            XCTAssertFalse(PinnedAccessoryLayout.bridges(CGPoint(x: a.midX, y: a.midY), from: a, to: b))
        }
    }

    @MainActor
    func testInspectorKeepsBitmapAndOpacityIndependentAndEscapeDismissesOnlyInspector() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        // Mirror SelectionOverlay.rawAreaSelectionRect for an odd-height screen. Only the synthetic
        // selection is integral. Compare the actual window both before and after every rim change.
        let source = CGRect(x: screen.midX - 180, y: screen.midY - 96, width: 360, height: 192).integral
        let controller = PinnedScreenshotWindowController(image: NSImage(size: source.size), sourceRect: source,
                                                           rimStyle: .adaptive, onClose: { _ in })
        defer { controller.close() }
        controller.showWindow(nil)
        controller.setControlsHovered(true)
        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(window.frame.insetBy(dx: 8, dy: 8), source)
        let bar = try child("toolbar", of: window)
        let originalBar = bar.frame
        let barHost = try XCTUnwrap(bar.contentView as? PinnedTrackingHost<PinnedActionBar>)
        barHost.rootView.commands.toggleInspector()
        let inspector = try child("inspector", of: window)
        let host = try XCTUnwrap(inspector.contentView as? PinnedTrackingHost<PinnedInspector>)
        XCTAssertEqual(bar.frame, originalBar)
        host.rootView.commands.setOpacity(0.12)
        XCTAssertEqual(window.alphaValue, 0.25, accuracy: 0.001)
        XCTAssertEqual(host.rootView.state.opacity, 0.25, accuracy: 0.001)
        XCTAssertTrue(bar.styleMask.contains(.nonactivatingPanel))
        for style in [PinnedStickerRimStyle.porcelainLight, .obsidianDark, .frameless, .adaptive] {
            host.rootView.commands.selectRimStyle(style)
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(window.frame.insetBy(dx: style.rimWidth, dy: style.rimWidth), source)
            XCTAssertFalse(window.frame.intersects(bar.frame))
            XCTAssertFalse(window.frame.intersects(inspector.frame))
            XCTAssertTrue(inspector.isVisible)
        }
        inspector.cancelOperation(nil)
        XCTAssertFalse(inspector.isVisible)
        XCTAssertNil(inspector.parent)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(bar.isVisible)
    }

    @MainActor
    func testTinyOriginalAndActionsSurviveCaptureHidingAndOptionWake() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let source = CGRect(x: screen.midX, y: screen.minY + 12, width: 42, height: 33).integral
        var closed = 0
        let controller = PinnedScreenshotWindowController(image: NSImage(size: source.size), sourceRect: source,
                                                           rimStyle: .adaptive, onClose: { _ in closed += 1 })
        defer { controller.close() }
        controller.showWindow(nil)
        controller.setControlsHovered(true)
        controller.toggleInspector()
        let window = try XCTUnwrap(controller.window)
        let bar = try child("toolbar", of: window)
        let inspector = try child("inspector", of: window)
        XCTAssertEqual(bar.frame.size, PinControlLayout.minimal.size)
        XCTAssertEqual(bar.frame.minY, window.frame.maxY + 14)
        controller.setRimStyle(.frameless)
        XCTAssertEqual(window.frame, source.insetBy(dx: -1, dy: -1))
        controller.setCaptureActive(true)
        controller.setControlsHovered(true)
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(bar.isVisible)
        XCTAssertFalse(inspector.isVisible)
        controller.setMousePassthrough(true)
        XCTAssertTrue(window.childWindows?.isEmpty ?? true)
        controller.setCaptureActive(false)
        let handle = try child("handle", of: window)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertFalse(handle.ignoresMouseEvents)
        XCTAssertFalse(handle.frame.intersects(window.frame))
        controller.setOptionTemporaryWake(true)
        controller.setControlsHovered(true)
        XCTAssertTrue(bar.isVisible)
        XCTAssertFalse(window.ignoresMouseEvents)
        XCTAssertFalse(handle.isVisible)
        controller.setOptionTemporaryWake(false)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertFalse(bar.isVisible)
        XCTAssertTrue(handle.isVisible)
        controller.setHiddenFromDesktop(true)
        XCTAssertFalse(handle.isVisible)
        controller.setHiddenFromDesktop(false)
        XCTAssertTrue(handle.isVisible)
        controller.close()
        XCTAssertEqual(closed, 1)
        for panel in [bar, inspector, handle] {
            XCTAssertFalse(panel.isVisible)
            XCTAssertNil(panel.parent)
        }
    }

    @MainActor
    func testTinyRimChangesPreserveTheMountedBitmapAndItsZoom() throws {
        _ = NSApplication.shared
        let source = CGRect(x: 210, y: 234, width: 48, height: 28)
        let controller = PinnedScreenshotWindowController(image: NSImage(size: source.size), sourceRect: source,
                                                           rimStyle: .adaptive, onClose: { _ in })
        defer { controller.close() }
        let window = try XCTUnwrap(controller.window)
        let host = try XCTUnwrap(window.contentView)
        func findCanvas(in view: NSView) -> ZoomableImageCanvas? {
            if let canvas = view as? ZoomableImageCanvas { return canvas }
            return view.subviews.lazy.compactMap { findCanvas(in: $0) }.first
        }
        host.layoutSubtreeIfNeeded()
        let canvas = try XCTUnwrap(findCanvas(in: host))
        canvas.zoom(by: 1.2, at: CGPoint(x: 12, y: 7))
        let scale = canvas.scale
        let pan = canvas.pan
        XCTAssertNotEqual(pan, .zero)
        for style in [PinnedStickerRimStyle.frameless, .obsidianDark, .porcelainLight, .adaptive] {
            controller.setRimStyle(style)
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(findCanvas(in: host) === canvas)
            XCTAssertEqual(window.convertToScreen(canvas.convert(canvas.bounds, to: nil)), source)
            XCTAssertEqual(canvas.scale, scale, accuracy: 0.001)
            XCTAssertEqual(canvas.pan, pan)
        }
        // A later real resize must still apply the minimum fill zoom.
        window.setFrame(window.frame.insetBy(dx: -30, dy: -30), display: true)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(canvas.scale, scale)
    }

    @MainActor
    private func child(_ name: String, of parent: NSWindow) throws -> NSWindow {
        try XCTUnwrap(parent.childWindows?.first { $0.identifier?.rawValue == "SnapX.pin.\(name)" })
    }
}
