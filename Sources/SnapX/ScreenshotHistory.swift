import AppKit
import Foundation
import ImageIO

private actor HistoryEncoder {
    static let shared = HistoryEncoder()
    func encode(_ image: CGImage) -> Data? {
        guard !Task.isCancelled else { return nil }
        return image.pngData()
    }
}

struct HistoryItem: Identifiable {
    let id: UUID
    let date: Date
    let pixelSize: CGSize?
    fileprivate let storage: HistoryImageStorage

    @MainActor
    init(
        id: UUID = UUID(),
        image: NSImage,
        date: Date,
        compressInBackground: Bool = false,
        diskFileURL: URL? = nil,
        onPersistPNG: (@MainActor @Sendable (Data?) -> Void)? = nil
    ) {
        self.id = id
        self.date = date
        let storage = HistoryImageStorage(
            id: id,
            image: image,
            compressInBackground: compressInBackground,
            diskFileURL: diskFileURL,
            onPersistPNG: onPersistPNG
        )
        self.storage = storage
        self.pixelSize = storage.pixelSize
    }

    @MainActor
    fileprivate init(persisted: PersistedHistoryEntry, fileURL: URL) {
        self.id = persisted.id
        self.date = persisted.date
        let explicitPixels: CGSize?
        if let pw = persisted.pixelWidth, let ph = persisted.pixelHeight {
            explicitPixels = CGSize(width: pw, height: ph)
        } else {
            explicitPixels = nil
        }
        let storage = HistoryImageStorage(
            id: persisted.id,
            pointSize: NSSize(width: persisted.pointWidth, height: persisted.pointHeight),
            pixelSize: explicitPixels,
            diskFileURL: fileURL
        )
        self.storage = storage
        self.pixelSize = storage.pixelSize
    }

    @MainActor
    var original: NSImage? { storage.original() }

    @MainActor
    var image: NSImage {
        storage.resolvedImage()
    }

    @MainActor
    var thumbnail: NSImage {
        storage.resolvedThumbnail()
    }

    @MainActor
    var pointSize: NSSize {
        storage.pointSize
    }

    @MainActor
    func releaseResources() {
        storage.releaseResources()
    }
}

