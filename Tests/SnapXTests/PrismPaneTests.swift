import AppKit
import SwiftUI
import XCTest
@testable import SnapX

final class PrismPaneTests: XCTestCase {
    @MainActor
    func testHistoryFindsVisibleNameTimeAndPixelSizeAtTwoTimesScale() throws {
        let image = NSImage(size: CGSize(width: 720, height: 440))
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1440, pixelsHigh: 880,
                                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                               isPlanar: false, colorSpaceName: .deviceRGB,
                                               bytesPerRow: 0, bitsPerPixel: 0))
        image.addRepresentation(rep)
        let time = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 2, day: 7,
                                                                            hour: 9, minute: 28, second: 17)))
        let identifier = try XCTUnwrap(UUID(uuidString: "ABCD12CF-00EC-4019-B527-FDAAEBC24331"))
        let item = HistoryItem(id: identifier, image: image, date: time)
        let model = HistoryBrowserModel()
        model.reconcile([item])
        let entry = try XCTUnwrap(model.results.entries.first)
        XCTAssertEqual(entry.time, "09:28:17")
        XCTAssertEqual(entry.dimensions, "1440 × 880 px")
        for query in [entry.name, "aBcd12", "  09:28\n", "2026-02-07", "1440x880", "1,440 × 880 PX", entry.dimensions] {
            model.searchQuery = query
            XCTAssertEqual(model.results.ids, [identifier], query)
        }
        for query in ["不存在", "720×440", "px", "21:28"] {
            model.searchQuery = query
            XCTAssertTrue(model.results.ids.isEmpty, query)
        }
    }

    @MainActor
    func testSearchPrunesHiddenSelectionsAndSeparatePreviewTargetsOnlyFocus() throws {
        let entries = (0..<4).map { index in
            HistoryItem(image: NSImage(size: NSSize(width: 18, height: 10)),
                        date: Date(timeIntervalSinceReferenceDate: Double(index) * 86_400))
        }
        let model = HistoryBrowserModel()
        model.reconcile(entries)
        let initial = model.results
        let ids = initial.ids
        XCTAssertEqual(ids, entries.reversed().map(\.id), "Arrow keys must follow the displayed day groups")
        model.selection.move(1, in: ids, extending: true)
        model.selection.move(1, in: ids)
        XCTAssertTrue(model.results === initial, "Navigating must reuse the filtered index")
        let all = model.results.entries
        let batch = HistoryActionTargets(all, selection: model.selection, expanded: false)
        XCTAssertTrue(batch.isBatch)
        XCTAssertEqual(batch.items.map(\.id), Array(ids[0...1]))
        XCTAssertEqual(batch.focused?.id, ids[2])
        let single = HistoryActionTargets(all, selection: model.selection, expanded: true)
        XCTAssertFalse(single.isBatch)
        XCTAssertEqual(single.items.map(\.id), [ids[2]])
        XCTAssertEqual(model.results.days.first?.entries.first?.id, ids.first)

        model.searchQuery = all[3].name
        XCTAssertEqual(model.selection.focusedID, ids[3])
        XCTAssertEqual(model.selection.selectedIDs, [ids[3]])
        model.searchQuery = "no such capture"
        XCTAssertNil(model.selection.focusedID)
        XCTAssertTrue(model.selection.selectedIDs.isEmpty)
        model.searchQuery = "  "
        model.selection.selectAll(in: ids)
        XCTAssertEqual(model.selection.selectedIDs, Set(ids))
    }

    @MainActor
    func testDeselectingPreviewKeepsSelectionFillAndDeletionOnTheSameImage() throws {
        let history = ScreenshotHistory.sessionOnly()
        let model = HistoryBrowserModel(history: history)
        let b = history.add(NSImage(size: NSSize(width: 16, height: 10)))
        let a = history.add(NSImage(size: NSSize(width: 18, height: 12)))
        let ids = model.results.ids
        XCTAssertEqual(ids, [a, b])
        model.selection.select(a, in: ids)
        model.selection.select(b, in: ids, command: true)
        model.selection.select(b, in: ids, command: true)
        XCTAssertEqual(model.selection.rowState(for: a), .init(selected: true, previewed: false, showsCheckmark: true))
        XCTAssertEqual(model.selection.rowState(for: b), .init(selected: false, previewed: true, showsCheckmark: false))
        let targets = HistoryActionTargets(model.results.entries, selection: model.selection, expanded: false)
        let deletion = try XCTUnwrap(HistoryDeletion(targets))
        XCTAssertEqual(deletion.ids, [a])
        XCTAssertEqual(deletion.title, "删除「\(HistoryIndexEntry.name(for: a))」？")
        let preview = HistoryActionTargets(model.results.entries, selection: model.selection, expanded: true)
        XCTAssertEqual(HistoryDeletion(preview)?.ids, [b])

        // Commands must not retarget an open alert, even if the selection changes.
        model.selection.select(b, in: ids)
        model.selection.select(b, in: ids, command: true)
        XCTAssertEqual(model.selection.selectedIDs, [b])
        history.removeAll { deletion.ids.contains($0.id) }
        XCTAssertEqual(model.results.ids, [b])
        XCTAssertEqual(model.selection.selectedIDs, [b])
        history.clear()
        XCTAssertTrue(model.results.days.isEmpty)
        XCTAssertNil(HistoryDeletion(HistoryActionTargets(model.results.entries, selection: model.selection, expanded: false)))
    }

    @MainActor
    func testChangingOCRFormatOnlyPreviewsAndManualCopyUsesTheCurrentFormat() {
        let result = VisionOCRResult(indentedText: "甲\n  乙", mergedParagraphText: "甲乙", barcodes: ["A", "A"])
        for initial in [OCRCopyStatus.ready, .failed, .copied] {
            var reading = OCRReadingState(initialCopyStatus: initial)
            let state = Binding(get: { reading }, set: { reading = $0 })
            var writes: [String] = []
            let header = OCRResultHeader(text: reading.mode.text(in: result), canFormat: true, mode: state.mode,
                                         status: initial, copy: {
                reading.copyAll(in: result) { writes.append($0); return writes.count > 1 }
            })
            header.mode = .mergeParagraphs
            XCTAssertEqual(reading.mode.text(in: result), "甲乙")
            XCTAssertEqual(reading.feedback.status(), .ready)
            XCTAssertEqual(reading.feedback.attempt, 0)
            XCTAssertTrue(writes.isEmpty)

            header.copy()
            XCTAssertEqual(reading.feedback.status(), .failed)
            header.mode = .mergeParagraphs
            XCTAssertEqual(reading.feedback.status(), .failed, "Reselecting the same format must preserve retry")
            header.copy()
            XCTAssertEqual(reading.feedback.status(), .copied)
            header.mode = .preserveIndentation
            XCTAssertEqual(reading.feedback.status(), .ready)
            XCTAssertEqual(writes, ["甲乙", "甲乙"])
            header.copy()
            XCTAssertEqual(writes, ["甲乙", "甲乙", "甲\n  乙"])
        }
    }

    func testChangingOCRFormatDoesNotRetryOrDismissABarcodeFailure() {
        var reading = OCRReadingState(initialCopyStatus: .ready)
        reading.feedback.copy("A", barcodeIndex: 1) { _ in false }
        reading.mode = .mergeParagraphs
        XCTAssertEqual(reading.feedback.status(), .ready)
        XCTAssertEqual(reading.feedback.status(for: 0), .ready)
        XCTAssertEqual(reading.feedback.status(for: 1), .failed)
        XCTAssertEqual(reading.feedback.attempt, 1)
    }

    func testFailedOCRCopyRequiresExplicitRetryAndStaleTimeoutCannotDismissIt() {
        let result = VisionOCRResult(indentedText: "甲\n  乙", mergedParagraphText: "甲乙", barcodes: ["A", "A"])
        var writes: [String] = []
        var feedback = OCRCopyFeedback(.copied)
        let first = feedback.attempt
        let text = OCRTextFormatMode.mergeParagraphs.text(in: result)
        feedback.copy(text) { writes.append($0); return false }
        feedback.dismissSuccess(for: first)
        feedback.dismissSuccess(for: feedback.attempt)
        XCTAssertEqual(feedback.status(), .failed)
        XCTAssertEqual(feedback.status().title, "重试复制")
        XCTAssertEqual(writes, ["甲乙"])
        feedback.copy(text) { writes.append($0); return true }
        XCTAssertEqual(writes, ["甲乙", "甲乙"])
        let retry = feedback.attempt
        feedback.copy(result.barcodes[1], barcodeIndex: 1) { writes.append($0); return true }
        feedback.dismissSuccess(for: retry)
        XCTAssertEqual(feedback.status(), .ready)
        XCTAssertEqual(feedback.status(for: 0), .ready)
        XCTAssertEqual(feedback.status(for: 1), .copied)
        feedback.dismissSuccess(for: feedback.attempt)
        XCTAssertEqual(feedback.status(for: 1), .ready)
        feedback.copy("") { _ in XCTFail("Empty results must never clear a clipboard"); return false }
        XCTAssertEqual(feedback.status(), .failed)
    }

    @MainActor
    func testOCRCopyActionHasStableWidthInEveryState() {
        _ = NSApplication.shared
        let sizes = [OCRCopyStatus.ready, .failed, .copied].map { status in
            NSHostingView(rootView: OCRCopyAction(status: status, action: {})).fittingSize
        }
        XCTAssertGreaterThan(sizes[0].width, 90)
        XCTAssertEqual(sizes[0].height, 35, accuracy: 0.5)
        XCTAssertEqual(sizes[0], sizes[1])
        XCTAssertEqual(sizes[0], sizes[2])
    }

    @MainActor
    func testOCRNativeTextHasOpaqueBackgroundAndParagraphSpacing() async throws {
        _ = NSApplication.shared
        let text = "甲\n    乙\n\n丙"
        let controller = RecognizedTextWindowController(text: text, onClose: {})
        defer { controller.close() }
        let host = try XCTUnwrap(controller.window?.contentView)
        host.layoutSubtreeIfNeeded()
        await Task.yield()
        func findText(in root: NSView) -> NSTextView? {
            if let text = root as? NSTextView { return text }
            return root.subviews.lazy.compactMap { findText(in: $0) }.first
        }
        let view = try XCTUnwrap(findText(in: host))
        XCTAssertEqual(view.string, text)
        XCTAssertEqual(view.font?.pointSize, 16)
        XCTAssertTrue(view.drawsBackground)
        XCTAssertTrue(view.isSelectable)
        let style = try XCTUnwrap(view.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.lineSpacing, 8)
    }

    @MainActor
    func testSidebarOnlyAppearsWhenBothWorkflowColumnsFit() {
        XCTAssertEqual(HistoryView.indexWidth, 249)
        XCTAssertEqual(SettingsPaneLayout.sidebarWidth, 200)
        XCTAssertFalse(SettingsPaneLayout(width: 320).showsSidebar)
        XCTAssertFalse(SettingsPaneLayout(width: SettingsPaneLayout.minimumSplitWidth - 1).showsSidebar)
        for width: CGFloat in [SettingsPaneLayout.minimumSplitWidth, 668, 720, 786] {
            let layout = SettingsPaneLayout(width: width)
            XCTAssertTrue(layout.showsSidebar)
            let available = width - SettingsPaneLayout.sidebarWidth - 2 * layout.padding - SettingsPaneLayout.columnSpacing
            XCTAssertGreaterThanOrEqual(available / 2, SettingsPaneLayout.minimumColumnWidth)
        }
    }

    func testReadingWindowFitsBesideAnEdgeOnAnOffsetDisplay() {
        let visible = CGRect(x: -1080, y: 144, width: 570, height: 326)
        let anchor = CGRect(x: -1080, y: 144, width: 40, height: 35)
        let frame = PrismPaneLayout.recognizedText.frame(near: anchor, in: visible)
        XCTAssertTrue(visible.contains(frame))
        XCTAssertEqual(frame.size, visible.size)
        let large = CGRect(x: -1440, y: 0, width: 1440, height: 860)
        let nearEdge = CGRect(x: -40, y: 790, width: 40, height: 30)
        let pane = PrismPaneLayout.recognizedText.frame(near: nearEdge, in: large)
        XCTAssertEqual(pane.maxX, large.maxX)
        XCTAssertEqual(pane.maxY, large.maxY)
        XCTAssertEqual(pane.size, PrismPaneLayout.recognizedText.preferred)
    }
}
