import AppKit
import SwiftUI
import XCTest
@testable import SnapX

final class EditorRefactorTests: XCTestCase {
    func testCropGeometryHitTestingAndClamping() {
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)
        XCTAssertEqual(EditorCropGeometry.hitEdge(at: CGPoint(x: 102, y: 103), in: rect), .topLeft)
        XCTAssertEqual(EditorCropGeometry.hitEdge(at: CGPoint(x: 300, y: 250), in: rect), .bottomRight)
        XCTAssertEqual(EditorCropGeometry.hitEdge(at: CGPoint(x: 200, y: 100), in: rect), .top)
        XCTAssertEqual(EditorCropGeometry.hitEdge(at: CGPoint(x: 100, y: 160), in: rect), .left)
        XCTAssertEqual(EditorCropGeometry.hitEdge(at: CGPoint(x: 180, y: 170), in: rect), .move)

        let screen = CGSize(width: 500, height: 400)
        let shrunk = EditorCropGeometry.adjustedRect(rect, edge: .topLeft, dx: 500, dy: 500, screenSize: screen)
        XCTAssertEqual(shrunk.width, EditorCropGeometry.minimumSize)
        XCTAssertEqual(shrunk.height, EditorCropGeometry.minimumSize)
        XCTAssertEqual(shrunk.maxX, rect.maxX)
        XCTAssertEqual(shrunk.maxY, rect.maxY)

        let moved = EditorCropGeometry.adjustedRect(rect, edge: .move, dx: -500, dy: 500, screenSize: screen)
        XCTAssertEqual(moved, CGRect(x: 0, y: 250, width: 200, height: 150))
    }

    func testScreenGeometryConversionsOnSecondaryDisplay() {
        let desktopTop: CGFloat = 1080
        // Secondary display to the right (x: 1920, y: 0..1080 in Cocoa, 0..1080 in CG)
        let secondaryFrame = CGRect(x: 1920, y: 0, width: 1440, height: 900)
        let cgWindowRect = CGRect(x: 2020, y: 230, width: 400, height: 300)
        let cocoaGlobal = ScreenGeometry.cocoaGlobalRect(fromCGGlobalRect: cgWindowRect, desktopTopEdge: desktopTop)
        XCTAssertEqual(cocoaGlobal, CGRect(x: 2020, y: 550, width: 400, height: 300))

        let localFlipped = ScreenGeometry.screenLocalFlippedRect(
            fromCGGlobalRect: cgWindowRect,
            in: secondaryFrame,
            desktopTopEdge: desktopTop
        )
        // Secondary screen maxY in Cocoa is 900; 900 - (550 + 300) = 50 from top of secondary screen.
        XCTAssertEqual(localFlipped, CGRect(x: 100, y: 50, width: 400, height: 300))
    }

    func testTextLayoutPreservesBoldAndItalicTraits() {
        let font = TextAnnotationLayout.makeFont(size: 24, weight: .bold, isItalic: true)
        let traits = font.fontDescriptor.symbolicTraits
        XCTAssertTrue(traits.contains(.italic))
        XCTAssertTrue(traits.contains(.bold))

        let narrowAnnotation = TextAnnotation(
            origin: CGPoint(x: 180, y: 20),
            text: "贴边长文本测试自动换行一致性",
            color: .red,
            fontSize: 20,
            isBold: true,
            isItalic: true,
            isUnderline: true,
            maxWidth: nil
        )
        XCTAssertEqual(TextAnnotationLayout.resolvedMaxWidth(for: narrowAnnotation, canvasWidth: 240), 52)
        let bounds = TextAnnotationLayout.bounds(for: narrowAnnotation, canvasSize: CGSize(width: 240, height: 200))
        XCTAssertLessThanOrEqual(bounds.width, 52)
        XCTAssertGreaterThan(bounds.height, 40)
    }

    @MainActor
    func testTinyRoundedRectPathDoesNotCrashAndToolbarWidthMatchesMetrics() {
        let tiny = AnnotationGeometry.roundedRectPath(rect: CGRect(x: 0, y: 0, width: 2, height: 2), cornerRadius: 10)
        XCTAssertFalse(tiny.isEmpty)
        XCTAssertEqual(ScreenshotEditorToolbarMetrics.contentWidth, 651)
        let vm = ScreenshotEditorViewModel(image: NSImage(size: NSSize(width: 120, height: 80)))
        let host = NSHostingView(rootView: ScreenshotEditorToolbarView(
            viewModel: vm,
            onSelectTool: { _ in },
            onUndo: {},
            onExtractText: {},
            onSave: {},
            onPin: {},
            onClose: {},
            onDone: {}
        ))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize.width, ScreenshotEditorToolbarMetrics.contentWidth, accuracy: 1.0)
    }

    @MainActor
    func testHistoryReplaceOrAddUpdatesSessionEntryWithoutDuplicating() throws {
        let history = ScreenshotHistory.sessionOnly()
        history.clear()
        defer { history.clear() }

        let initial = NSImage(size: NSSize(width: 80, height: 60))
        let recropped = NSImage(size: NSSize(width: 120, height: 90))

        let firstID = history.replaceOrAdd(id: nil, with: initial)
        XCTAssertEqual(history.items.count, 1)
        XCTAssertEqual(history.items.first?.image.size, NSSize(width: 80, height: 60))

        let updatedID = history.replaceOrAdd(id: firstID, with: recropped)
        XCTAssertEqual(history.items.count, 1, "Saving and finishing in the same editor session must update rather than duplicate")
        XCTAssertEqual(history.items.first?.id, updatedID)
        XCTAssertEqual(history.items.first?.image.size, NSSize(width: 120, height: 90))
    }
}
