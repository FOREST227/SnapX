import AppKit
import SwiftUI
import XCTest
@testable import SnapX

final class PrismQuickAccessTests: XCTestCase {
    func testCardFrameFitsAnOffsetDisplayAndShrinksOnNarrowDisplays() {
        for width: CGFloat in [280, 320, 334, 352, 370, 1440] {
            let bounds = CGRect(x: -1440, y: 80, width: width, height: 760)
            let frame = QuickAccessCardLayout.frame(in: bounds)
            XCTAssertTrue(bounds.contains(frame))
            XCTAssertEqual(frame.height, 149)
            if width >= 370 {
                XCTAssertEqual(frame.width, 334)
                XCTAssertEqual(frame.maxX, bounds.maxX - 18)
                XCTAssertEqual(frame.minY, bounds.minY + 18)
            }
        }
    }

    @MainActor
    func testFailedCopyIsPinnedUntilRetryAndSavingNeverFakesCopySuccess() {
        let image = NSImage(size: CGSize(width: 720, height: 440))
        let state = QuickAccessOverlayState(image: image, totalDuration: 3, copied: false)
        XCTAssertEqual(state.feedback, .failure("原图未复制"))
        XCTAssertFalse(state.advance(by: 4))
        state.save { _ in URL(fileURLWithPath: "/synthetic/example.png") }
        XCTAssertEqual(state.saveFeedback, .success("已保存到 example.png"))
        XCTAssertEqual(state.copyResult, .failed)
        state.retryCopy { _ in false }
        XCTAssertEqual(state.copyResult, .failed)
        XCTAssertFalse(state.advance(by: 4))
        state.retryCopy { $0 === image }
        XCTAssertEqual(state.feedback, .success("原图已复制"))
        state.retryCopy { _ in XCTFail("A successful copy must not be repeated"); return false }
        XCTAssertTrue(state.advance(by: 3))
    }

    @MainActor
    func testOnlyCardSessionsShowTheActualOriginalCopyResult() {
        let image = NSImage(size: CGSize(width: 128, height: 64))
        XCTAssertNil(ScreenshotEditorViewModel(image: image).quickCopyResult)
        for result in [QuickAccessCopyResult.copied, .failed] {
            let model = ScreenshotEditorViewModel(image: image, quickCopyResult: result)
            XCTAssertEqual(model.quickCopyResult, result)
            XCTAssertTrue(result.editorNotice.hasPrefix(result.feedback.message))
            model.selectTool(.mosaic)
            model.solidRedaction = true
            model.addMosaic(points: [CGPoint(x: 18, y: 21)])
            XCTAssertEqual(model.quickCopyResult, result)
        }
    }

    @MainActor
    func testCountdownPausesOnHoverDragKeyFocusManualPinAndSaveFailure() {
        let image = NSImage(size: CGSize(width: 720, height: 440))
        let state = QuickAccessOverlayState(image: image, totalDuration: 5)
        XCTAssertFalse(state.advance(by: 1.5))
        XCTAssertEqual(state.secondsLeft, 4)
        for reason in [\QuickAccessOverlayState.isHovered, \.isDragging, \.isFocused, \.isPinnedCountdown] {
            state[keyPath: reason] = true
            XCTAssertFalse(state.advance(by: 20))
            XCTAssertEqual(state.secondsLeft, 4)
            state[keyPath: reason] = false
        }
        state.save { _ in throw CocoaError(.fileWriteNoPermission) }
        XCTAssertEqual(state.saveFeedback, .failure("保存失败，请重试"))
        XCTAssertEqual(state.feedback, .success("原图已复制"))
        XCTAssertFalse(state.advance(by: 20))
        state.isPinnedCountdown = false
        XCTAssertFalse(state.advance(by: 3))
        XCTAssertTrue(state.advance(by: 0.5))
        XCTAssertFalse(QuickAccessOverlayState(image: image, totalDuration: 0).advance(by: 20))
    }

    @MainActor
    func testCardFeedbackFitsOnNarrowAndRegularSurfaces() {
        for copied in [true, false] {
            let state = QuickAccessOverlayState(image: NSImage(size: CGSize(width: 720, height: 440)), totalDuration: 5, copied: copied)
            for width: CGFloat in [280, 300, 334] {
                let view = QuickAccessOverlayView(state: state, width: width, onRetryCopy: { _ in true },
                    onDragCompleted: {}, onPin: {}, onAnnotate: {}, onExtractText: {}, onSave: {}, onClose: {})
                let host = NSHostingView(rootView: view)
                XCTAssertEqual(host.fittingSize, CGSize(width: width, height: 149))
            }
        }
    }

    @MainActor
    func testStandaloneOCRTemporarilyLeavesTheScreenAndRetainsItsTextSelection() throws {
        _ = NSApplication.shared
        RecognizedTextPresenter.present(text: "First line\nSecond line", parentWindow: nil)
        let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "提取到的文字" && $0.isVisible })
        defer { panel.close() }
        let root = try XCTUnwrap(panel.contentView)
        root.layoutSubtreeIfNeeded()
        func textView(_ view: NSView) -> NSTextView? {
            if let text = view as? NSTextView { return text }
            return view.subviews.lazy.compactMap(textView).first
        }
        let text = try XCTUnwrap(textView(root))
        let selection = NSRange(location: 2, length: 4)
        text.setSelectedRange(selection)
        let restore = try XCTUnwrap(RecognizedTextPresenter.suspendForCapture())
        XCTAssertFalse(panel.isVisible)
        XCTAssertNil(RecognizedTextPresenter.suspendForCapture())
        restore()
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(panel.contentView === root)
        XCTAssertEqual(text.selectedRange(), selection)
        let staleRestore = try XCTUnwrap(RecognizedTextPresenter.suspendForCapture())
        panel.close()
        staleRestore()
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor
    func testRapidCaptureAndCancelClearTheOCRPanelSynchronously() throws {
        _ = NSApplication.shared
        RecognizedTextPresenter.present(text: "Synthetic text", parentWindow: nil)
        let panel = try XCTUnwrap(NSApp.windows.first { $0.title == "提取到的文字" && $0.isVisible })
        defer { panel.close() }
        let coordinator = CaptureCoordinator(captureDisplayImage: { _ in XCTFail("Already cancelled"); return nil })
        // Do not yield to the window list or capture tasks. Validate both transitions in one turn.
        for _ in 0..<2 {
            coordinator.beginFramedSelectionMode()
            XCTAssertFalse(panel.isVisible)
            coordinator.cancelSelectionMode()
            XCTAssertTrue(panel.isVisible)
        }
    }

    @MainActor
    func testSynchronousCleanupOnlyCompletesOnce() {
        var count = 0
        let controller = QuickAccessOverlayWindowController(image: NSImage(size: CGSize(width: 64, height: 40)),
            sourceRect: .zero, dismissDuration: .persistent, onPin: { _, _ in }, onAnnotate: { _, _ in },
            onExtractText: { _ in }, onSave: { _ in throw CocoaError(.fileWriteNoPermission) }, copied: true,
            onDismissed: { count += 1 })
        controller.dismissImmediately()
        controller.dismissAnimated()
        controller.dismissImmediately()
        XCTAssertEqual(count, 1)
        XCTAssertEqual(controller.window?.isVisible, false)
    }
}