@MainActor
fileprivate final class HistoryImageStorage {
    private static let decodedCache: NSCache<NSUUID, NSImage> = {
        let cache = NSCache<NSUUID, NSImage>()
        cache.countLimit = 4
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    private static let compressionPixelThreshold = 256 * 256
    private static let maxThumbnailPixelDimension: CGFloat = 380

    private let id: UUID
    let pointSize: NSSize
    let pixelSize: CGSize?
    private let pixelCost: Int
    private let diskFileURL: URL?

    private var liveImage: NSImage?
    private var compressedPNGData: Data?
    private var thumbnailImage: NSImage?
    private var compressionTask: Task<Void, Never>?

    init(
        id: UUID,
        image: NSImage,
        compressInBackground: Bool,
        diskFileURL: URL? = nil,
        onPersistPNG: (@MainActor @Sendable (Data?) -> Void)? = nil
    ) {
        self.id = id
        self.pointSize = image.size
        self.liveImage = image
        self.diskFileURL = diskFileURL

        let cgImage = image.cgImageRepresentation
        if let cgImage {
            self.pixelSize = CGSize(width: cgImage.width, height: cgImage.height)
            self.pixelCost = cgImage.width * cgImage.height * 4
        } else {
            self.pixelSize = nil
            self.pixelCost = 0
        }

        if let cgImage,
           (compressInBackground && cgImage.width * cgImage.height > Self.compressionPixelThreshold) || onPersistPNG != nil {
            startBackgroundCompression(cgImage: cgImage, offloadLiveImage: compressInBackground && cgImage.width * cgImage.height > Self.compressionPixelThreshold, onPersistPNG: onPersistPNG)
        }
    }

    init(id: UUID, pointSize: NSSize, pixelSize: CGSize?, diskFileURL: URL) {
        self.id = id
        self.pointSize = pointSize
        self.pixelSize = pixelSize
        self.pixelCost = Int((pixelSize?.width ?? pointSize.width) * (pixelSize?.height ?? pointSize.height) * 4)
        self.diskFileURL = diskFileURL
    }

    func didCommitPNG() { compressedPNGData = nil }

    func awaitCompression() async { await compressionTask?.value }

    // Preserve complete files only. A thumbnail is never an exportable original.
    func retainForSession(remaining: inout Int) -> Bool {
        if liveImage != nil || compressedPNGData != nil { return true }
        guard let url = diskFileURL,
              let count = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              count <= remaining, let data = loadDiskData(), data.count <= remaining else { return false }
        remaining -= data.count
        compressedPNGData = data
        return true
    }

    func resolvedImage() -> NSImage {
        original() ?? NSImage(size: pointSize)
    }

    func original() -> NSImage? {
        if let liveImage {
            return liveImage
        }
        let key = id as NSUUID
        if let cached = Self.decodedCache.object(forKey: key) {
            return cached
        }
        if let data = compressedPNGData ?? loadDiskData(),
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            let decoded = NSImage(cgImage: cgImage, size: pointSize)
            Self.decodedCache.setObject(decoded, forKey: key, cost: pixelCost)
            return decoded
        }
        return nil
    }

    func resolvedThumbnail() -> NSImage {
        if let thumbnailImage {
            return thumbnailImage
        }
        if let diskFileURL,
           let source = CGImageSourceCreateWithURL(diskFileURL as CFURL, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(Self.maxThumbnailPixelDimension)
            ]
            if let thumbCG = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                let thumb = NSImage(cgImage: thumbCG, size: NSSize(width: CGFloat(thumbCG.width) / 2, height: CGFloat(thumbCG.height) / 2))
                self.thumbnailImage = thumb
                return thumb
            }
        }
        return resolvedImage()
    }

    func currentPNGDataForPersistence() -> Data? {
        if let compressedPNGData { return compressedPNGData }
        if let liveImage, let data = liveImage.pngRepresentation { return data }
        return loadDiskData()
    }

    private func loadDiskData() -> Data? {
        guard let diskFileURL else { return nil }
        return try? Data(contentsOf: diskFileURL)
    }

    func releaseResources() {
        compressionTask?.cancel()
        compressionTask = nil
        Self.decodedCache.removeObject(forKey: id as NSUUID)
    }

    private func startBackgroundCompression(
        cgImage: CGImage,
        offloadLiveImage: Bool,
        onPersistPNG: (@MainActor @Sendable (Data?) -> Void)?
    ) {
        let maxThumb = Self.maxThumbnailPixelDimension
        compressionTask = Task.detached(priority: .utility) { [weak self] in
            guard !Task.isCancelled else { return }
            let thumbCG = Self.makeThumbnailCGImage(from: cgImage, maxPixelDimension: maxThumb)
            guard !Task.isCancelled else { return }
            let pngData = await HistoryEncoder.shared.encode(cgImage)
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard let self, !Task.isCancelled else { return }
                if let thumbCG {
                    let thumbSize = NSSize(width: CGFloat(thumbCG.width) / 2, height: CGFloat(thumbCG.height) / 2)
                    self.thumbnailImage = NSImage(cgImage: thumbCG, size: thumbSize)
                }
                if let pngData {
                    self.compressedPNGData = pngData
                    if offloadLiveImage, let currentImage = self.liveImage {
                        Self.decodedCache.setObject(currentImage, forKey: self.id as NSUUID, cost: self.pixelCost)
                        self.liveImage = nil
                    }
                }
                onPersistPNG?(pngData)
                self.compressionTask = nil
            }
        }
    }

    nonisolated private static func makeThumbnailCGImage(from cgImage: CGImage, maxPixelDimension: CGFloat) -> CGImage? {
        let srcWidth = CGFloat(cgImage.width)
        let srcHeight = CGFloat(cgImage.height)
        let longestSide = max(srcWidth, srcHeight)
        guard longestSide > maxPixelDimension else { return cgImage }

        let scale = maxPixelDimension / longestSide
        let dstWidth = max(1, Int((srcWidth * scale).rounded()))
        let dstHeight = max(1, Int((srcHeight * scale).rounded()))
        let colorSpace = cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()

        guard let context = CGContext(
            data: nil,
            width: dstWidth,
            height: dstHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace.model == .rgb ? colorSpace : CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: dstWidth, height: dstHeight))
        return context.makeImage()
    }
}

@MainActor
final class ScreenshotHistory: ObservableObject {
    static func sessionOnly() -> ScreenshotHistory {
        ScreenshotHistory(storageDirectory: nil, isPersistenceEnabled: false)
    }

    @Published private(set) var items: [HistoryItem] = []

    @Published private(set) var diskError: String?
    @Published private(set) var cleaning = false
    private var generation = UUID()
    private var eligible = Set<UUID>()
    private var committed = Set<UUID>()
    private let maxCount = 50
    private let storageDirectory: URL?
    @Published private(set) var isDiskPersistenceEnabled = false
    @Published private(set) var needsCleanup = false
    private var diskEpoch: UUID?
    private var outstandingReceipts = 0
    private let ioQueue = DispatchQueue(label: "com.wuqicheng.snapboard.history-disk", qos: .utility)

