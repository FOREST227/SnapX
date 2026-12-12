import AppKit
import XCTest
@testable import SnapX

final class BoundaryTests: XCTestCase {
    private func frame() throws -> CGImage {
        let c = try XCTUnwrap(CGContext(data: nil, width: 128, height: 96, bitsPerComponent: 8,
            bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(red: 0.8, green: 0.1, blue: 0.5, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: 128, height: 96))
        return try XCTUnwrap(c.makeImage())
    }

    @MainActor func testIsolationAndNoImplicitWrites() throws {
        #if SNAPX_ISOLATED_TESTS
        XCTAssertNil(ScreenshotHistory.defaultStorageDirectory())
        #endif
        XCTAssertNil(AppResources.downloads)
        let h = ScreenshotHistory.sessionOnly()
        h.setDiskPersistenceEnabled(true)
        XCTAssertFalse(h.isDiskPersistenceEnabled)
        h.clear()
        XCTAssertTrue(h.items.isEmpty)
        let privateBoard = NSPasteboard.withUniqueName()
        defer { privateBoard.releaseGlobally() }
        XCTAssertTrue(PasteboardHelper.copyText("fixture", to: privateBoard))
        XCTAssertEqual(privateBoard.string(forType: .string), "fixture")
    }

    @MainActor func testRedactionNeverFallsBack() throws {
        let image = NSImage(cgImage: try frame(), size: .init(width: 128, height: 96))
        let mask = ScreenshotEditorAnnotation.mosaic(.init(points: [.init(x: 24, y: 25)], brushSize: 18))
        XCTAssertThrowsError(try ScreenshotEditorRenderer.render(image: image, annotations: [mask], pixelate: { _ in nil }))
        XCTAssertTrue(try ScreenshotEditorRenderer.render(image: image, annotations: []) === image)
        XCTAssertFalse(try ScreenshotEditorRenderer.render(image: image, annotations: [mask]) === image)
    }

    @MainActor func testReopeningDoesNotPublishPrivateCapture() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SnapXHistoryPersistenceTest-" + UUID().uuidString)
        let store = ScreenshotHistory(storageDirectory: directory, isPersistenceEnabled: true)
        let image = NSImage(cgImage: try frame(), size: .init(width: 128, height: 96))
        store.add(image)
        store.setDiskPersistenceEnabled(false)
        await store.waitForPersistence()
        let hidden = store.add(image)
        store.setDiskPersistenceEnabled(true)
        let visible = store.add(image)
        await store.waitForPersistence()
        let again = ScreenshotHistory(storageDirectory: directory, isPersistenceEnabled: true)
        XCTAssertEqual(again.items.map(\.id), [visible])
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(hidden.uuidString + ".png").path))
        store.clear()
        await store.waitForPersistence()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    @MainActor func testMosaicReturnsOnCropExpansionAndUndo() throws {
        let size = CGSize(width: 128, height: 96)
        let full = CGRect(origin: .zero, size: size)
        let image = NSImage(cgImage: try frame(), size: size)
        let model = ScreenshotEditorViewModel(image: image, cropInfo: ScreenshotEditorCropInfo(
            fullScreenImage: image, selectionRect: full, displayID: 123, scaleFactor: 1))
        model.addMosaic(points: [CGPoint(x: 100, y: 50)])
        let small = CGRect(x: 0, y: 0, width: 32, height: 32)
        model.recrop(newRect: small, oldRect: full)
        XCTAssertTrue(model.annotations.isEmpty)
        model.recrop(newRect: full, oldRect: small)
        XCTAssertEqual(model.annotations.count, 1)
        model.undoLastAnnotation()
        XCTAssertTrue(model.annotations.isEmpty)
        model.redoLastAnnotation()
        XCTAssertEqual(model.annotations.count, 1)
    }

    @MainActor func testCaptureCancellationCannotPublishLateFrame() async throws {
        let f = try frame()
        let (events, sink) = AsyncStream<Bool>.makeStream()
        let coordinator = CaptureCoordinator(captureDisplayImage: { _ in
            sink.yield(true)
            try? await Task.sleep(for: .seconds(5))
            return f
        })
        let pending = Task { await coordinator.prepareCapture(displayIDs: [123]) }
        var iterator = events.makeAsyncIterator()
        _ = await iterator.next()
        pending.cancel()
        coordinator.cancelSelectionMode()
        let accepted = await pending.value
        XCTAssertFalse(accepted)
        XCTAssertNil(coordinator.resolveFullScreenImage(displayID: 123).image)
        sink.finish()
    }
    @MainActor func testOpaqueMaskDominatesPixelationAndNeedsNoFilter() throws {
        let source = NSImage(cgImage: try frame(), size: CGSize(width: 128, height: 96))
        let points = [CGPoint(x: 64, y: 48)]
        let solid = ScreenshotEditorAnnotation.mosaic(.init(solid: true, points: points, brushSize: 20))
        let blur = ScreenshotEditorAnnotation.mosaic(.init(points: points, brushSize: 20))
        let single = try ScreenshotEditorRenderer.render(image: source, annotations: [solid], pixelate: { _ in nil })
        let overlap = try ScreenshotEditorRenderer.render(image: source, annotations: [solid, blur])
        for result in [single, overlap] {
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(result.cgImageRepresentation))
            let covered = try XCTUnwrap(bitmap.colorAt(x: 64, y: 48)?.usingColorSpace(.sRGB))
            XCTAssertLessThan(covered.redComponent, 0.01)
            XCTAssertEqual(covered.alphaComponent, 1, accuracy: 0.01)
            XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: 5, y: 5)?.usingColorSpace(.sRGB)).redComponent, 0.5)
        }
    }

    @MainActor func testEvictionRemovalAndReplaceAreNotResurrected() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("SnapXHistoryPersistenceTest-" + UUID().uuidString)
        let store = ScreenshotHistory(storageDirectory: directory, isPersistenceEnabled: true)
        let image = NSImage(cgImage: try frame(), size: .init(width: 128, height: 96))
        let first = store.add(image)
        _ = store.replaceOrAdd(id: first, with: image)
        let last = try XCTUnwrap(store.items.first)
        store.remove(last)
        for _ in 0..<52 { store.add(image) }
        await store.waitForPersistence()
        let again = ScreenshotHistory(storageDirectory: directory, isPersistenceEnabled: true)
        XCTAssertEqual(again.items.count, 50)
        XCTAssertEqual(again.items.map(\.id), store.items.map(\.id))
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(files.filter { $0.hasSuffix(".png") }.count, 50)
        store.clear()
        await store.waitForPersistence()
    }
}
