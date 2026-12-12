import AppKit
import CoreGraphics
import CoreText

struct SampledPixelColor: Equatable {
    let r: UInt8
    let g: UInt8
    let b: UInt8
    let p3R: Double
    let p3G: Double
    let p3B: Double
    let pixelX: Int
    let pixelY: Int

    var hexString: String {
        String(format: "#%02X%02X%02X", r, g, b)
    }

    var displayP3CSSString: String {
        String(format: "color(display-p3 %.3f %.3f %.3f)", p3R, p3G, p3B)
    }

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(r) / 255.0, green: CGFloat(g) / 255.0, blue: CGFloat(b) / 255.0, alpha: 1.0)
    }
}

/// High-performance 7x7 odd-grid optical pixel loupe with 40pt edge-flip hysteresis and zero CABackdropLayer cost.
final class OpticalLoupeView: NSView {
    static let gridCount = 7
    private static let lensDiameter: CGFloat = 112
    private static let readoutWidth: CGFloat = 162
    private static let readoutHeight: CGFloat = 46
    private static let viewSize = CGSize(width: 164, height: 168)

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isEnabled: Bool = true {
        didSet {
            if !isEnabled { clearSample() }
        }
    }

    // Pointer events can outnumber screen refreshes. Resolve only the last
    // requested pixel at draw time or immediately when C / Shift-C reads it.
    private var requestedPixel: (x: Int, y: Int)?
    private var resolvedSample: SampledPixelColor?
    var currentSample: SampledPixelColor? {
        if let resolvedSample { return resolvedSample }
        guard let sampledFrame, let requestedPixel else { return nil }
        let value = sampleNeighborhood(from: sampledFrame, centerPX: requestedPixel.x, centerPY: requestedPixel.y)
        resolvedSample = value
        return value
    }

    // CGImage is immutable. Hold only the current frame; invalidate explicitly
    // so a later image at the same pointer coordinates cannot reuse its sample.
    private var sampledFrame: CGImage?

    func clearSample() {
        sampledFrame = nil
        requestedPixel = nil
        resolvedSample = nil
        if !isHidden { isHidden = true }
    }

    private let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private let p3Space = CGColorSpace(name: CGColorSpace.displayP3)
    private var srgbContext: CGContext?
    private var p3Context: CGContext?