    init(storageDirectory: URL?, isPersistenceEnabled: Bool) {
        let directory = Self.validatedDirectory(storageDirectory)
        self.storageDirectory = directory
        if let directory {
            if isPersistenceEnabled {
                openStore(directory, explicit: false)
            } else if HistoryDisk(root: directory).hasUnfinishedErase() {
                needsCleanup = true
                diskError = "上次清理未完成，请重试清理。"
            }
        }
    }

    private func openStore(_ directory: URL, explicit: Bool) {
        do {
            let (lease, entries) = try HistoryDisk(root: directory).openStore(explicit: explicit)
            let localIDs = Set(items.map(\.id))
            let prior = entries.filter { !localIDs.contains($0.id) }.prefix(maxCount)
            committed = Set(prior.map(\.id))
            eligible = committed
            let loaded = prior.map { HistoryItem(persisted: $0, fileURL: directory.appendingPathComponent($0.fileName)) }
            items = Array((items + loaded).prefix(maxCount))
            diskEpoch = lease.epoch
            isDiskPersistenceEnabled = true
            diskError = nil
        } catch HistoryDisk.Failure.interruptedErase {
            needsCleanup = true
            diskError = "上次清理未完成，请重试清理。"
        } catch HistoryDisk.Failure.revoked {
            isDiskPersistenceEnabled = false
        } catch {
            diskError = "无法读取历史，已暂停落盘，请检查目录。"
        }
    }

    static func defaultStorageDirectory() -> URL? {
        #if SNAPX_ISOLATED_TESTS
        nil
        #else
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("SnapX/History", isDirectory: true)
        #endif
    }

    // Permit only the dedicated live store or a per-test, uniquely named scratch directory.
    private static func validatedDirectory(_ url: URL?) -> URL? {
        guard let url, url.isFileURL else { return nil }
        let target = url.standardizedFileURL.resolvingSymlinksInPath()
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        if target.deletingLastPathComponent().path == temp.path,
           target.lastPathComponent.hasPrefix("SnapXHistoryPersistenceTest-"),
           UUID(uuidString: String(target.lastPathComponent.dropFirst("SnapXHistoryPersistenceTest-".count))) != nil {
            return target
        }
        guard let live = defaultStorageDirectory(), live.standardizedFileURL.path == url.standardizedFileURL.path,
              live.resolvingSymlinksInPath().lastPathComponent == "History",
              live.deletingLastPathComponent().resolvingSymlinksInPath().lastPathComponent == "SnapX",
              target.path == live.deletingLastPathComponent().deletingLastPathComponent()
                .resolvingSymlinksInPath().appendingPathComponent("SnapX/History").path else { return nil }
        return target
    }

    func setDiskPersistenceEnabled(_ enabled: Bool) {
        guard let directory = storageDirectory, isDiskPersistenceEnabled != enabled else { return }
        if enabled {
            guard !cleaning, !needsCleanup else { return }
            // Reopening never republishes private captures.
            openStore(directory, explicit: true)
        } else {
            isDiskPersistenceEnabled = false
            var budget = 96 * 1024 * 1024
            items = items.filter { $0.storage.retainForSession(remaining: &budget) }
            erase(directory)
        }
    }

