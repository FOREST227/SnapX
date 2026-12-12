import XCTest
@testable import SnapXCore
final class SessionTests: XCTestCase {
    func testOnlyCurrentCanConfirm() {
        var s = CaptureSession()
        let id = s.start()!
        XCTAssertNil(s.start())
        XCTAssertFalse(s.confirm(id))
        s.end()
        let next = s.start()!
        XCTAssertFalse(s.select(id))
        XCTAssertTrue(s.select(next))
        XCTAssertTrue(s.confirm(next))
        XCTAssertFalse(s.confirm(next))
    }
}

import CoreGraphics

final class PolicyTests: XCTestCase {
    func testOcROutOfOrderExternalCopyAndDuplicates() {
        var c = CopyIntent()
        let a = c.begin(changeCount: 8)
        let b = c.begin(changeCount: 8)
        XCTAssertEqual(c.finish(b, changeCount: 8), .mayWrite)
        XCTAssertEqual(c.finish(a, changeCount: 9), .discard)
        XCTAssertEqual(c.finish(b, changeCount: 9), .discard)
        let next = c.begin(changeCount: 9)
        XCTAssertEqual(c.finish(next, changeCount: 10), .manualOnly)
        let cancelled = c.begin(changeCount: 11)
        c.invalidate()
        XCTAssertEqual(c.finish(cancelled, changeCount: 11), .discard)
    }

    func testFitAndTranslatePreserveAspectAndSize() {
        let viewport = CGRect(x: -300, y: 10, width: 200, height: 200)
        XCTAssertEqual(ImageGeometry.fit(CGSize(width: 400, height: 200), in: viewport),
                       CGRect(x: -300, y: 60, width: 200, height: 100))
        let box = CGRect(x: 100, y: 80, width: 100, height: 100)
        let screen = CGRect(x: 0, y: 0, width: 500, height: 400)
        XCTAssertEqual(ImageGeometry.translate(box, delta: CGSize(width: 80, height: 0), within: screen),
                       CGRect(x: 180, y: 80, width: 100, height: 100))
        XCTAssertEqual(ImageGeometry.translate(box, delta: CGSize(width: -800, height: 900), within: screen),
                       CGRect(x: 0, y: 300, width: 100, height: 100))
    }

    func testIndependentAxesClampAndRoundOut() {
        let logical = CGSize(width: 100, height: 100)
        let pixels = CGSize(width: 200, height: 150)
        XCTAssertEqual(ImageGeometry.pixels(CGRect(x: -0.5, y: 0.5, width: 2.6, height: 1),
                                             points: logical, bitmap: pixels),
                       CGRect(x: 0, y: 0, width: 5, height: 3))
        XCTAssertNil(ImageGeometry.pixels(.zero, points: logical, bitmap: pixels))
    }

    @MainActor func testTimeoutAndLateReply() async {
        let value: Int? = await firstReply(timeout: .milliseconds(10)) { _ in }
        XCTAssertNil(value)
        let first: Int? = await firstReply { reply in reply(3); reply(7) }
        XCTAssertEqual(first, 3)
        let task = Task { await firstReply(timeout: .seconds(20)) { (_: @escaping @Sendable (Int?) -> Void) in } }
        await Task.yield()
        task.cancel()
        let result = await task.value
        XCTAssertNil(result)
    }
}
