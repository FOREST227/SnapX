import AppKit
import SwiftUI
import XCTest
@testable import SnapX

final class ReleaseJourneyTests: XCTestCase {
    func testFormatChoosesSameTextForDisplayAndDelivery() {
        let result = VisionOCRResult(indentedText: "a\n  b", mergedParagraphText: "a b", barcodes: ["abc"])
        XCTAssertEqual(OCRTextFormatMode.preserveIndentation.text(in: result), "a\n  b")
        XCTAssertEqual(OCRTextFormatMode.mergeParagraphs.text(in: result), "a b")
    }

    func testFormatWithoutMergedTextKeepsOriginal() {
        let result = VisionOCRResult(indentedText: "    hello", mergedParagraphText: "", barcodes: [])
        XCTAssertEqual(OCRTextFormatMode.mergeParagraphs.text(in: result), result.primaryClipboardText)
    }

    func testCodesOnlyAndEmptyResultsHaveConsistentFallback() {
        for codes in [[], ["qr-a", "qr-b", "qr-a"]] {
            let result = VisionOCRResult(indentedText: "", mergedParagraphText: "", barcodes: codes)
            for mode in OCRTextFormatMode.allCases {
                XCTAssertEqual(mode.text(in: result), codes.joined(separator: "\n"))
            }
        }
    }

    @MainActor
    func testDisplayedCountTracksCurrentTextAndBlankLines() {
        XCTAssertEqual(OCRResultHeader.summary(for: ""), "0 行 · 0 字符")
        XCTAssertEqual(OCRResultHeader.summary(for: "甲\r\n\n乙"), "3 行 · 4 字符")
        XCTAssertEqual(OCRResultHeader.summary(for: "甲乙"), "1 行 · 2 字符")
    }

    @MainActor
    func testHeaderUsesOneRowOrTwoWithoutWrappingCopyState() {
        for scheme in [ColorScheme.light, .dark] {
            for status in [OCRCopyStatus.ready, .copied, .failed] {
                for width: CGFloat in [420, 620] {
                    let header = OCRResultHeader(text: "SnapX 本机验收 12345\nOnly synthetic text and controls.",
                        canFormat: true, mode: .constant(.preserveIndentation), status: status, copy: {})
                    let view = NSHostingView(rootView: header.environment(\.colorScheme, scheme)
                        .fixedSize(horizontal: false, vertical: true).frame(width: width - 2 * AppPanelStyle.padding))
                    let height = view.fittingSize.height
                    XCTAssertGreaterThanOrEqual(height, 28)
                    XCTAssertLessThanOrEqual(height, width == 420 ? 68 : 32, "\(scheme) \(status) \(width)")
                }
            }
        }
    }

    @MainActor
    func testStationarySelectionRespondsToLensAndInvalidation() throws {
        let bounds = CGRect(x: 0, y: 0, width: 720, height: 440)
        let host = NSView(frame: bounds)
        let chrome = SelectionChromeLayerController(size: bounds.size, mode: .framed, hotKeyHint: "S")
        chrome.attach(to: host)
        let label = try XCTUnwrap(host.subviews.compactMap { $0 as? FloatingPillLabelView }.first)
        func show(_ rect: CGRect?) {
            chrome.render(in: bounds, appearance: host.effectiveAppearance,
                activeSnapResult: rect.map { EdgeSnapResult(rect: $0, edges: []) },
                highlightedTarget: nil, highlightedTargetRect: nil, isPointerInsideScreen: true,
                snappingHint: "", anchorPreviewPoint: nil)
        }
        let rect = CGRect(x: 443, y: 22, width: 256, height: 178)
        show(rect)
        chrome.positionReadouts(avoiding: nil)
        let initial = label.frame
        let lens = CGRect(x: initial.midX, y: initial.minY, width: 110, height: 132)
        chrome.positionReadouts(avoiding: lens)
        let shifted = label.frame
        XCTAssertFalse(shifted.intersects(lens))
        show(rect)
        chrome.positionReadouts(avoiding: lens)
        XCTAssertEqual(label.frame, shifted)
        show(nil)
        XCTAssertTrue(label.isHidden)
        show(rect)
        chrome.positionReadouts(avoiding: lens)
        XCTAssertEqual(label.frame, shifted)
        chrome.positionReadouts(avoiding: nil)
        XCTAssertEqual(label.frame, initial)
        XCTAssertFalse(label.isHidden)
    }

    @MainActor
    func testCaptureEditHistoryExportAndRemoval() async throws {
        let size = CGSize(width: 640, height: 360)
        let synthetic = NSImage(size: size)
        synthetic.lockFocus()
        NSColor.white.setFill()
        CGRect(origin: .zero, size: size).fill()
        synthetic.unlockFocus()
        let frame = try XCTUnwrap(synthetic.cgImageRepresentation)
        let history = ScreenshotHistory.sessionOnly()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for timing in [CaptureTimingMode.freezeFirst, .liveSelect] {
            let capture = CaptureCoordinator(history: history, captureDisplayImage: { _ in frame })
            capture.captureTimingMode = timing
            let ready = await capture.prepareCapture(displayIDs: [51])
            XCTAssertTrue(ready)
            let rect = CGRect(x: 40, y: 30, width: 256, height: 180)
            let result = await capture.imageForCapture(request: .area(.init(displayID: 51, rect: rect,
                scaleFactor: CGFloat(frame.width) / size.width, logicalSize: size)))
            let image = try XCTUnwrap(result)
            XCTAssertEqual(image.size, rect.size)
            let id = history.add(image)
            let editor = ScreenshotEditorViewModel(image: image)
            editor.addStepCounter(at: CGPoint(x: 80, y: 80))
            editor.undoLastAnnotation()
            XCTAssertTrue(editor.annotations.isEmpty)
            editor.redoLastAnnotation()
            let marked = try editor.renderedImage()
            let bytes = try XCTUnwrap(marked.pngRepresentation)
            XCTAssertNotEqual(bytes, image.pngRepresentation)
            _ = history.replaceOrAdd(id: id, with: marked)
            XCTAssertEqual(history.items.count, 1)
            let item = try XCTUnwrap(history.items.first)
            let export = try XCTUnwrap(item.original)
            XCTAssertTrue(PasteboardHelper.copyImage(export, to: board))
            XCTAssertEqual(try XCTUnwrap(NSImage(pasteboard: board)).size, rect.size)
            XCTAssertNotNil(NSImage(data: bytes))
            history.remove(item)
            XCTAssertTrue(history.items.isEmpty)
            capture.cancelSelectionMode()
            XCTAssertNil(capture.resolveFullScreenImage(displayID: 51).image)
        }
    }

    @MainActor
    func testCancelledCaptureCannotAcquireFrameOrReachHistory() async throws {
        let history = ScreenshotHistory.sessionOnly()
        var requests = 0
        let capture = CaptureCoordinator(history: history, captureDisplayImage: { _ in
            requests += 1
            return nil
        })
        capture.captureTimingMode = .liveSelect
        let ready = await capture.prepareCapture(displayIDs: [51])
        XCTAssertTrue(ready)
        capture.cancelSelectionMode()
        let result = await capture.imageForCapture(request: .area(.init(displayID: 51,
            rect: CGRect(x: 20, y: 10, width: 80, height: 30), scaleFactor: 1,
            logicalSize: CGSize(width: 120, height: 60))))
        XCTAssertNil(result)
        XCTAssertEqual(requests, 0)
        XCTAssertTrue(history.items.isEmpty)
    }
}