    private static let domeSheen = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            NSColor.white.withAlphaComponent(0.32).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor
        ] as CFArray,
        locations: [0.0, 1.0]
    )

    private static let rimGrad = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
        colors: [
            NSColor.white.withAlphaComponent(0.92).cgColor,
            NSColor(srgbRed: 103.0 / 255, green: 212.0 / 255, blue: 255.0 / 255, alpha: 0.55).cgColor,
            NSColor.white.withAlphaComponent(0.56).cgColor
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )

    private static let hexFont = ReadoutFont(.monospacedSystemFont(ofSize: 11.5, weight: .bold))
    private static let badgeFont = ReadoutFont(.monospacedSystemFont(ofSize: 9, weight: .semibold))
    private static let coordinateFont = ReadoutFont(.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium))

    // Edge-flip hysteresis state (prevents boundary oscillation)
    private var flippedLeft = false
    private var flippedAbove = false

    override init(frame frameRect: NSRect) {
        super.init(frame: CGRect(origin: frameRect.origin, size: Self.viewSize))
        wantsLayer = true
        isHidden = true

        // Both contexts outlive init; let Core Graphics own their backing stores.
        srgbContext = CGContext(
            data: nil,
            width: Self.gridCount,
            height: Self.gridCount,
            bitsPerComponent: 8,
            bytesPerRow: Self.gridCount * 4,
            space: srgbSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )
        srgbContext?.interpolationQuality = .none

        if let p3Space {
            p3Context = CGContext(
                data: nil,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: p3Space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
            p3Context?.interpolationQuality = .none
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func resetHysteresis() {
        flippedLeft = false
        flippedAbove = false
    }

    /// Returns true when the content is invalidated. Moving the lens alone does not redraw it.
    @discardableResult
    func update(at point: CGPoint, in containerBounds: CGRect, frozenImage: CGImage?) -> Bool {
        guard isEnabled, srgbContext != nil, let frozenImage, containerBounds.width > 0, containerBounds.height > 0,
              point.x.isFinite, point.y.isFinite else {
            clearSample()
            return false
        }

        let scaleX = CGFloat(frozenImage.width) / containerBounds.width
        let scaleY = CGFloat(frozenImage.height) / containerBounds.height
        let x = (point.x - containerBounds.minX) * scaleX
        let y = (point.y - containerBounds.minY) * scaleY
        guard x.isFinite, y.isFinite else { clearSample(); return false }
        let centerPX = Int(min(max(x, 0), CGFloat(frozenImage.width - 1)))
        let centerPY = Int(min(max(y, 0), CGFloat(frozenImage.height - 1)))

        let changed = sampledFrame !== frozenImage || requestedPixel?.x != centerPX || requestedPixel?.y != centerPY
        if changed {
            sampledFrame = frozenImage
            requestedPixel = (centerPX, centerPY)
            resolvedSample = nil
        }

        // 40pt dead-zone hysteresis on both axes
        let rightSpace = containerBounds.maxX - point.x
        if !flippedLeft && rightSpace < Self.viewSize.width + 32 {
            flippedLeft = true
        } else if flippedLeft && rightSpace > Self.viewSize.width + 72 {
            flippedLeft = false
        }

        let bottomSpace = containerBounds.maxY - point.y
        if !flippedAbove && bottomSpace < Self.viewSize.height + 32 {
            flippedAbove = true
        } else if flippedAbove && bottomSpace > Self.viewSize.height + 72 {
            flippedAbove = false
        }

        let offsetX: CGFloat = flippedLeft ? -(Self.viewSize.width + 18) : 22
        let offsetY: CGFloat = flippedAbove ? -(Self.viewSize.height + 18) : 22
        let origin = CGPoint(
            x: min(max(point.x + offsetX, containerBounds.minX + 8), max(containerBounds.minX + 8, containerBounds.maxX - Self.viewSize.width - 8)),
            y: min(max(point.y + offsetY, containerBounds.minY + 8), max(containerBounds.minY + 8, containerBounds.maxY - Self.viewSize.height - 8))
        )

        if frame.origin != origin {
            frame.origin = origin
        }
        let newlyVisible = isHidden
        if newlyVisible { isHidden = false }
        guard changed || newlyVisible else { return false }
        needsDisplay = true
        return true
    }

    private func sampleNeighborhood(from image: CGImage, centerPX: Int, centerPY: Int) -> SampledPixelColor? {
        guard let srgbContext, let gridBytes = srgbContext.data?.assumingMemoryBound(to: UInt8.self) else {
            return nil
        }
        let half = Self.gridCount / 2 // 3
        let cropX = centerPX - half
        let cropY = centerPY - half

        srgbContext.setFillColor(red: 0.06, green: 0.09, blue: 0.13, alpha: 1)
        srgbContext.fill(CGRect(x: 0, y: 0, width: Self.gridCount, height: Self.gridCount))

        let validMinX = max(0, cropX)
        let validMinY = max(0, cropY)
        let validMaxX = min(image.width, cropX + Self.gridCount)
        let validMaxY = min(image.height, cropY + Self.gridCount)
        if validMaxX > validMinX, validMaxY > validMinY,
           let sub = image.cropping(to: CGRect(x: validMinX, y: validMinY, width: validMaxX - validMinX, height: validMaxY - validMinY)) {
            let dstX = validMinX - cropX
            let dstY = Self.gridCount - (validMinY - cropY) - (validMaxY - validMinY)
            srgbContext.draw(sub, in: CGRect(x: dstX, y: dstY, width: validMaxX - validMinX, height: validMaxY - validMinY))
        }

        let centerOffset = half * srgbContext.bytesPerRow + half * 4
        let r = gridBytes[centerOffset]
        let g = gridBytes[centerOffset + 1]
        let b = gridBytes[centerOffset + 2]

        var p3R = Double(r) / 255.0
        var p3G = Double(g) / 255.0
        var p3B = Double(b) / 255.0
        if let p3Context,
           let p3PixelBytes = p3Context.data?.assumingMemoryBound(to: UInt8.self),
           let centerSub = image.cropping(to: CGRect(x: centerPX, y: centerPY, width: 1, height: 1)) {
            p3Context.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
            p3Context.draw(centerSub, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            p3R = Double(p3PixelBytes[0]) / 255.0
            p3G = Double(p3PixelBytes[1]) / 255.0
            p3B = Double(p3PixelBytes[2]) / 255.0
        }

        return SampledPixelColor(
            r: r, g: g, b: b,
            p3R: p3R, p3G: p3G, p3B: p3B,
            pixelX: centerPX, pixelY: centerPY
        )
    }

    // Only fixed, non-user pixels are cached. Build at most one rim per
    // integer backing scale. Draw vectors directly for transformed contexts.
    private static var rimImages: [Int: CGImage] = [:]

    private func drawRim(in ctx: CGContext, lens: CGRect) {
        let transform = ctx.ctm
        let scale = abs(transform.a)
        guard (scale == 1 || scale == 2), scale == abs(transform.d),
              transform.b == 0, transform.c == 0 else {
            Self.paintRim(in: ctx, lensRect: lens)
            return
        }
        let box = lens.insetBy(dx: -4, dy: -4)
        let key = Int(scale)
        if Self.rimImages[key] == nil,
           let surface = CGContext(data: nil, width: Int(box.width) * key, height: Int(box.height) * key,
                                   bitsPerComponent: 8, bytesPerRow: 0, space: srgbSpace,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            surface.scaleBy(x: scale, y: scale)
            Self.paintRim(in: surface, lensRect: CGRect(origin: CGPoint(x: 4, y: 4), size: lens.size))
            Self.rimImages[key] = surface.makeImage()
        }
        if let image = Self.rimImages[key] {
            ctx.draw(image, in: box)
        } else {
            Self.paintRim(in: ctx, lensRect: lens)
        }
    }

    private static func paintRim(in ctx: CGContext, lensRect: CGRect) {
        // Liquid-glass diagonal specular bezel
        ctx.setStrokeColor(NSColor(srgbRed: 8.0 / 255, green: 16.0 / 255, blue: 28.0 / 255, alpha: 0.72).cgColor)
        ctx.setLineWidth(4.2)
        ctx.strokeEllipse(in: lensRect.insetBy(dx: -1.4, dy: -1.4))

        ctx.saveGState()
        ctx.addEllipse(in: lensRect)
        ctx.setLineWidth(2.0)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        if let rimGrad = Self.rimGrad {
            ctx.drawLinearGradient(
                rimGrad,
                start: CGPoint(x: lensRect.minX, y: lensRect.minY),
                end: CGPoint(x: lensRect.maxX, y: lensRect.maxY),
                options: []
            )
        }
        ctx.restoreGState()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let sample = currentSample,
              let srgbContext, let gridBytes = srgbContext.data?.assumingMemoryBound(to: UInt8.self) else { return }

        let lensRect = CGRect(
            x: (bounds.width - Self.lensDiameter) / 2,
            y: 3,
            width: Self.lensDiameter,
            height: Self.lensDiameter
        )

        // 1. Circular 7x7 Pixel Grid
        ctx.saveGState()
        ctx.addEllipse(in: lensRect)
        ctx.clip()

        let cellSize = Self.lensDiameter / CGFloat(Self.gridCount)
        let stride = srgbContext.bytesPerRow
        ctx.setFillColorSpace(srgbSpace)
        var rgba: [CGFloat] = [0, 0, 0, 1]
        for row in 0..<Self.gridCount {
            let bufferRow = (Self.gridCount - 1) - row
            for col in 0..<Self.gridCount {
                let idx = bufferRow * stride + col * 4
                rgba[0] = CGFloat(gridBytes[idx]) / 255
                rgba[1] = CGFloat(gridBytes[idx + 1]) / 255
                rgba[2] = CGFloat(gridBytes[idx + 2]) / 255
                ctx.setFillColor(rgba)
                let cellRect = CGRect(
                    x: lensRect.minX + CGFloat(col) * cellSize,
                    y: lensRect.minY + CGFloat(row) * cellSize,
                    width: ceil(cellSize),
                    height: ceil(cellSize)
                )
                ctx.fill(cellRect)
            }
        }

        // Crisp 7x7 grid lines
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
        ctx.setLineWidth(0.6)
        for i in 1..<Self.gridCount {
            let p = CGFloat(i) * cellSize
            ctx.move(to: CGPoint(x: lensRect.minX + p, y: lensRect.minY))
            ctx.addLine(to: CGPoint(x: lensRect.minX + p, y: lensRect.maxY))
            ctx.move(to: CGPoint(x: lensRect.minX, y: lensRect.minY + p))
            ctx.addLine(to: CGPoint(x: lensRect.maxX, y: lensRect.minY + p))
        }
        ctx.strokePath()

        // Center pixel reticle (exact cell [3,3])
        let centerRect = CGRect(
            x: lensRect.minX + 3 * cellSize,
            y: lensRect.minY + 3 * cellSize,
            width: cellSize,
            height: cellSize
        )
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.75).cgColor)
        ctx.setLineWidth(2.6)
        ctx.stroke(centerRect.insetBy(dx: -0.8, dy: -0.8))
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.7)
        ctx.stroke(centerRect)

        // Subtle convex lens meniscus reflection at top 24% of dome (well clear of center pixel [3,3])
        if let domeSheen = Self.domeSheen {
            ctx.drawLinearGradient(
                domeSheen,
                start: CGPoint(x: lensRect.midX, y: lensRect.minY),
                end: CGPoint(x: lensRect.midX, y: lensRect.minY + lensRect.height * 0.26),
                options: []
            )
        }
        ctx.restoreGState()

        drawRim(in: ctx, lens: lensRect)

        // 2. Smoked-Crystal Readout Capsule with Specular Rim
        let pillRect = CGRect(
            x: (bounds.width - Self.readoutWidth) / 2,
            y: lensRect.maxY + 6,
            width: Self.readoutWidth,
            height: Self.readoutHeight
        )
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: 12, cornerHeight: 12, transform: nil)
        ctx.setFillColor(AppPanelStyle.hudSolidNSColor.cgColor)
        ctx.addPath(pillPath)
        ctx.fillPath()
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.38).cgColor)
        ctx.setLineWidth(1.1)
        ctx.addPath(pillPath)
        ctx.strokePath()

        // Swatch dot + #HEX + [sRGB] badge pill
        let dotRect = CGRect(x: pillRect.minX + 12, y: pillRect.minY + 8, width: 10, height: 10)
        ctx.setFillColor(sample.nsColor.cgColor)
        ctx.fillEllipse(in: dotRect)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.80).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: dotRect)

        Self.hexFont.draw(sample.hexString, at: CGPoint(x: dotRect.maxX + 6, y: pillRect.minY + 5),
                          color: .white, in: ctx)

        // [sRGB] small badge pill on top-right
        let badgeRect = CGRect(x: pillRect.maxX - 44, y: pillRect.minY + 6, width: 34, height: 15)
        let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 4, cornerHeight: 4, transform: nil)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.12).cgColor)
        ctx.addPath(badgePath)
        ctx.fillPath()
        Self.badgeFont.draw("sRGB", at: CGPoint(x: badgeRect.minX + 5, y: badgeRect.minY + 1.5),
                            color: NSColor(white: 0.85, alpha: 1), in: ctx)

        // Bottom coordinate + P3 shortcut row
        Self.coordinateFont.draw("X:\(sample.pixelX)  Y:\(sample.pixelY) · ⇧C 切 P3",
                                 at: CGPoint(x: pillRect.minX + 12, y: pillRect.minY + 25),
                                 color: NSColor(white: 0.76, alpha: 1), in: ctx)
    }
}

