import AppKit
import Carbon.HIToolbox
import XCTest
@testable import SnapX

final class SelectionAccessibilityTests: XCTestCase {
    @MainActor
    func testReturnAndVoiceOverConfirmOnlyTheVisibleTargetOnce() throws {
        for mode in [CaptureSelectionMode.framed, .ocr, .display] {
            for key in [kVK_Return, kVK_ANSI_KeypadEnter, nil] {
                let fixture = try Fixture(mode)
                defer { fixture.close() }
                let button = fixture.action
                XCTAssertTrue(button.isAccessibilityEnabled())
                XCTAssertTrue(button.accessibilityLabel()?.contains(mode == .display ? "整个屏幕" : "左侧窗口") == true)
                XCTAssertFalse(button.accessibilityFrame().isEmpty)
                XCTAssertNil(button.hitTest(CGPoint(x: 20, y: 20)))
                if let key {
                    fixture.canvas.keyDown(with: try fixture.key(key))
                } else {
                    XCTAssertTrue(button.accessibilityPerformPress())
                }
                XCTAssertFalse(button.isAccessibilityEnabled())
                XCTAssertFalse(button.accessibilityPerformPress())
                fixture.canvas.keyDown(with: try fixture.key(kVK_Return))
                XCTAssertEqual(fixture.input.requests.count, 1)
                switch (mode, fixture.input.requests.first) {
                case (.display, .display(let selection)):
                    XCTAssertEqual(selection.displayID, fixture.screen.displayID)
                    XCTAssertEqual(selection.rect, fixture.canvas.bounds)
                case (.framed, .window(let selection)), (.ocr, .window(let selection)):
                    XCTAssertEqual(selection.windowID, 98401)
                default:
                    XCTFail("The action must match a click on the highlighted target")
                }
            }
        }
    }

    @MainActor
    func testConfirmationDoesNotTakeModifiedKeysOrAutoRepeat() throws {
        for key in [kVK_Return, kVK_ANSI_KeypadEnter] {
            for flags: NSEvent.ModifierFlags in [.command, .control, .shift, .option, .function, .help,
                                                 [.command, .shift], [.control, .option, .numericPad]] {
                XCTAssertFalse(SelectionOverlayCanvasView.isConfirmationKey(UInt16(key), modifiers: flags))
                XCTAssertFalse(SelectionOverlayCanvasView.isCancellationKey(UInt16(kVK_Escape), modifiers: flags))
            }
        }
        XCTAssertFalse(SelectionOverlayCanvasView.isConfirmationKey(UInt16(kVK_Space), modifiers: []))
        XCTAssertTrue(SelectionOverlayCanvasView.isCancellationKey(UInt16(kVK_Escape), modifiers: []))
        let fixture = try Fixture(.framed)
        defer { fixture.close() }
        fixture.canvas.keyDown(with: try fixture.key(kVK_Return, repeating: true))
        XCTAssertTrue(fixture.input.requests.isEmpty)
        XCTAssertTrue(fixture.action.isAccessibilityEnabled())
    }

    @MainActor
    func testNoTargetStaleScreenInactiveAndTornDownOverlaysRejectBothActions() throws {
        let empty = try Fixture(.ocr, hasTargets: false)
        defer { empty.close() }
        try empty.expectNoConfirmation()

        let fixture = try Fixture(.display)
        defer { fixture.close() }
        let inside = fixture.input.location
        fixture.input.location.x = fixture.screen.frame.maxX + 10
        try fixture.expectNoConfirmation()
        fixture.input.location = inside
        fixture.input.buttons = 1
        try fixture.expectNoConfirmation()
        fixture.input.buttons = 0
        fixture.window.active = false
        try fixture.expectNoConfirmation()
        fixture.window.active = true
        fixture.window.presented = false
        try fixture.expectNoConfirmation()
        fixture.window.presented = true
        XCTAssertTrue(fixture.action.isAccessibilityEnabled())
        fixture.canvas.tearDown()
        try fixture.expectNoConfirmation()
    }

    @MainActor
    func testDisplayReleaseOnAnotherScreenDoesNotConfirmTheOriginalScreen() throws {
        let fixture = try Fixture(.display)
        defer { fixture.close() }
        let point = CGPoint(x: fixture.canvas.bounds.maxX + 15, y: 90)
        fixture.canvas.mouseDown(with: try fixture.mouse(.leftMouseDown, at: CGPoint(x: 100, y: 90)))
        fixture.input.location.x = fixture.screen.frame.maxX + 15
        fixture.canvas.mouseUp(with: try fixture.mouse(.leftMouseUp, at: point))
        try fixture.expectNoConfirmation()
    }

    @MainActor
    func testPointerMovingToAnotherTargetRequiresReviewBeforeConfirmation() throws {
        let fixture = try Fixture(.framed)
        defer { fixture.close() }
        fixture.input.location.x += fixture.screen.frame.width / 2
        fixture.canvas.keyDown(with: try fixture.key(kVK_Return))
        XCTAssertTrue(fixture.input.requests.isEmpty)
        XCTAssertTrue(fixture.action.accessibilityLabel()?.contains("右侧窗口") == true)
        XCTAssertTrue(fixture.action.accessibilityPerformPress())
        guard case let .window(target) = fixture.input.requests.first else { return XCTFail("Expected a window") }
        XCTAssertEqual(target.windowID, 98402)
    }

