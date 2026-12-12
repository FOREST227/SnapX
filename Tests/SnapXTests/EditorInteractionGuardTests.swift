import AppKit
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import SnapX

final class EditorInteractionGuardTests: XCTestCase {
    @MainActor
    func testNoUnfinishedEditCanPublishPixelsAndCancellingUnlocksTheEditor() throws {
        let image = NSImage(size: CGSize(width: 80, height: 60))
        let model = ScreenshotEditorViewModel(image: image, previewGenerator: { _ in nil })
        model.selectTool(.mosaic)
        model.solidRedaction = true
        model.addStepCounter(at: CGPoint(x: 20, y: 25))
        model.undoLastAnnotation()
        let revision = model.revision
        for kind in [ScreenshotEditorViewModel.PointerInteraction.drawing, .cropping, .movingText] {
            _ = model.beginTextExtraction()
            model.beginInteraction(kind)
            XCTAssertFalse(model.isExtractingText)
            XCTAssertThrowsError(try model.renderedImage()) { error in
                XCTAssertEqual(error as? ScreenshotEditorViewModel.OutputError, .unfinishedEdit)
            }
            model.selectTool(.arrow)
            model.redoLastAnnotation()
            XCTAssertEqual(model.activeTool, .mosaic)
            XCTAssertEqual(model.revision, revision)
            model.cancelInteraction()
            XCTAssertTrue(model.canRedo)
            XCTAssertTrue(try model.renderedImage() === image)
        }
        model.hasActiveTextDraft = true
        XCTAssertThrowsError(try model.renderedImage())
        model.hasActiveTextDraft = false
        model.redoLastAnnotation()
        XCTAssertEqual(model.nextStepNumber, 2)
    }

