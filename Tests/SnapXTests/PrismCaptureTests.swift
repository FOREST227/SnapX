import AppKit
import SwiftUI
import Carbon.HIToolbox
import XCTest
@testable import SnapX

final class PrismCaptureTests: XCTestCase {
    @MainActor
    func testMenuDisclosesOnlyRelevantControlsAndKeepsOneWidth() {
        _ = NSApplication.shared
        let state = AppState()
        defer { state.tearDown() }
        func size(_ pins: Int, granted: Bool, scheme: ColorScheme) -> CGSize {
            state.applyPanelPreviewState(permissionsGranted: granted, pinnedCount: pins)
            let menu = MenuBarContentView(appState: state).environment(\.colorScheme, scheme)
            return NSHostingView(rootView: menu).fittingSize
        }
        for scheme in [ColorScheme.dark, .light] {
            let empty = size(0, granted: true, scheme: scheme)
            let pinned = size(1, granted: true, scheme: scheme)
            let missing = size(0, granted: false, scheme: scheme)
            XCTAssertEqual(empty.width, 338, accuracy: 0.5)
            XCTAssertLessThan(empty.height, 390)
            XCTAssertEqual(pinned.width, empty.width)
            XCTAssertGreaterThan(pinned.height, empty.height)
            XCTAssertEqual(size(49, granted: true, scheme: scheme), pinned)
            XCTAssertGreaterThan(missing.height, empty.height)
            XCTAssertEqual(missing.width, empty.width)
            state.postCaptureLandingMode = .quickAccessCard
            XCTAssertEqual(size(0, granted: true, scheme: scheme), empty)
            state.postCaptureLandingMode = .directAnnotate
        }
    }

    @MainActor
    func testAutoCopyMustBeConfirmedBeforePreferencesChange() {
        var mode = PostCaptureLandingMode.directAnnotate
        var pending = false
        let choice = PostCaptureChoice(
            mode: Binding(get: { mode }, set: { mode = $0 }),
            confirmation: Binding(get: { pending }, set: { pending = $0 })
        )
        choice.selection.wrappedValue = .quickAccessCard
        XCTAssertTrue(pending)
        XCTAssertEqual(choice.selection.wrappedValue, .directAnnotate)
        pending = false // Cancel or dismiss the alert.
        XCTAssertEqual(mode, .directAnnotate)
        choice.selection.wrappedValue = .quickAccessCard
        XCTAssertTrue(pending)
        choice.confirm()
        pending = false
        XCTAssertEqual(mode, .quickAccessCard)
        choice.selection.wrappedValue = .quickAccessCard
        XCTAssertFalse(pending)
        choice.selection.wrappedValue = .directAnnotate
        XCTAssertEqual(mode, .directAnnotate)
        XCTAssertFalse(pending)
    }

    @MainActor
    func testSamplerDoesNotStealModifiedCopyCommands() {
        let c = UInt16(kVK_ANSI_C)
        XCTAssertTrue(SelectionOverlayCanvasView.isSampleKey(c, modifiers: []))
        XCTAssertTrue(SelectionOverlayCanvasView.isSampleKey(c, modifiers: .shift))
        for flags: NSEvent.ModifierFlags in [.command, .option, .control, [.command, .shift], .function] {
            XCTAssertFalse(SelectionOverlayCanvasView.isSampleKey(c, modifiers: flags))
        }
        XCTAssertFalse(SelectionOverlayCanvasView.isSampleKey(UInt16(kVK_ANSI_V), modifiers: []))
    }

    @MainActor
    func testMenuLimitsHeightOnShortDisplays() {
        _ = NSApplication.shared
        let state = AppState()
        defer { state.tearDown() }
        state.applyPanelPreviewState(permissionsGranted: false, pinnedCount: 5)
        let menu = NSHostingView(rootView: MenuBarContentView(appState: state, maximumHeight: 352))
        XCTAssertEqual(menu.fittingSize.width, 338, accuracy: 0.5)
        XCTAssertEqual(menu.fittingSize.height, 352, accuracy: 0.5)
    }

