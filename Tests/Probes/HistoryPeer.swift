import Foundation
import Darwin

// Two OS processes deliberately open the same empty history before either writes.
// No application startup, user defaults, screen contents, or production directory.
@main struct HistoryPeer {
    static func main() throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        guard folder.lastPathComponent.hasPrefix("probe.") else { throw CocoaError(.fileWriteNoPermission) }
        let disk = HistoryDisk(root: folder.appendingPathComponent("peer-history", isDirectory: true))
        let lease = try disk.openStore(explicit: false).0
        func signal(_ name: String) throws {
            try Data().write(to: folder.appendingPathComponent(name), options: .withoutOverwriting)
        }
        func wait(_ name: String) throws {
            for _ in 0..<500 {
                if FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) { return }
                usleep(20_000)
            }
            throw CocoaError(.fileReadUnknown)
        }
        func add() throws {
            let id = UUID()
            let entry = PersistedHistoryEntry(id: id, date: Date(), pointWidth: 1, pointHeight: 1,
                pixelWidth: 1, pixelHeight: 1, fileName: id.uuidString + ".png")
            try disk.commit(epoch: lease.epoch, inserting: entry, data: Data([1]), removing: nil, limit: 50)
        }
        let role = CommandLine.arguments[1]
        try signal("opened-" + role)
        try wait("opened-" + (role == "A" ? "B" : "A"))
        for _ in 0..<10 { try add() }
        if role == "A" {
            try wait("finished-B")
            let all = try disk.openStore(explicit: false).1
            precondition(Set(all.map(\.id)).count == 20)
            _ = try disk.erase(epoch: lease.epoch, keepEnabled: false, retry: false)
            try signal("disabled")
            try wait("blocked")
            precondition(!FileManager.default.fileExists(atPath: disk.root.path))
            print("PASS: concurrent commits 20/20; directory still absent after stale write")
        } else {
            try signal("finished-B")
            try wait("disabled")
            do { try add(); preconditionFailure("stale write was accepted") }
            catch HistoryDisk.Failure.revoked { try signal("blocked") }
        }
    }
}
