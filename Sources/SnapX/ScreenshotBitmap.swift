import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension NSImage {
    /// Outward pixel rounding can give a crop a non-integral scale. Preserve those boundary pixels
    /// explicitly instead of letting AppKit infer a uniform representation scale from the point size.
    static func screenshotCrop(_ bitmap: CGImage, pointSize: CGSize) -> NSImage {
        let image = NSImage(cgImage: bitmap, size: pointSize)
        if image.screenshotPixelSize == CGSize(width: bitmap.width, height: bitmap.height) { return image }
        let representation = NSBitmapImageRep(cgImage: bitmap)
        representation.size = pointSize
        let exact = NSImage(size: pointSize)
        exact.addRepresentation(representation)
        return exact
    }

    /// Screenshots carry their pixel dimensions on their bitmap representation, independent of point size.
    var screenshotPixelSize: CGSize {
        guard let rep = representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return size }
        return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
    }
}

extension CGImage {
    nonisolated func pngData() -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, self, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }
}

extension NSImage {
    var cgImageRepresentation: CGImage? {
        var proposedRect = CGRect(origin: .zero, size: size)
        if let cgImage = cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) {
            return cgImage
        }

        guard !representations.isEmpty,
              let tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffRepresentation) else {
            return nil
        }

        return bitmap.cgImage
    }

    var pngRepresentation: Data? {
        if let cgImage = cgImageRepresentation, let data = cgImage.pngData() {
            return data
        }

        guard !representations.isEmpty,
              let tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffRepresentation) else {
            return nil
        }

        return bitmap.representation(using: .png, properties: [:])
    }
}
