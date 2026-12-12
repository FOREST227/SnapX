import AppKit
import XCTest
@testable import SnapX

final class InteractionRegressionTests: XCTestCase {
    private func solid(_ red: CGFloat) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100,
            bitsPerComponent: 8, bytesPerRow: 800, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(red: red, green: 0, blue: 0, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        return try XCTUnwrap(bitmap.makeImage())
    }

    @MainActor func testSamplingCacheUsesFrameAndPixelNotScreenPoint() throws {
        let loupe = OpticalLoupeView(frame: .zero)
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 400)
        _ = NSApplication.shared
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        host.wantsLayer = true
        host.addSubview(loupe)
        let black = try solid(0)
        let red = try solid(1)
        loupe.update(at: CGPoint(x: 100, y: 80), in: bounds, frozenImage: black)
        let oldPosition = loupe.frame.origin
        let original = try XCTUnwrap(loupe.currentSample)
        loupe.displayIfNeeded()
        loupe.needsDisplay = false
        XCTAssertFalse(loupe.update(at: CGPoint(x: 101, y: 80), in: bounds, frozenImage: black))
        XCTAssertEqual(loupe.currentSample, original)
        XCTAssertNotEqual(loupe.frame.origin, oldPosition)
        XCTAssertFalse(loupe.needsDisplay)
        XCTAssertTrue(loupe.update(at: CGPoint(x: 101, y: 80), in: bounds, frozenImage: red))
        XCTAssertEqual(loupe.currentSample?.hexString, "#FF0000")
        XCTAssertEqual(loupe.currentSample?.pixelX, 25)
        // AppKit can consume invalidation immediately and its cached window
        // bitmap is display-profile dependent. Check the requested redraw above
        // and render the actual center into an explicitly sRGB bitmap here.
        let output = try XCTUnwrap(CGContext(data: nil, width: Int(loupe.bounds.width), height: Int(loupe.bounds.height),
            bitsPerComponent: 8, bytesPerRow: 0, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        output.translateBy(x: 0, y: loupe.bounds.height)
        output.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: output, flipped: true)
        loupe.draw(loupe.bounds)
        NSGraphicsContext.restoreGraphicsState()
        let pixels = try XCTUnwrap(output.data).assumingMemoryBound(to: UInt8.self)
        let center = OpticalLoupeView.lensRect
        let offset = Int(center.midY) * output.bytesPerRow + Int(center.midX) * 4
        XCTAssertEqual(Array(UnsafeBufferPointer(start: pixels + offset, count: 4)), [255, 0, 0, 255])
        loupe.update(at: .init(x: 104, y: 80), in: bounds, frozenImage: red)
        XCTAssertEqual(loupe.currentSample?.pixelX, 26)
        loupe.isEnabled = false
        XCTAssertNil(loupe.currentSample)
        XCTAssertTrue(loupe.isHidden)
        loupe.isEnabled = true
        loupe.update(at: .zero, in: bounds, frozenImage: red)
        loupe.update(at: .zero, in: bounds, frozenImage: nil)
        XCTAssertNil(loupe.currentSample)
    }

    @MainActor func testAppendHistoryRetainsEveryStepAndIdentity() {
        let vm = ScreenshotEditorViewModel(image: NSImage(size: CGSize(width: 512, height: 512)))
        for i in 0..<1000 { vm.addStepCounter(at: CGPoint(x: i % 500, y: 8)) }
        let ids = vm.annotations.map(\.id)
        let revision = vm.revision
        for i in (1...1000).reversed() {
            vm.undoLastAnnotation()
            XCTAssertEqual(vm.nextStepNumber, i)
        }
        XCTAssertFalse(vm.canUndo)
        XCTAssertNotEqual(vm.revision, revision)
        for _ in 0..<1000 { vm.redoLastAnnotation() }
        XCTAssertEqual(vm.annotations.map(\.id), ids)
        XCTAssertEqual(vm.nextStepNumber, 1001)
        XCTAssertFalse(vm.canRedo)
    }

    @MainActor func testCropReplacementAppendAndBranch() throws {
        let size = CGSize(width: 200, height: 100)
        let full = CGRect(origin: .zero, size: size)
        let image = NSImage(cgImage: try solid(0), size: size)
        let vm = ScreenshotEditorViewModel(image: image, cropInfo: .init(
            fullScreenImage: image, selectionRect: full, displayID: 7, scaleFactor: 1))
        vm.editorCropRect = full
        vm.addStepCounter(at: .init(x: 180, y: 50))
        let first = try XCTUnwrap(vm.annotations.first?.id)
        vm.recrop(newRect: .init(x: 0, y: 0, width: 60, height: 60), oldRect: full)
        XCTAssertTrue(vm.annotations.isEmpty)
        vm.addStepCounter(at: .init(x: 10, y: 10))
        let second = try XCTUnwrap(vm.annotations.first?.id)
        vm.annotations[0] = .line(.init(start: .zero, end: .init(x: 8, y: 8), color: .red, lineWidth: 2))
        XCTAssertEqual(vm.nextStepNumber, 1)
        vm.undoLastAnnotation()
        XCTAssertEqual(vm.annotations.map(\.id), [second])
        vm.undoLastAnnotation()
        vm.undoLastAnnotation()
        XCTAssertEqual(vm.annotations.map(\.id), [first])
        XCTAssertEqual(vm.nextStepNumber, 2)
        vm.redoLastAnnotation()
        vm.redoLastAnnotation()
        XCTAssertEqual(vm.annotations.map(\.id), [second])
        vm.addStepCounter(at: .zero)
        XCTAssertFalse(vm.canRedo)
        XCTAssertEqual(vm.nextStepNumber, 3)
    }

