// Local, synthetic-history checks. Never resolve the process-wide singleton.
import Foundation
import AppKit

struct AppPreferences {
    init() { fatalError("No preferences allowed") }
    var isHistoryDiskPersistenceEnabled: Bool { fatalError() }
}

private final class Gate: @unchecked Sendable {
    let entered = DispatchSemaphore(value: 0)
    let proceed = DispatchSemaphore(value: 0)
    let returned = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var armed = false
    func arm() { lock.withLock { armed = true } }
    func claim() -> Bool {
        lock.withLock { let wasArmed = armed; armed = false; return wasArmed }
    }
}
private let gate = Gate()

extension CGImage {
    nonisolated func pngData() -> Data? {
        let pause = gate.claim()
        if pause {
            gate.entered.signal()
            precondition(gate.proceed.wait(timeout: .now() + 10) == .success)
        }
        let png = actualPNGData()
        if pause { gate.returned.signal() }
        return png
    }
}

@main @MainActor struct Probe {
    static func image(_ seed: UInt32) -> NSImage {
        let n = 512
        var value = seed
        var bytes = [UInt32]()
        bytes.reserveCapacity(n*n)
        for _ in 0..<(n*n) {
            value ^= value << 13
            value ^= value >> 17
            value ^= value << 5
            bytes.append(value | 0xff000000)
        }
        let data = bytes.withUnsafeBytes { Data($0) }
        let pixels = CGImage(width:n, height:n, bitsPerComponent:8, bitsPerPixel:32,
           bytesPerRow:n*4, space:CGColorSpaceCreateDeviceRGB(),
           bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue),
           provider:CGDataProvider(data:data as CFData)!, decode:nil, shouldInterpolate:false, intent:.defaultIntent)!
        return NSImage(cgImage:pixels, size:NSSize(width:n, height:n))
    }
    static func retainedPNG(_ item: HistoryItem) -> Data? {
        Mirror(reflecting:item).descendant("storage", "compressedPNGData") as? Data
    }
    static func paths(_ directory: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath:directory.path)) ?? []
    }
    static func files(_ directory: URL) -> Int {
        paths(directory).filter { $0.hasSuffix(".png") }.count
    }
    static func main() async throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1], isDirectory:true)
        precondition(root.lastPathComponent.hasPrefix("probe."))
        let image1 = image(1)
        func fixture() -> URL {
            FileManager.default.temporaryDirectory.appendingPathComponent("SnapXHistoryPersistenceTest-" + UUID().uuidString)
        }
        precondition(ScreenshotHistory.defaultStorageDirectory() == nil)
        let sentinel = root.appendingPathComponent("sentinel.txt")
        try Data([42]).write(to: sentinel)
        let rejected = ScreenshotHistory(storageDirectory: root, isPersistenceEnabled:true)
        precondition(!rejected.isDiskPersistenceEnabled)
        rejected.clear()
        rejected.flushDiskQueueForTesting()
        precondition(FileManager.default.fileExists(atPath: sentinel.path))
        print("unowned directory refused; sentinel preserved")
        for mode in ["disable", "clear"] {
            let run = fixture()
            let h = ScreenshotHistory(storageDirectory:run, isPersistenceEnabled:true)
            gate.arm()
            let id = h.add(image1)
            precondition(gate.entered.wait(timeout:.now()+10) == .success)
            h.flushDiskQueueForTesting()
            let readback = ScreenshotHistory(storageDirectory:run, isPersistenceEnabled:true)
            print("pending \(mode): manifest=\(paths(run).contains("manifest.json")) png=\(files(run)) reload=\(readback.items.count)")
            if mode == "clear" { h.clear() } else { h.setDiskPersistenceEnabled(false) }
            h.flushDiskQueueForTesting()
            print("after \(mode): directory=\(FileManager.default.fileExists(atPath:run.path))")
            gate.proceed.signal()
            precondition(gate.returned.wait(timeout:.now()+10) == .success)
            for _ in 0..<200 {
                h.flushDiskQueueForTesting()
                if files(run) > 0 { break }
                try await Task.sleep(for:.milliseconds(10))
            }
            precondition(files(run) == 0)
            print("late \(mode): enabled=\(h.isDiskPersistenceEnabled) items=\(h.items.count) originalPNG=\(paths(run).contains(id.uuidString+".png")) manifest=\(paths(run).contains("manifest.json"))")
        }
        let prior = fixture()
        try FileManager.default.createDirectory(at:prior, withIntermediateDirectories:true)
        struct Entry: Codable {
            var id = UUID()
            var date = Date(timeIntervalSinceReferenceDate:0)
            var pointWidth = 512.0
            var pointHeight = 512.0
            var pixelWidth = 512.0
            var pixelHeight = 512.0
            var fileName: String
            init() { fileName = id.uuidString+".png" }
        }
        let entries = [Entry(), Entry(), Entry()]
        for e in entries {
            try image1.cgImageRepresentation!.actualPNGData()!.write(to:prior.appendingPathComponent(e.fileName))
        }
        try JSONEncoder().encode(entries).write(to:prior.appendingPathComponent("manifest.json"))
        let h = ScreenshotHistory(storageDirectory:prior, isPersistenceEnabled:true)
        print("prior: disk=\(files(prior)) items=\(h.items.count) warmFull=\(h.items[0].image.cgImageRepresentation?.width ?? -1) warmThumb=\(h.items[1].thumbnail.cgImageRepresentation?.width ?? -1)")
        h.setDiskPersistenceEnabled(false)
        await h.waitForPersistence()
        precondition(h.items.count == 3 && h.items.allSatisfy { $0.original?.cgImageRepresentation?.width == 512 })
        print("prior off: disk=\(files(prior)) items=\(h.items.count) widths=\(h.items.map { $0.image.cgImageRepresentation?.width ?? -1 }) handles=\(h.items.map { $0.image.representations.count })")
        let privateID = h.add(image1)
        h.flushDiskQueueForTesting()
        print("private added: disk=\(files(prior)) items=\(h.items.count)")
        h.setDiskPersistenceEnabled(true)
        h.flushDiskQueueForTesting()
        let reloaded = ScreenshotHistory(storageDirectory:prior, isPersistenceEnabled:true)
        print("prior on: disk=\(files(prior)) items=\(h.items.count) reloaded=\(reloaded.items.count) privateIDreloaded=\(reloaded.items.contains { $0.id == privateID })")
        precondition(reloaded.items.isEmpty)
        let next = h.add(image1)
        await h.waitForPersistence()
        let verify = ScreenshotHistory(storageDirectory:prior, isPersistenceEnabled:true)
        precondition(verify.items.map(\.id) == [next])
        print("new item after opt-in recovered; session-only IDs absent")
        let budget = fixture()
        let many = ScreenshotHistory(storageDirectory:budget, isPersistenceEnabled:true)
        for seed in 1...8 { many.add(image(UInt32(seed))) }
        for _ in 0..<200 {
            if many.items.allSatisfy({ retainedPNG($0) != nil }) { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        await many.waitForPersistence()
        precondition(files(budget) == 8)
        let retained = many.items.compactMap { retainedPNG($0) }
        print("budget 8x512x512: disk=\(files(budget)) retainedPNG=\(retained.count) bytes=\(retained.reduce(0) { $0 + $1.count })")
    }
}