// The HUD contains only single-code-unit symbols. Draw their glyphs directly to avoid
// rebuilding AppKit attributed-string font dictionaries on every mouse movement.
@MainActor
private final class ReadoutFont {
    private typealias Glyph = (font: CTFont, id: CGGlyph, advance: CGFloat)
    private let font: NSFont
    private var cache: [UniChar: Glyph] = [:]

    init(_ font: NSFont) {
        self.font = font
    }

    private func glyph(for unit: UniChar) -> Glyph {
        if let cached = cache[unit] { return cached }
        var character = unit
        var id: CGGlyph = 0
        var face = font as CTFont
        if !CTFontGetGlyphsForCharacters(face, &character, &id, 1) {
            // Resolve the shortcut symbol and Chinese label using the system cascade.
            let symbol = NSString(characters: &character, length: 1)
            face = CTFontCreateForString(face, symbol, CFRange(location: 0, length: 1))
            CTFontGetGlyphsForCharacters(face, &character, &id, 1)
        }
        let advance = CTFontGetAdvancesForGlyphs(face, .horizontal, &id, nil, 1)
        let glyph = Glyph(face, id, CGFloat(advance))
        cache[unit] = glyph
        return glyph
    }

    func draw(_ text: String, at origin: CGPoint, color: NSColor, in ctx: CGContext) {
        ctx.saveGState()
        let previousMatrix = ctx.textMatrix
        defer {
            ctx.restoreGState()
            ctx.textMatrix = previousMatrix
        }
        ctx.translateBy(x: origin.x, y: origin.y + ceil(font.ascender))
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        ctx.setFillColor(color.cgColor)
        // Draw one batch per font run, preserving fallback glyphs and advances.
        var ids: [CGGlyph] = []
        var positions: [CGPoint] = []
        ids.reserveCapacity(text.utf16.count)
        positions.reserveCapacity(text.utf16.count)
        var face = font as CTFont
        var x: CGFloat = 0
        for unit in text.utf16 {
            let glyph = glyph(for: unit)
            if face !== glyph.font {
                if !ids.isEmpty { CTFontDrawGlyphs(face, ids, positions, ids.count, ctx) }
                ids.removeAll(keepingCapacity: true)
                positions.removeAll(keepingCapacity: true)
                face = glyph.font
            }
            ids.append(glyph.id)
            positions.append(CGPoint(x: x, y: 0))
            x += glyph.advance
        }
        if !ids.isEmpty { CTFontDrawGlyphs(face, ids, positions, ids.count, ctx) }
    }
}
