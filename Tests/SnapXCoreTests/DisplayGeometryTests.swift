import XCTest
import CoreGraphics
import SnapXCore

final class DisplayGeometryTests: XCTestCase {
    func testLargestOverlapWorksWithNegativeOriginsAndReorderedScreens() {
        let a = (id: UInt32(9), frame: CGRect(x: -800, y: -600, width: 800, height: 600))
        let b = (id: UInt32(3), frame: CGRect(x: 0, y: -600, width: 800, height: 600))
        for arrangement in [[a,b],[b,a]] {
            func chosen(_ x: CGFloat) -> UInt32? {
                ImageGeometry.preferredDisplay(for: CGRect(x: x, y: -190, width: 200, height: 100), among: arrangement)
            }
            XCTAssertEqual(chosen(-180), 9)
            XCTAssertEqual(chosen(-20), 3)
            XCTAssertEqual(chosen(-100), 3, "Equal splits resolve by stable display ID")
            XCTAssertNil(chosen(900))
        }
    }

    func testSameLogicalCropOnOneAndTwoX() {
        let selection = CGRect(x: 0.25, y: 7.25, width: 18, height: 10)
        let size = CGSize(width: 800, height: 600)
        XCTAssertEqual(ImageGeometry.pixels(selection, points: size, bitmap: size),
                       CGRect(x: 0, y: 7, width: 19, height: 11))
        XCTAssertEqual(ImageGeometry.pixels(selection, points: size, bitmap: .init(width: 1600, height: 1200)),
                       CGRect(x: 0, y: 14, width: 37, height: 21))
    }
}
