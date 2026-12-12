import XCTest
@testable import SnapX

final class HistoryDiskTests: XCTestCase {
    private func fixture() throws -> HistoryDisk {
        let container = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapX-DiskTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: container) }
        return HistoryDisk(root: container.appendingPathComponent("History", isDirectory: true))
    }

    private func entry() -> PersistedHistoryEntry {
        let id = UUID()
        return PersistedHistoryEntry(id: id, date: Date(), pointWidth: 10, pointHeight: 10,
                                     pixelWidth: 10, pixelHeight: 10, fileName: id.uuidString + ".png")
    }

    private func put(_ value: PersistedHistoryEntry, _ disk: HistoryDisk, _ epoch: UUID) throws {
        try disk.commit(epoch: epoch, inserting: value, data: Data([1, 2, 3]), removing: nil, limit: 50)
    }

    func testStaleClientsMergeDeltasAndDoNotReviveRemovedEntries() throws {
        let disk = try fixture()
        let peer = HistoryDisk(root: disk.root)
        let a = try disk.openStore(explicit: false).0
        let b = try peer.openStore(explicit: false).0
        let x = entry(), y = entry(), z = entry()
        try put(x, disk, a.epoch)
        try put(y, peer, b.epoch)
        XCTAssertEqual(Set(try disk.openStore(explicit: false).1.map(\.id)), [x.id, y.id])
        try disk.commit(epoch: a.epoch, inserting: nil, data: nil, removing: x.id, limit: 50)
        try put(z, peer, b.epoch)
        XCTAssertEqual(Set(try disk.openStore(explicit: false).1.map(\.id)), [y.id, z.id])
    }

    func testClosingAndReopeningRequiresFreshConsentAndRejectsOldTickets() throws {
        let disk = try fixture()
        let epoch = try disk.openStore(explicit: false).0.epoch
        _ = try disk.erase(epoch: epoch, keepEnabled: false, retry: false)
        XCTAssertThrowsError(try disk.openStore(explicit: false))
        XCTAssertThrowsError(try put(entry(), disk, epoch))
        XCTAssertFalse(FileManager.default.fileExists(atPath: disk.root.path))
        let fresh = try disk.openStore(explicit: true).0.epoch
        XCTAssertNotEqual(epoch, fresh)
        let image = entry()
        try put(image, disk, fresh)
        XCTAssertThrowsError(try put(entry(), disk, epoch))
        XCTAssertThrowsError(try disk.erase(epoch: epoch, keepEnabled: false, retry: false))
        XCTAssertEqual(try disk.openStore(explicit: false).1.map(\.id), [image.id])
    }

    func testFailureAfterPNGWriteRemovesOnlyNewFile() throws {
        let disk = try fixture()
        let lease = try disk.openStore(explicit: false).0
        let kept = entry(), failed = entry()
        try put(kept, disk, lease.epoch)
        let file = disk.root.appendingPathComponent(failed.fileName)
        var reachedWrite = false
        XCTAssertThrowsError(try disk.commit(epoch: lease.epoch, inserting: failed, data: Data([4]),
                                             removing: nil, limit: 50) { _, _ in
            reachedWrite = true
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
            throw CocoaError(.fileWriteOutOfSpace)
        })
        XCTAssertTrue(reachedWrite)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: disk.root.appendingPathComponent(kept.fileName)), Data([1, 2, 3]))
        XCTAssertEqual(try disk.openStore(explicit: false).1.map(\.id), [kept.id])
    }

    func testRecoveryKeepsPublishedAndUnrelatedFiles() throws {
        let disk = try fixture()
        let epoch = try disk.openStore(explicit: false).0.epoch
        let kept = entry(), pending = entry(), other = entry()
        try put(kept, disk, epoch)
        for file in [pending, other] {
            try Data([4]).write(to: disk.root.appendingPathComponent(file.fileName))
        }
        let journal = disk.root.appendingPathComponent(".publishing")
        try JSONEncoder().encode([pending.id, kept.id]).write(to: journal)
        let opened = try disk.openStore(explicit: false)
        XCTAssertEqual(opened.1.map(\.id), [kept.id])
        let names = try FileManager.default.contentsOfDirectory(atPath: disk.root.path)
        XCTAssertEqual(Set(names), ["manifest.json", kept.fileName, other.fileName])
    }
}
