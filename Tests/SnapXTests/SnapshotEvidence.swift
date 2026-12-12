import AppKit
import SwiftUI
import XCTest
@testable import SnapX

/// Assert the actual encoded output. Glass-backed parent views can export
/// blank images despite returning a valid bitmap of the expected size.
@MainActor
enum SnapshotEvidence {
    enum Issue: Error { case invalidImage, noVisibleDetail }

    static func verify(_ data: Data, bands: [Range<Double>] = [0..<1]) throws {
        guard let image = NSBitmapImageRep(data: data)?.cgImage else { throw Issue.invalidImage }
        let w = image.width, h = image.height
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard w > 1, h > 1, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format),
              let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { throw Issue.invalidImage }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for band in bands {
            let top = max(0, Int(band.lowerBound * Double(h)))
            let bottom = min(h, Int(band.upperBound * Double(h)))
            guard top < bottom else { throw Issue.invalidImage }
            var detailedRows = 0
            for row in top..<bottom {
                var edges = 0
                for col in 1..<w {
                    let i = row * ctx.bytesPerRow + col * 4
                    // Contrast in alpha matters for white text on clear surfaces.
                    if abs(Int(pixels[i + 3]) - Int(pixels[i - 1])) > 24 ||
                       abs(Int(pixels[i]) - Int(pixels[i - 4])) > 24 ||
                       abs(Int(pixels[i + 1]) - Int(pixels[i - 3])) > 24 ||
                       abs(Int(pixels[i + 2]) - Int(pixels[i - 2])) > 24 {
                        edges += 1
                        if edges >= 8 { break }
                    }
                }
                if edges >= 8 { detailedRows += 1 }
                if detailedRows >= 6 { break }
            }
            guard detailedRows >= 6 else { throw Issue.noVisibleDetail }
        }
    }

    static func write(_ bitmap: NSBitmapImageRep, to url: URL, bands: [Range<Double>] = [0..<1]) throws {
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try verify(png, bands: bands)
        try png.write(to: url, options: .atomic)
    }

    /// This is a foreground content check, not a screenshot of the desktop
    /// or a claim about how the window server composites glass.
    static func menu(_ state: AppState, scheme: ColorScheme, to url: URL) throws {
        let content = MenuBarContentView(appState: state)
            .background(scheme == .dark ? Color(white: 0.12) : Color.white)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage)
        XCTAssertEqual(image.width, Int(AppPanelStyle.menuWidth * 2))
        try write(NSBitmapImageRep(cgImage: image), to: url, bands: [0..<0.23, 0.26..<0.60])
    }
}

final class SnapshotEvidenceTests: XCTestCase {
    @MainActor func testRejectsTransparentAndFlatBitmaps() throws {
        let image = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
            bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for alpha: CGFloat in [0, 1] {
            image.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: alpha)
            image.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(image.makeImage()))
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            XCTAssertThrowsError(try SnapshotEvidence.verify(png))
        }
    }
}
