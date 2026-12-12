import AppKit
import SwiftUI
import XCTest
@testable import SnapX

final class PrismEditorTests: XCTestCase {
    private typealias Metrics = ScreenshotEditorToolbarMetrics

    @MainActor
    func testOCRStatusOnlyConfirmsWritesAndNeverReplacesANewerClipboard() {
        let text = VisionOCRResult(indentedText: "first\n  second", mergedParagraphText: "first second", barcodes: ["code"])
        let code = VisionOCRResult(indentedText: "", mergedParagraphText: "", barcodes: ["123", "456"])
        let empty = VisionOCRResult(indentedText: "", mergedParagraphText: "", barcodes: [])
        var attempts: [String] = []
        func record(_ payload: String) -> Bool {
            attempts.append(payload)
            return payload == text.indentedText
        }
        XCTAssertNil(RecognizedTextPresenter.automaticCopyStatus(for: text, verdict: .discard, write: record))
        XCTAssertNil(RecognizedTextPresenter.automaticCopyStatus(for: empty, verdict: .mayWrite, write: record))
        XCTAssertEqual(RecognizedTextPresenter.automaticCopyStatus(for: text, verdict: .manualOnly, write: record), .ready)
        XCTAssertTrue(attempts.isEmpty)
        XCTAssertEqual(RecognizedTextPresenter.automaticCopyStatus(for: code, verdict: .mayWrite, write: record), .failed)
        XCTAssertEqual(RecognizedTextPresenter.automaticCopyStatus(for: text, verdict: .mayWrite, write: record), .copied)
        XCTAssertEqual(attempts, ["123\n456", text.indentedText])
    }

    func testEveryDrawingToolRemainsReachableWithoutShiftingTheCopyButton() throws {
        XCTAssertEqual(Metrics.height, 49)
        XCTAssertEqual(Metrics.sectionSpacing, 12)
        XCTAssertEqual(Metrics.contentWidth, 651)
        for width: CGFloat in [300, 304, 320, 400, 514, 515, 588, 595, 628, 650, 651, 1024] {
            let plan = Metrics(availableWidth: width)
            let editWidth = plan.usesEditMenu ? Metrics.inset * 2 + Metrics.actionSize : Metrics.editWidth
            let copyRight = plan.width - Metrics.inset
            XCTAssertGreaterThanOrEqual(plan.toolSide, 24)
            XCTAssertEqual(plan.drawingWidth + 2 * Metrics.sectionSpacing + editWidth + Metrics.deliveryWidth, plan.width)
            for tool in ScreenshotEditorTool.allCases {
                let visible = plan.visibleTools(selected: tool)
                XCTAssertTrue(visible.contains(tool))
                XCTAssertEqual(Set(visible).count, visible.count)
                let count = CGFloat(visible.count + (plan.usesToolMenu ? 1 : 0))
                let measured = count * plan.toolSide + (count - 1) * Metrics.toolSpacing + Metrics.inset * 2
                XCTAssertLessThanOrEqual(measured, plan.drawingWidth + 0.001)
                XCTAssertEqual(copyRight, min(width, Metrics.contentWidth) - 7)
                for trayWidth in [100, min(width, 450), plan.width] {
                    let center = plan.parameterCenter(for: tool, trayWidth: trayWidth)
                    XCTAssertGreaterThanOrEqual(center - trayWidth / 2, 0)
                    XCTAssertLessThanOrEqual(center + trayWidth / 2, plan.width + 0.001)
                }
            }
        }
        let wide = Metrics()
        let anchors = ScreenshotEditorTool.allCases.map { wide.parameterCenter(for: $0, trayWidth: 100) }
        XCTAssertEqual(anchors, anchors.sorted())
        XCTAssertEqual(Set(anchors).count, ScreenshotEditorTool.allCases.count)
        let expanded = ScreenshotEditorTool.allCases.map {
            wide.parameterCenter(for: $0, trayWidth: 601, track: -228...879)
        }
        XCTAssertEqual(expanded, anchors, "The expanded and collapsed centers match when both fit the screen")
    }

    func testBothTracksStayInsideTheUsableDisplayOnEitherSideOfTheSelection() {
        for width: CGFloat in [304, 580, 651, 1280] {
            let bounds = CGRect(x: 55, y: 36, width: width, height: 640)
            for x in [bounds.minX, bounds.midX, bounds.maxX - 80] {
                for y in [bounds.minY, bounds.midY, bounds.maxY - 80] {
                    let image = CGRect(x: x, y: y, width: 80, height: 80)
                    let row = ScreenshotEditorLayout.mainRow(for: image, in: bounds)
                    let top = ScreenshotEditorLayout.parameterTop(for: row, image: image, in: bounds)
                    let tray = CGRect(x: row.minX, y: top, width: row.width, height: Metrics.secondaryCapsuleHeight)
                    XCTAssertTrue(bounds.contains(row))
                    XCTAssertTrue(bounds.contains(tray))
                    XCTAssertFalse(tray.intersects(row))
                    XCTAssertFalse(row.intersects(image))
                    XCTAssertFalse(tray.intersects(image))
                    if y == bounds.maxY - 80 { XCTAssertLessThan(tray.maxY, row.minY) }
                    else { XCTAssertGreaterThan(tray.minY, row.maxY) }
                }
            }
            let row = ScreenshotEditorLayout.mainRow(for: bounds, in: bounds)
            let y = ScreenshotEditorLayout.parameterTop(for: row, image: bounds, in: bounds)
            XCTAssertEqual(row.maxY, bounds.maxY)
            XCTAssertGreaterThanOrEqual(y, bounds.minY)
            XCTAssertLessThan(y, row.minY)
        }
    }