    private func erase(_ root: URL, retry: Bool = false) {
        let epoch = diskEpoch
        let resume = isDiskPersistenceEnabled && !retry
        generation = UUID()
        let token = generation
        eligible.removeAll()
        committed.removeAll()
        cleaning = true
        diskError = nil
        ioQueue.async { [weak self] in
            let result = Result {
                try HistoryDisk(root: root).erase(epoch: epoch, keepEnabled: resume, retry: retry)
            }
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.cleaning = false
                switch result {
                case .success(let lease):
                    self.needsCleanup = false
                    self.diskEpoch = lease.epoch
                    self.isDiskPersistenceEnabled = lease.enabled
                case .failure(HistoryDisk.Failure.revoked):
                    self.revokeLocalWriter()
                case .failure:
                    self.isDiskPersistenceEnabled = false
                    self.needsCleanup = true
                    self.diskError = "清理失败。已暂停写入，请重试。"
                }
            }
        }
    }

    private func revokeLocalWriter() {
        generation = UUID()
        diskEpoch = nil
        eligible.removeAll()
        committed.removeAll()
        needsCleanup = false
        isDiskPersistenceEnabled = false
        diskError = "其他窗口已更改历史设置。本窗口已停止保存。"
    }

    func retryCleanup() {
        guard let root = storageDirectory, !cleaning, needsCleanup else { return }
        erase(root, retry: true)
    }

    @discardableResult
    func add(_ image: NSImage) -> UUID {
        let id = UUID()
        let date = Date()
        let fileURL = (isDiskPersistenceEnabled ? storageDirectory : nil)?.appendingPathComponent("\(id.uuidString).png")
        let epoch = generation
        let persistCallback: (@MainActor @Sendable (Data?) -> Void)?
        if fileURL != nil && !cleaning && diskError == nil {
            eligible.insert(id)
            persistCallback = { [weak self] data in
                self?.accept(data, id: id, epoch: epoch)
            }
        } else {
            persistCallback = nil
        }

        let item = HistoryItem(
            id: id,
            image: image,
            date: date,
            compressInBackground: true,
            diskFileURL: fileURL,
            onPersistPNG: persistCallback
        )
        items.insert(item, at: 0)
        if items.count > maxCount {
            let removed = items.removeLast()
            removed.releaseResources()
            deleteDiskFile(for: removed.id)
        }
        return item.id
    }

    @discardableResult
    func replaceOrAdd(id: UUID?, with image: NSImage) -> UUID {
        if let id, let index = items.firstIndex(where: { $0.id == id }) {
            let previous = items.remove(at: index)
            previous.releaseResources()
            deleteDiskFile(for: previous.id)
            return add(image)
        }
        return add(image)
    }

    func remove(_ item: HistoryItem) {
        for existing in items where existing.id == item.id {
            existing.releaseResources()
            deleteDiskFile(for: existing.id)
        }
        items.removeAll { $0.id == item.id }
    }

    func removeAll(where predicate: (HistoryItem) -> Bool) {
        for existing in items where predicate(existing) {
            existing.releaseResources()
            deleteDiskFile(for: existing.id)
        }
        items.removeAll(where: predicate)
    }

    func clear() {
        for existing in items {
            existing.releaseResources()
        }
        items.removeAll()
        if let storageDirectory, isDiskPersistenceEnabled, !cleaning { erase(storageDirectory) }
    }

    func waitForPersistence() async {
        for item in items { await item.storage.awaitCompression() }
        await withCheckedContinuation { done in
            ioQueue.async { done.resume() }
        }
        while cleaning || outstandingReceipts > 0 { await Task.yield() }
    }

    /// Synchronously flushes pending disk operations (used in unit tests).
    func flushDiskQueueForTesting() {
        ioQueue.sync {}
    }

    // MainActor orders all commands. No encoder can enqueue directly on ioQueue.
    private func accept(_ data: Data?, id: UUID, epoch: UUID) {
        guard generation == epoch, eligible.contains(id), !committed.contains(id),
              isDiskPersistenceEnabled, diskError == nil, !cleaning else { return }
        guard let data else { diskError = "图片编码失败，未保存历史。"; return }
        committed.insert(id)
        publish(image: (id, data), removing: nil)
    }

    private func deleteDiskFile(for id: UUID) {
        guard eligible.remove(id) != nil else { return }
        committed.remove(id)
        publish(image: nil, removing: id)
    }

    private func publish(image: (UUID, Data)?, removing: UUID?) {
        guard let root = storageDirectory, let epoch = diskEpoch else { return }
        let token = generation
        let entry = image.flatMap { id, _ in items.first { $0.id == id } }.map { item in
            PersistedHistoryEntry(id: item.id, date: item.date,
                pointWidth: item.pointSize.width, pointHeight: item.pointSize.height,
                pixelWidth: item.pixelSize.map { Double($0.width) },
                pixelHeight: item.pixelSize.map { Double($0.height) },
                fileName: item.id.uuidString + ".png")
        }
        let limit = maxCount
        outstandingReceipts += 1
        ioQueue.async { [weak self] in
            let result = Result {
                try HistoryDisk(root: root).commit(epoch: epoch, inserting: entry, data: image?.1,
                                                   removing: removing, limit: limit)
            }
            Task { @MainActor in
                guard let self else { return }
                self.outstandingReceipts -= 1
                guard self.generation == token else { return }
                switch result {
                case .success:
                    if let id = entry?.id, self.committed.contains(id) {
                        self.items.first(where: { $0.id == id })?.storage.didCommitPNG()
                    }
                case .failure(HistoryDisk.Failure.revoked):
                    self.revokeLocalWriter()
                case .failure:
                    if let id = entry?.id { self.committed.remove(id) }
                    self.diskError = "历史写入失败，请检查可用空间和目录权限。"
                }
            }
        }
    }
}