    func testMotionOptOut() {
        XCTAssertNil(AppMotion.enter(true))
        XCTAssertNil(AppMotion.quick(true))
        XCTAssertNil(AppMotion.exit(true))
        XCTAssertNotNil(AppMotion.enter(false))
    }

    @MainActor
    func testLoupeStaysInViewportAndKeepsBothHysteresisAxesIndependent() {
        let size = OpticalLoupeView.viewSize
        for bounds in [CGRect(x: -1536, y: -184, width: 1440, height: 960),
                       CGRect(x: 0, y: 0, width: 720, height: 440),
                       CGRect(x: 75, y: 30, width: 320, height: 216)] {
            var placement = LoupePlacement()
            for x in stride(from: bounds.minX, through: bounds.maxX, by: 3) {
                for y in stride(from: bounds.minY, through: bounds.maxY, by: 4) {
                    let pointer = CGPoint(x: x, y: y)
                    let frame = placement.frame(at: pointer, size: size, in: bounds)
                    guard bounds.contains(frame), !frame.insetBy(dx: -6, dy: -6).contains(pointer) else {
                        return XCTFail("Invalid lens \(frame) at \(pointer) in \(bounds)")
                    }
                }
            }
        }
        let bounds = CGRect(x: 0, y: 0, width: 1200, height: 900)
        var placement = LoupePlacement()
        func move(_ right: CGFloat, _ bottom: CGFloat) {
            let p = CGPoint(x: bounds.maxX - size.width - 36 - right, y: bounds.maxY - size.height - 36 - bottom)
            _ = placement.origin(at: p, size: size, in: bounds)
        }
        move(-1, -1)
        XCTAssertTrue(placement.left && placement.above)
        move(39, 20)
        XCTAssertTrue(placement.left && placement.above)
        move(41, 39)
        XCTAssertFalse(placement.left)
        XCTAssertTrue(placement.above)
        move(1, 41)
        XCTAssertFalse(placement.left || placement.above)
    }

    @MainActor
    func testMovingCornerPathsMatchTheEditorAndHideOnTinySelections() throws {
        let root = CALayer()
        let brackets = SelectionBrackets()
        brackets.attach(to: root)
        let rims = try XCTUnwrap(root.sublayers as? [CAShapeLayer])
        XCTAssertEqual(rims.count, 4)
        for width: CGFloat in [800, 300, 11, 16, 21, 780] {
            let rect = CGRect(x: width / 8, y: 75, width: width, height: 240)
            brackets.place(in: rect)
            let composite = CGMutablePath()
            for rim in rims {
                XCTAssertEqual(rim.isHidden, width == 11)
                if rim.isHidden { continue }
                let path = try XCTUnwrap(rim.path)
                let stroke = try XCTUnwrap(rim.sublayers?.first as? CAShapeLayer)
                XCTAssertEqual(stroke.path, path)
                let placed = path.boundingBox.offsetBy(dx: rim.position.x, dy: rim.position.y)
                XCTAssertTrue(rect.contains(placed))
                composite.addPath(path, transform: CGAffineTransform(translationX: rim.position.x, y: rim.position.y))
            }
            if let expected = SelectionChromeStyle.brackets(in: rect) {
                XCTAssertEqual(composite.boundingBox, expected.boundingBox)
            } else { XCTAssertTrue(composite.isEmpty) }
        }
        brackets.hide()
        XCTAssertTrue(rims.allSatisfy(\.isHidden))
    }