    @MainActor
    func testPressAndDragCannotExportEarlyOrLoseTheMouseUp() throws {
        for mode in [CaptureSelectionMode.framed, .ocr, .display] {
            let fixture = try Fixture(mode)
            defer { fixture.close() }
            let start = CGPoint(x: 100, y: 100), end = CGPoint(x: 260, y: 220)
            fixture.canvas.mouseDown(with: try fixture.mouse(.leftMouseDown, at: start))
            try fixture.expectNoConfirmation()
            fixture.canvas.mouseDragged(with: try fixture.mouse(.leftMouseDragged, at: end))
            try fixture.expectNoConfirmation()
            fixture.canvas.mouseUp(with: try fixture.mouse(.leftMouseUp, at: end))
            XCTAssertFalse(fixture.action.accessibilityPerformPress())
            XCTAssertEqual(fixture.input.requests.count, 1)
            if mode != .display {
                guard case let .area(selection) = fixture.input.requests.first else { return XCTFail("Expected a drag crop") }
                XCTAssertEqual(selection.rect, CGRect(x: 100, y: 100, width: 160, height: 120))
            }
        }
    }

    @MainActor
    func testLoupeReadsLatestPixelOnDemandWithoutDrawingAndClearsStaleValues() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 12, height: 8, bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
        let image = try XCTUnwrap(bitmap.makeImage())
        let fixture = try Fixture(.framed, image: image)
        defer { fixture.close() }
        let readout = try XCTUnwrap(fixture.canvas.accessibilityChildren()?.compactMap { $0 as? OpticalLoupeView }.first)
        XCTAssertTrue(readout.isAccessibilityElement())
        XCTAssertEqual(readout.accessibilityRole(), .staticText)
        let frame = CGRect(x: -100, y: 40, width: 600, height: 400)
        readout.update(at: CGPoint(x: -75, y: 65), in: frame, frozenImage: image)
        XCTAssertEqual(readout.accessibilityValue() as? String, "sRGB #FF0000，像素坐标 X 0，Y 0")
        readout.update(at: CGPoint(x: 475, y: 415), in: frame, frozenImage: image)
        XCTAssertEqual(readout.accessibilityValue() as? String, "sRGB #FF0000，像素坐标 X 11，Y 7")
        readout.clearSample()
        XCTAssertNil(readout.accessibilityValue())
        readout.update(at: .zero, in: frame, frozenImage: image)
        readout.isEnabled = false
        XCTAssertNil(readout.accessibilityValue())
    }
}

// This unpresented window exercises the actual responder and accessibility paths
// without activating the app, capturing a display, moving the pointer or copying.
@MainActor private final class Fixture {
    final class TestWindow: NSWindow {
        var active = false
        var presented = false
        override var isKeyWindow: Bool { active }
        override var isVisible: Bool { presented }
    }

    final class Input {
        var location = CGPoint.zero
        var buttons = 0
        var requests: [ScreenshotCaptureRequest] = []
    }

    let screen: NSScreen
    let window: TestWindow
    let canvas: SelectionOverlayCanvasView
    let action: NSView
    let input: Input

    init(_ mode: CaptureSelectionMode, hasTargets: Bool = true, image: CGImage? = nil) throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        self.screen = screen
        let frame = screen.frame
        let input = Input()
        self.input = input
        input.location = CGPoint(x: frame.minX + frame.width / 4, y: frame.midY)
        let display = CGDisplayBounds(screen.displayID)
        let targets = try (hasTargets ? [0, 1] : []).map { index in
            let rect = CGRect(x: display.minX + CGFloat(index) * display.width / 2, y: display.minY,
                              width: display.width / 2, height: display.height)
            return try XCTUnwrap(WindowCaptureInfoSnapshot(windowInfo: [
                kCGWindowNumber as String: NSNumber(value: 98401 + index),
                kCGWindowBounds as String: rect.dictionaryRepresentation,
                kCGWindowOwnerPID as String: NSNumber(value: 999999),
                kCGWindowOwnerName as String: index == 0 ? "左侧窗口" : "右侧窗口"
            ]))
        }
        window = TestWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        canvas = SelectionOverlayCanvasView(frame: CGRect(origin: .zero, size: frame.size), screen: screen,
            mode: mode, hotKeyHint: "⌘⇧S", frozenImage: image, frozenWindows: targets,
            pointerState: { (input.location, input.buttons) },
            captureHandler: { input.requests.append($0) }, cancelHandler: { XCTFail("Unexpected cancellation") })
        window.contentView = canvas
        window.active = true
        window.presented = true
        action = try XCTUnwrap(canvas.accessibilityChildren()?.compactMap { $0 as? NSView }
            .first { $0.accessibilityRole() == .button })
    }

    func close() {
        window.active = false
        window.presented = false
        canvas.tearDown()
        window.close()
    }

    func expectNoConfirmation(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertFalse(action.isAccessibilityEnabled(), file: file, line: line)
        XCTAssertFalse(action.accessibilityPerformPress(), file: file, line: line)
        canvas.keyDown(with: try key(kVK_Return))
        XCTAssertTrue(input.requests.isEmpty, file: file, line: line)
    }

    func key(_ code: Int, repeating: Bool = false) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: code == kVK_ANSI_KeypadEnter ? .numericPad : [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: repeating, keyCode: UInt16(code)))
    }

    func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1))
    }
}
