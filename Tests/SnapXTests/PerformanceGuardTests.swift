import AppKit
import Carbon.HIToolbox
import Combine
import XCTest
@testable import SnapX

final class PerformanceGuardTests: XCTestCase {
    @MainActor func testEachEditNotifiesObserversAndInvalidatesOldOCR() {
        let vm = ScreenshotEditorViewModel(image: NSImage(size: CGSize(width: 200, height: 100)))
        var sends = 0
        let token = vm.objectWillChange.sink { sends += 1 }
        defer { token.cancel() }
        let initial = vm.revision
        vm.addStepCounter(at: .zero)
        let original = vm.revision
        vm.undoLastAnnotation()
        let undone = vm.revision
        vm.redoLastAnnotation()
        XCTAssertEqual(Set([initial, original, undone, vm.revision]).count, 4)
        XCTAssertEqual(sends, 3)
        let final = vm.revision
        vm.redoLastAnnotation()
        XCTAssertEqual(vm.revision, final)
        vm.strokeLineWidth = 6
        XCTAssertEqual(sends, 4)
        XCTAssertEqual(vm.revision, final, "Changing tool defaults is not a document edit")
    }

    @MainActor func testLateObserverSeesNewBranchAndRedoPreservesPayload() {
        let vm = ScreenshotEditorViewModel(image: NSImage(size: CGSize(width: 640, height: 480)))
        let path = (0..<512).map { CGPoint(x: $0, y: $0 % 200) }
        vm.addHighlight(points: path)
        let id = vm.annotations.first?.id
        var changes = 0
        let token = vm.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }
        vm.undoLastAnnotation()
        vm.redoLastAnnotation()
        XCTAssertEqual(vm.annotations.first?.id, id)
        guard case let .highlight(stroke) = vm.annotations.first else { return XCTFail("missing stroke") }
        XCTAssertEqual(stroke.points, path)
        vm.undoLastAnnotation()
        vm.addStepCounter(at: .zero)
        XCTAssertFalse(vm.canRedo)
        XCTAssertNotEqual(vm.annotations.first?.id, id)
        XCTAssertEqual(changes, 4)
    }

    @MainActor func testAppendAcrossSnapshotAndFullUndoRedo() {
        let vm = ScreenshotEditorViewModel(image: NSImage(size: CGSize(width: 320, height: 240)))
        for i in 1...64 { vm.addStepCounter(at: CGPoint(x: i, y: 60)) }
        let ids = vm.annotations.map(\.id)
        vm.annotations = Array(vm.annotations.dropFirst(40))
        vm.addStepCounter(at: .zero)
        let branch = vm.annotations.map(\.id)
        vm.undoLastAnnotation()
        vm.undoLastAnnotation()
        XCTAssertEqual(vm.annotations.map(\.id), ids)
        for _ in ids { vm.undoLastAnnotation() }
        XCTAssertTrue(vm.annotations.isEmpty)
        while vm.canRedo { vm.redoLastAnnotation() }
        XCTAssertEqual(vm.annotations.map(\.id), branch)
        XCTAssertEqual(vm.nextStepNumber, 26)
    }

    @MainActor func testReadoutPublishesLatestSameWidthValueBeforeDisplay() throws {
        let label = FloatingPillLabelView(frame: .zero)
        let field = try XCTUnwrap(label.subviews.compactMap { $0 as? NSTextField }.first)
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 360)
        for i in 101...199 {
            label.update(text: "\(i) × 120 pt", near: CGRect(x: 50, y: 80, width: i, height: 120),
                         in: bounds, numericHint: "")
        }
        label.layoutSubtreeIfNeeded()
        XCTAssertEqual(field.stringValue, "199 × 120 pt")
        label.update(text: "200 × 120 pt", near: bounds, in: bounds, numericHint: "")
        label.update(text: "已吸附 · 1000 × 120 pt", isSnapped: true, near: bounds, in: bounds, numericHint: "")
        label.layoutSubtreeIfNeeded()
        XCTAssertEqual(field.stringValue, "已吸附 · 1000 × 120 pt")
        XCTAssertTrue(bounds.contains(label.frame))
    }

    @MainActor func testRepeatedDragPreservesSpaceTranslationAndLastMouseUp() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 400)
        var delivered: CGRect?
        let view = SelectionOverlayCanvasView(frame: bounds, screen: screen, mode: .framed,
            hotKeyHint: "S", frozenImage: nil, frozenWindows: [], captureHandler: { request in
                if case .area(let selection) = request { delivered = selection.rect }
            }, cancelHandler: {})
        defer { view.tearDown() }
        func mouse(_ kind: NSEvent.EventType, _ x: Int, _ y: Int) -> NSEvent {
            NSEvent.mouseEvent(with: kind, location: view.convert(CGPoint(x: x, y: y), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1,
                clickCount: 1, pressure: 1)!
        }
        func space(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
                isARepeat: false, keyCode: UInt16(kVK_Space))!
        }
        view.mouseDown(with: mouse(.leftMouseDown, 40, 50))
        for _ in 0..<100 { view.mouseDragged(with: mouse(.leftMouseDragged, 200, 180)) }
        XCTAssertEqual(view.snapResult?.rect, CGRect(x: 40, y: 50, width: 160, height: 130))
        view.keyDown(with: space(.keyDown))
        view.mouseDragged(with: mouse(.leftMouseDragged, 210, 200))
        XCTAssertEqual(view.snapResult?.rect, CGRect(x: 50, y: 70, width: 160, height: 130))
        view.keyUp(with: space(.keyUp))
        view.mouseDragged(with: mouse(.leftMouseDragged, 210, 200))
        view.mouseUp(with: mouse(.leftMouseUp, 220, 210))
        XCTAssertEqual(delivered, CGRect(x: 50, y: 70, width: 170, height: 140))
    }
}