    @MainActor func testZoomPublishesLastScaleOfBurst() async {
        let canvas = ZoomableImageCanvas(frame: .init(x: 0, y: 0, width: 432, height: 232))
        let state = ImageZoomState()
        canvas.zoomState = state
        canvas.setImage(NSImage(size: .init(width: 800, height: 400)), pixelSize: .init(width: 1600, height: 800))
        for _ in 0..<35 { canvas.zoom(by: 1.02) }
        canvas.zoom(by: 1.7)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        XCTAssertEqual(state.percent, Int((canvas.scale * 100).rounded()))
    }

    @MainActor func testWorkflowCaptionTracksTimingAndLanding() {
        XCTAssertEqual(MenuBarContentView.workflowCaption(timing: .liveSelect, landing: .quickAccessCard), "确认时冻结 · 快捷卡片")
        XCTAssertEqual(MenuBarContentView.workflowCaption(timing: .freezeFirst, landing: .directAnnotate), "触发即冻结 · 原地标注")
    }

    @MainActor func testTwoDisplayPairStartsBothAndReturnsOneConsistentSet() async throws {
        let black = try solid(0)
        let red = try solid(1)
        var started: Set<CGDirectDisplayID> = []
        let coordinator = CaptureCoordinator(captureDisplayImage: { id in
            started.insert(id)
            let deadline = ContinuousClock.now + .seconds(2)
            while started.count < 2 {
                if ContinuousClock.now >= deadline || Task.isCancelled { return nil }
                await Task.yield()
            }
            return id == 2001 ? black : red
        })
        let ready = await coordinator.prepareCapture(displayIDs: [2001, 2002])
        XCTAssertTrue(ready)
        XCTAssertEqual(started, [2001, 2002])
        for id in started {
            let image = try XCTUnwrap(coordinator.resolveFullScreenImage(displayID: id).image)
            let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(image.cgImageRepresentation))
            let actual = try XCTUnwrap(rep.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
            XCTAssertEqual(actual.redComponent, id == 2001 ? 0 : 1, accuracy: 0.01)
        }
        coordinator.cancelSelectionMode()
        for id in started { XCTAssertNil(coordinator.resolveFullScreenImage(displayID: id).image) }
    }

    @MainActor func testInvalidDisplaySetsNeverAcquirePartialResults() async throws {
        let frame = try solid(1)
        var calls = 0
        let c = CaptureCoordinator(captureDisplayImage: { _ in calls += 1; return frame })
        let invalid: [[CGDirectDisplayID]] = [[], [0], [3, 3], [1, 0], [1, 2, 1]]
        for ids in invalid {
            let accepted = await c.prepareCapture(displayIDs: ids)
            XCTAssertFalse(accepted)
        }
        XCTAssertEqual(calls, 0)
        let triple = await c.prepareCapture(displayIDs: [101, 102, 103])
        XCTAssertTrue(triple)
        XCTAssertEqual(calls, 3)
        c.cancelSelectionMode()
    }

    @MainActor func testLoupeCacheAcrossDifferentBoundsAndInvalidInput() throws {
        let frame = try solid(1)
        let view = OpticalLoupeView(frame: .zero)
        let rect = CGRect(x: -400, y: -200, width: 800, height: 400)
        view.update(at: CGPoint(x: -200, y: -100), in: rect, frozenImage: frame)
        XCTAssertEqual(view.currentSample?.pixelX, 50)
        XCTAssertEqual(view.currentSample?.pixelY, 25)
        view.update(at: CGPoint(x: -200, y: -100), in: CGRect(x: -400, y: -200, width: 400, height: 200), frozenImage: frame)
        XCTAssertEqual(view.currentSample?.pixelX, 100)
        XCTAssertEqual(view.currentSample?.pixelY, 50)
        view.update(at: CGPoint(x: CGFloat.nan, y: 0), in: rect, frozenImage: frame)
        XCTAssertNil(view.currentSample)
        XCTAssertTrue(view.isHidden)
    }

    @MainActor func testIsolatedDestinationsArePrivate() {
        #if SNAPX_ISOLATED_TESTS
        XCTAssertFalse(PasteboardHelper.permitsWrite(to: .general))
        #endif
        XCTAssertNotEqual(AppResources.clipboard.name, .general)
        XCTAssertTrue(PasteboardHelper.permitsWrite(to: AppResources.clipboard.name))
    }

    @MainActor func testReadBeforePendingDrawUsesLatestFrameAndCoordinates() throws {
        let lens = OpticalLoupeView(frame: .zero)
        let black = try solid(0)
        let red = try solid(1)
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
        lens.update(at: .zero, in: bounds, frozenImage: black)
        XCTAssertEqual(lens.currentSample?.hexString, "#000000")
        for x in 1...190 {
            lens.update(at: .init(x: x, y: 31), in: bounds, frozenImage: black)
        }
        lens.update(at: .init(x: 190, y: 31), in: bounds, frozenImage: red)
        let now = try XCTUnwrap(lens.currentSample)
        XCTAssertEqual(now.hexString, "#FF0000")
        XCTAssertEqual(now.pixelX, 190)
        XCTAssertEqual(now.pixelY, 31)
        XCTAssertGreaterThan(now.p3R, 0.9)
        lens.update(at: .zero, in: bounds, frozenImage: black)
        lens.clearSample()
        XCTAssertNil(lens.currentSample)
    }
}
