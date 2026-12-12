import AppKit
import SwiftUI
import XCTest
@testable import SnapX

final class VisualPolishTests: XCTestCase {
    @MainActor
    func testHistoryDimensionsNormalizeDisplayFormats() {
        for value in ["1,440 × 900 px", "1440X900", "1440 px × 900 PX", "1440x900"] {
            XCTAssertEqual(HistoryBrowserModel.normalizedSize(value), "1440x900")
        }
    }

    @MainActor
    func testPinFeedbackDoesNotOverstateSuccess() {
        XCTAssertEqual(HistoryDetailView.pinFeedback(requested: 3, pinned: 0), .failure("原图不可用，未钉住截图"))
        XCTAssertEqual(HistoryDetailView.pinFeedback(requested: 3, pinned: 2), .warning("已钉住 2 张，另有 1 张原图不可用"))
        XCTAssertEqual(HistoryDetailView.pinFeedback(requested: 3, pinned: 3), .success("已钉住 3 张截图"))
    }

    func testStickerLayoutRespondsToBothDimensions() {
        for (w, h, layout) in [(119, 100, PinControlLayout.minimal), (240, 99, .minimal),
                               (120, 100, .compact), (239, 100, .compact), (240, 100, .regular)] {
            XCTAssertEqual(PinControlLayout.resolve(CGSize(width: w, height: h)), layout)
        }
    }

    func testLabelStaysInBoundsOnOffsetDisplay() {
        let screen = CGRect(x: -1440, y: -100, width: 1440, height: 900)
        for x in [screen.minX, screen.maxX - 20] {
            for y in [screen.minY, screen.maxY - 20] {
                let selection = CGRect(x: x, y: y, width: 20, height: 20)
                let label = SelectionHintLayout.label(size: CGSize(width: 212, height: 30), near: selection, in: screen)
                XCTAssertTrue(screen.contains(label))
                XCTAssertFalse(label.intersects(selection))
            }
        }
    }

    func testTopRightReadoutMovesAwayFromMagnifier() {
        let screen = CGRect(x: 0, y: 0, width: 720, height: 440)
        let lens = CGRect(x: 517, y: 222, width: 164, height: 168)
        let initial = SelectionHintLayout.label(size: CGSize(width: 240, height: 28),
            near: CGRect(x: 443, y: 22, width: 256, height: 178), in: screen)
        XCTAssertTrue(initial.intersects(lens))
        let label = SelectionHintLayout.avoidingLens(initial, lens: lens, bounds: screen)
        XCTAssertTrue(screen.contains(label))
        XCTAssertEqual(label.size, initial.size)
        XCTAssertFalse(label.intersects(lens))
        XCTAssertEqual(SelectionHintLayout.avoidingLens(initial, lens: nil, bounds: screen), initial)
    }

    func testSecondaryHintPrefersAvailableSpaceOrHides() throws {
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 300)
        let label = CGRect(x: 230, y: 24, width: 150, height: 28)
        let lens = CGRect(x: 390, y: 15, width: 180, height: 180)
        let point = try XCTUnwrap(SelectionHintLayout.hintOrigin(size: CGSize(width: 120, height: 26),
            beside: label, in: bounds, avoiding: lens))
        XCTAssertLessThanOrEqual(point.x + 120, label.minX)
        XCTAssertNil(SelectionHintLayout.hintOrigin(size: CGSize(width: 300, height: 26), beside: label, in: bounds))
    }

    func testWorkflowExplainsWhenOriginalIsCopied() {
        XCTAssertTrue(PostCaptureLandingMode.directAnnotate.description.contains("再复制"))
        XCTAssertTrue(PostCaptureLandingMode.quickAccessCard.description.contains("松手即复制原图"))
    }

    func testSwatchesAndRimsHaveDistinctAccessibleNames() {
        let names = ScreenshotAnnotationColor.allCases.map(\.localizedName)
        XCTAssertEqual(Set(names).count, 9)
        XCTAssertFalse(names.contains(""))
        XCTAssertEqual(Set(PinnedStickerRimStyle.allCases.map(\.shortTitle)).count, 4)
    }

    @MainActor
    func testToolbarFitsForEveryToolAndAppearance() {
        for scheme in [ColorScheme.light, .dark] {
            for tool in ScreenshotEditorTool.allCases {
                let vm = ScreenshotEditorViewModel(image: NSImage(size: CGSize(width: 720, height: 440)))
                vm.activeTool = tool
                let bar = ScreenshotEditorToolbarView(viewModel: vm, onSelectTool: { _ in }, onUndo: {},
                    onExtractText: {}, onSave: {}, onPin: {}, onClose: {}, onDone: {})
                let size = NSHostingView(rootView: bar.environment(\.colorScheme, scheme)).fittingSize
                XCTAssertEqual(size.width, ScreenshotEditorToolbarMetrics.contentWidth, accuracy: 1, tool.rawValue)
                XCTAssertEqual(size.height, ScreenshotEditorToolbarMetrics.height, accuracy: 1, tool.rawValue)
                let options = ScreenshotEditorSecondaryCapsuleView(viewModel: vm, hasActiveTextDraft: false, onCommitTextDraft: {})
                let secondary = NSHostingView(rootView: options.environment(\.colorScheme, scheme)).fittingSize
                XCTAssertLessThanOrEqual(secondary.width, size.width, tool.rawValue)
                XCTAssertLessThanOrEqual(secondary.height, ScreenshotEditorToolbarMetrics.secondaryCapsuleHeight, tool.rawValue)
            }
        }
    }
}