    @MainActor
    func testTrayToggleDoesNotCommitHistoryOrChangeDrawingAndReopensForANewTool() {
        let model = ScreenshotEditorViewModel(image: NSImage(size: CGSize(width: 50, height: 40)), previewGenerator: { _ in nil })
        model.selectedColor = .darkRed
        model.strokeLineWidth = 6
        model.addStepCounter(at: CGPoint(x: 20, y: 15))
        model.undoLastAnnotation()
        let revision = model.revision
        for tool in ScreenshotEditorTool.allCases {
            if model.activeTool != tool { model.selectTool(tool) }
            XCTAssertTrue(model.parametersExpanded)
            model.selectTool(tool)
            XCTAssertFalse(model.parametersExpanded)
            XCTAssertEqual(model.activeTool, tool)
            XCTAssertEqual(model.revision, revision)
            XCTAssertEqual(model.selectedColor, .darkRed)
            XCTAssertEqual(model.strokeLineWidth, 6)
            XCTAssertTrue(model.canRedo)
        }
        model.selectTool(.stepCounter)
        XCTAssertTrue(model.parametersExpanded)
        model.redoLastAnnotation()
        XCTAssertEqual(model.nextStepNumber, 2)
    }

    @MainActor
    func testNarrowAndExpandedRowsFitTheSameBudgetDuringOCRAndTextInput() {
        let model = ScreenshotEditorViewModel(image: NSImage(size: CGSize(width: 200, height: 100)))
        model.activeTool = .text
        model.hasActiveTextDraft = true
        _ = model.beginTextExtraction()
        for width: CGFloat in [300, 515, 651] {
            let view = ScreenshotEditorToolbarView(viewModel: model, onSelectTool: model.selectTool, onUndo: {},
                onExtractText: {}, onSave: {}, onPin: {}, onClose: {}, onDone: {}, availableWidth: width)
            let size = NSHostingView(rootView: view).fittingSize
            XCTAssertEqual(size.width, width, accuracy: 1)
            XCTAssertEqual(size.height, Metrics.height, accuracy: 1)
            let track = EditorParameterTrack(width: width, tool: model.activeTool, opensAbove: true) {
                ScreenshotEditorSecondaryCapsuleView(viewModel: model, hasActiveTextDraft: true,
                    onCommitTextDraft: {}, availableWidth: width, opensAbove: true)
            }
            let tray = NSHostingView(rootView: track).fittingSize
            XCTAssertEqual(tray.width, width, accuracy: 1)
            XCTAssertEqual(tray.height, Metrics.secondaryCapsuleHeight, accuracy: 1)
        }
        model.cancelTextExtraction()
    }

    @MainActor
    func testToolSymbolsResolveInBothToolbarAndOverflowMenu() {
        for tool in ScreenshotEditorTool.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: tool.symbolName, accessibilityDescription: tool.title), tool.title)
        }
    }

    @MainActor
    func testEditorPixelMeterUsesTheCropRoundingAndBackingScale() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 80, bitsPerComponent: 8,
            bytesPerRow: 400, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: CGSize(width: 50, height: 40))
        let model = ScreenshotEditorViewModel(image: image, cropInfo: ScreenshotEditorCropInfo(
            fullScreenImage: image, selectionRect: CGRect(origin: .zero, size: image.size), displayID: 1, scaleFactor: 2))
        let proposed = CGRect(x: 2.25, y: 1, width: 11, height: 15)
        XCTAssertEqual(model.pixelSize(), CGSize(width: 100, height: 80))
        XCTAssertEqual(model.pixelSize(for: proposed), CGSize(width: 23, height: 30))
        model.recrop(newRect: proposed)
        XCTAssertEqual(model.pixelSize(), CGSize(width: 23, height: 30))
        XCTAssertEqual(model.image.size, proposed.size)
        XCTAssertEqual(try XCTUnwrap(model.image.cgImageRepresentation).width, 23)
        model.addStepCounter(at: CGPoint(x: 5, y: 7))
        let exported = try model.renderedImage()
        XCTAssertEqual(exported.size, proposed.size)
        let png = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(exported.pngRepresentation)))
        XCTAssertEqual(png.pixelsWide, 23)
        XCTAssertEqual(png.pixelsHigh, 30)
        model.undoLastAnnotation()
        model.undoLastAnnotation()
        XCTAssertEqual(model.pixelSize(), CGSize(width: 100, height: 80))
    }
}
