import AppKit
import CoreGraphics

@main struct Stress {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let count = Int(CommandLine.arguments[1])!
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        func bitmap(_ w: Int, _ h: Int) -> CGContext {
            CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: info)!
        }
        let input = bitmap(2048, 1536)
        let palette: [[Int]] = [[3,105,161],[255,255,255],[0,0,0],[254,220,186],[16,50,84],[118,152,186],[255,0,0],[0,255,0]]
        for (i, color) in palette.enumerated() {
            input.setFillColor(red: CGFloat(color[0])/255, green: CGFloat(color[1])/255, blue: CGFloat(color[2])/255, alpha: 1)
            input.fill(CGRect(x: 256*i, y: 0, width: 256, height: 1536))
        }
        let source = input.makeImage()!
        let bounds = CGRect(x: 0, y: 0, width: 1024, height: 768)
        let probes = [CGPoint.zero, CGPoint(x: 128, y: 767.5), CGPoint(x: 320, y: 392), CGPoint(x: 400, y: 504),
                      CGPoint(x: 512, y: 600), CGPoint(x: 733, y: 300), CGPoint(x: 850, y: 610), CGPoint(x: 1024, y: 768)]
        let expected = ["#0369A1","#FFFFFF","#000000","#FEDCBA","#103254","#7698BA","#FF0000","#00FF00"]
        for scale in [1, 2] {
            let size = OpticalLoupeView.viewSize
            let y = Int(OpticalLoupeView.readoutRect.minY)
            let output = bitmap(Int(size.width) * scale, Int(size.height) * scale)
            output.translateBy(x: 0, y: CGFloat(output.height))
            output.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            let graphic = NSGraphicsContext(cgContext: output, flipped: true)
            let bytes = output.data!.assumingMemoryBound(to: UInt8.self)
            func ink(_ x: Range<Int>, _ y: Range<Int>) -> Int {
                var lit = 0
                for row in (y.lowerBound*scale)..<(y.upperBound*scale) {
                    for col in (x.lowerBound*scale)..<(x.upperBound*scale) {
                        let idx = row*output.bytesPerRow + col*4
                        if bytes[idx] > 90 && bytes[idx+1] > 90 && bytes[idx+2] > 90 { lit += 1 }
                    }
                }
                return lit
            }
            var p3: [String] = []
            var loupe = OpticalLoupeView(frame: .zero)
            var minInk = [Int.max, Int.max, Int.max]
            for i in 0..<count {
                autoreleasepool {
                    if i % 128 == 127 { loupe = OpticalLoupeView(frame: .zero) }
                    let pos = i % probes.count
                    let point = probes[pos]
                    loupe.update(at: point, in: bounds, frozenImage: source)
                    let s = loupe.currentSample!
                    precondition(!loupe.isHidden && s.hexString == expected[pos])
                    precondition(s.pixelX == min(2047,Int(2*point.x)) && s.pixelY == min(1535,Int(2*point.y)))
                    let css = s.displayP3CSSString
                    if i < probes.count { p3.append(css) }
                    precondition(css == p3[pos])
                    if pos == 1 { precondition(s.p3R > 0.99 && s.p3B > 0.99 && s.p3G > 0.99) }
                    if pos == 2 { precondition(s.p3R == 0 && s.p3B == 0 && s.p3G == 0) }
                    output.clear(loupe.bounds)
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = graphic
                    loupe.draw(loupe.bounds)
                    NSGraphicsContext.restoreGraphicsState()
                    if i < 64 || i == count-1 {
                        let readings = [ink(40..<106, (y + 8)..<(y + 26)), ink(115..<148, (y + 11)..<(y + 26)),
                                        ink(14..<150, (y + 33)..<(y + 49))]
                        for j in readings.indices {
                            minInk[j] = min(minInk[j],readings[j])
                            precondition(readings[j] > 5, "missing text: \(readings)")
                        }
                    }
                }
                if i == 7 {
                    let rep = NSBitmapImageRep(cgImage: output.makeImage()!)
                    let png = rep.representation(using: .png, properties: [:])!
                    try png.write(to: URL(fileURLWithPath: "loupe-\(scale)x.png"))
                }
            }
            loupe.update(at: .zero, in: bounds, frozenImage: nil)
            precondition(loupe.isHidden && loupe.currentSample == nil)
            print("scale=\(scale)x draws=\(count) checks=HEX,P3,XY,hidden OK minInk(HEX,badge,coords)=\(minInk)")
            print(p3.joined(separator: "; "))
        }
    }
}