    func testMeterReportsActualBitmapCropAtFractionalScaleAndClippedEdges() {
        let bounds = CGRect(x: -720, y: -50, width: 720, height: 440)
        let raster = CGSize(width: 1080, height: 660)
        let rect = CGRect(x: -719, y: -49, width: 100, height: 60)
        XCTAssertEqual(SelectionHintLayout.dimensions(rect, in: bounds, bitmap: raster, backingScale: 2),
                       "100 × 60 pt  │  151 × 91 px")
        XCTAssertEqual(SelectionHintLayout.dimensions(bounds, in: bounds, bitmap: nil, backingScale: 2),
                       "720 × 440 pt  │  1440 × 880 px")
        let clipped = CGRect(x: -21, y: 380, width: 28, height: 15)
        XCTAssertEqual(SelectionHintLayout.dimensions(clipped, in: bounds, bitmap: raster, backingScale: 2),
                       "28 × 15 pt  │  32 × 15 px")
    }

    func testGuidancePrefersDisplayEdgeAndNeverCoversSelectionOrLens() throws {
        let screen = CGRect(x: 0, y: 0, width: 1120, height: 660)
        let crop = CGRect(x: 200, y: 76, width: 720, height: 440)
        let meter = CGRect(x: 200, y: 30, width: 280, height: 34)
        let size = CGSize(width: 398, height: 41)
        func place(_ crop: CGRect, _ lens: CGRect?) -> CGPoint? {
            SelectionHintLayout.guidance(size: size, selection: crop, meter: meter, lens: lens, in: screen)
        }
        let preferred = CGRect(origin: try XCTUnwrap(place(crop, nil)), size: size)
        XCTAssertEqual(preferred.midX, screen.midX)
        XCTAssertGreaterThan(preferred.minY, crop.maxY)
        if let shifted = place(crop, preferred) {
            let frame = CGRect(origin: shifted, size: size)
            for blocked in [crop, preferred, meter] { XCTAssertFalse(frame.intersects(blocked)) }
        }
        XCTAssertNil(place(screen, nil))
    }

    @MainActor
    func testLoupeShowsUnmodifiedNeighboringPixelsInScreenOrder() throws {
        _ = NSApplication.shared
        let width = 7
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        var data = [UInt8]()
        for row in 0..<width {
            for col in 0..<width { data.append(contentsOf: [UInt8(20 + row * 35), UInt8(20 + col * 35), 55, 255]) }
        }
        let bitmap = try XCTUnwrap(CGImage(width: width, height: width, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: 4 * width, space: space, bitmapInfo: CGBitmapInfo(rawValue: format),
            provider: XCTUnwrap(CGDataProvider(data: Data(data) as CFData)), decode: nil,
            shouldInterpolate: false, intent: .defaultIntent))
        let lens = OpticalLoupeView(frame: .zero)
        let output = try XCTUnwrap(CGContext(data: nil, width: Int(lens.bounds.width), height: Int(lens.bounds.height),
            bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: format))
        output.translateBy(x: 0, y: lens.bounds.height)
        output.scaleBy(x: 1, y: -1)
        let bytes = try XCTUnwrap(output.data).assumingMemoryBound(to: UInt8.self)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: output, flipped: true)
        let bounds = CGRect(x: 0, y: 0, width: 700, height: 700)
        for (cx, cy) in [(3, 3), (0, 0), (6, 6)] {
            lens.update(at: CGPoint(x: cx * 100 + 50, y: cy * 100 + 50), in: bounds, frozenImage: bitmap)
            lens.draw(lens.bounds)
            for (dx, dy) in [(0, 0), (0, -3), (0, 3), (-2, 0), (2, 0), (0, 1), (0, -1)] {
                guard (0..<7).contains(cx + dx), (0..<7).contains(cy + dy) else { continue }
                let x = Int(OpticalLoupeView.lensRect.midX) + dx * 18
                let y = Int(OpticalLoupeView.lensRect.midY) + dy * 18
                let src = ((cy + dy) * 7 + cx + dx) * 4
                let dst = y * output.bytesPerRow + x * 4
                for channel in 0..<3 {
                    XCTAssertEqual(Int(bytes[dst + channel]), Int(data[src + channel]), accuracy: 1,
                                   "Neighbor (\(dx), \(dy)) at (\(cx), \(cy))")
                }
            }
        }
    }
}