    @MainActor
    func testDragEndingAfterAnotherInteractionCannotUnlockAnUncommittedMask() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 96, height: 64, bitsPerComponent: 8,
            bytesPerRow: 384, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 96, height: 64))
        let image = NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: CGSize(width: 96, height: 64))
        let model = ScreenshotEditorViewModel(image: image, previewGenerator: { _ in nil })
        model.solidRedaction = true
        model.beginInteraction(.cropping)
        model.cancelInteraction()
        model.beginInteraction(.drawing)
        model.endInteraction(.cropping)
        XCTAssertThrowsError(try model.renderedImage())
        model.addMosaic(points: [CGPoint(x: 48, y: 32)])
        model.endInteraction(.drawing)
        let output = NSBitmapImageRep(cgImage: try XCTUnwrap(model.renderedImage().cgImageRepresentation))
        let color = try XCTUnwrap(output.colorAt(x: 48, y: 32)?.usingColorSpace(.deviceRGB))
        XCTAssertLessThan(max(color.redComponent, color.greenComponent, color.blueComponent), 0.02)
        XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.01)
    }

    @MainActor
    func testEditorShortcutsRespectCompositionGesturesModifiersAndKeyRepeat() throws {
        func key(_ code: Int, _ chars: String, _ modifiers: NSEvent.ModifierFlags = [], repeated: Bool = false) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: 0, windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: repeated, keyCode: UInt16(code)))
        }
        let commands: [(NSEvent, EditorShortcut)] = [
            (try key(kVK_Return, "\r"), .copy), (try key(kVK_ANSI_KeypadEnter, "\u{3}"), .copy),
            (try key(kVK_ANSI_P, "p"), .pin), (try key(kVK_ANSI_7, "7"), .tool(.mosaic)),
            (try key(kVK_ANSI_Z, "z", .command), .undo), (try key(kVK_ANSI_Y, "y", .command), .redo),
            (try key(kVK_ANSI_Z, "z", [.shift, .command]), .redo)
        ]
        for (event, action) in commands {
            XCTAssertEqual(EditorShortcut.resolve(event, editingText: false, pointerBusy: false), action)
            XCTAssertEqual(EditorShortcut.resolve(event, editingText: false, pointerBusy: true), .consume)
            XCTAssertNil(EditorShortcut.resolve(event, editingText: true, pointerBusy: false))
        }
        let escape = try key(kVK_Escape, "\u{1b}")
        XCTAssertNil(EditorShortcut.resolve(escape, editingText: true, pointerBusy: false))
        XCTAssertEqual(EditorShortcut.resolve(escape, editingText: false, pointerBusy: true), .close)
        for (code, chars) in [(kVK_Return, "\r"), (kVK_ANSI_P, "p"), (kVK_ANSI_7, "7")] {
            XCTAssertNil(EditorShortcut.resolve(try key(code, chars, .command), editingText: false, pointerBusy: false))
            XCTAssertEqual(EditorShortcut.resolve(try key(code, chars, repeated: true), editingText: false, pointerBusy: false), .consume)
        }
    }

    @MainActor
    func testUnchangedTextKeepsIdentityWrapWidthAndCanvasRedo() throws {
        let model = ScreenshotEditorViewModel(image: NSImage(size: CGSize(width: 300, height: 160)))
        let origin = CGPoint(x: 56.25, y: 29.5)
        let label = "保留\n换行"
        model.commitText(label, editing: nil, origin: origin, maxWidth: 140)
        let id = try XCTUnwrap(model.annotations.first?.id)
        model.addStepCounter(at: CGPoint(x: 75, y: 30))
        model.undoLastAnnotation()
        let revision = model.revision
        XCTAssertFalse(model.textDraftHasChanges(label, editing: 0))
        model.commitText(label, editing: 0, origin: .zero, maxWidth: 320)
        XCTAssertEqual(model.revision, revision)
        XCTAssertEqual(model.annotations.first?.id, id)
        XCTAssertTrue(model.canRedo)
        model.redoLastAnnotation()
        XCTAssertEqual(model.nextStepNumber, 2)
        model.undoLastAnnotation()
        model.textIsItalic = true
        XCTAssertTrue(model.textDraftHasChanges(label, editing: 0))
        model.commitText(label, editing: 0, origin: .zero, maxWidth: 320)
        XCTAssertFalse(model.canRedo)
        guard case let .text(edited) = model.annotations.first else { return XCTFail("Expected text") }
        XCTAssertTrue(edited.isItalic)
        XCTAssertEqual(edited.origin, origin)
        XCTAssertEqual(edited.maxWidth, 140)
        model.undoLastAnnotation()
        XCTAssertEqual(model.annotations.first?.id, id)
        model.commitText("   ", editing: 0, origin: .zero, maxWidth: 0)
        XCTAssertTrue(model.annotations.isEmpty)
        model.undoLastAnnotation()
        XCTAssertEqual(model.annotations.first?.id, id)
    }

    @MainActor
    func testOutputWarningIsReadableAtEachCornerOfATinyCrop() {
        for width: CGFloat in [304, 655, 1120] {
            let bounds = CGRect(x: 41, y: 38, width: width, height: 440)
            let toast = ToastView(message: "复制失败，请重试", kind: .warning)
            let size = NSHostingView(rootView: toast.frame(width: min(360, width))).fittingSize
            for x in [bounds.minX, bounds.maxX - 8] {
                for y in [bounds.minY, bounds.maxY - 8] {
                    let image = CGRect(x: x, y: y, width: 8, height: 8)
                    let row = ScreenshotEditorLayout.mainRow(for: image, in: bounds)
                    let top = ScreenshotEditorLayout.parameterTop(for: row, image: image, in: bounds)
                    let dock = row.union(CGRect(x: row.minX, y: top, width: row.width, height: 43))
                    let readout = CGRect(x: bounds.minX, y: bounds.minY, width: width, height: 34)
                    let layout = EditorToastLayout(bounds: bounds, image: image, dock: dock, readout: readout)
                    let box = layout.frame(for: size)
                    XCTAssertGreaterThan(box.width, image.width)
                    XCTAssertGreaterThan(box.height, image.height)
                    XCTAssertTrue(bounds.contains(box))
                    XCTAssertFalse(dock.intersects(box))
                    XCTAssertFalse(readout.intersects(box))
                }
            }
        }
    }
}
