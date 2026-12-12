import Foundation
import Darwin

struct PersistedHistoryEntry: Codable, Sendable {
    let id: UUID
    let date: Date
    let pointWidth: Double
    let pointHeight: Double
    let pixelWidth: Double?
    let pixelHeight: Double?
    let fileName: String
}

/// All clients lock the same sibling inode. Replacing a manifest or erasing
/// the picture directory must never replace the lock or reset the privacy fence.
struct HistoryDisk: Sendable {
    enum Failure: Error { case revoked, interruptedErase, invalidStore }
    struct Lease: Codable, Sendable {
        let epoch: UUID
        let enabled: Bool
        let erasing: Bool
    }

    let root: URL
    private var parent: URL { root.deletingLastPathComponent() }
    private var lock: URL { parent.appendingPathComponent(".\(root.lastPathComponent).lock") }
    private var fence: URL { parent.appendingPathComponent(".\(root.lastPathComponent).policy") }
    private var manifest: URL { root.appendingPathComponent("manifest.json") }
    private var marker: URL { root.appendingPathComponent(".erase-pending") }
    private var journal: URL { root.appendingPathComponent(".publishing") }
    private var fm: FileManager { .default }

    private func locked<T>(_ action: () throws -> T) throws -> T {
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        guard parent.resolvingSymlinksInPath().path == parent.standardizedFileURL.path else {
            throw Failure.invalidStore
        }
        let fd = open(lock.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure.invalidStore }
        defer { close(fd) }
        // Do not hang startup on a stalled peer. A synchronous open must
        // fail closed; background publishers may wait for a bounded interval.
        let deadline = ContinuousClock.now + (Thread.isMainThread ? .milliseconds(80) : .seconds(3))
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard (errno == EINTR || errno == EWOULDBLOCK), ContinuousClock.now < deadline else {
                throw Failure.invalidStore
            }
            usleep(2_000)
        }
        defer { _ = flock(fd, LOCK_UN) }
        if fm.fileExists(atPath: root.path) {
            let attrs = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard attrs.isDirectory == true, attrs.isSymbolicLink != true else { throw Failure.invalidStore }
        }
        return try action()
    }

    // Read only the cleanup signal at startup when persistence is off.
    // The interrupted operation might have stopped before writing the marker.
    func hasUnfinishedErase() -> Bool {
        if fm.fileExists(atPath: marker.path) { return true }
        return (try? read(Lease.self, at: fence))?.erasing == true
    }

    private func read<T: Decodable>(_ type: T.Type, at url: URL) throws -> T? {
        do {
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else { throw Failure.invalidStore }
            return try JSONDecoder().decode(type, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private func writeLease(enabled: Bool, erasing: Bool) throws -> Lease {
        let lease = Lease(epoch: UUID(), enabled: enabled, erasing: erasing)
        try JSONEncoder().encode(lease).write(to: fence, options: .atomic)
        return lease
    }

    private func removeFile(_ path: URL) throws {
        guard unlink(path.path) == 0 || errno == ENOENT else { throw CocoaError(.fileWriteUnknown) }
    }

    private func image(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".png") }

    // Recover only files named in this transaction. Never infer ownership
    // of an arbitrary PNG by scanning the user's directory during open.
    private func readIndex() throws -> [PersistedHistoryEntry] {
        let entries = try read([PersistedHistoryEntry].self, at: manifest) ?? []
        var seen = Set<UUID>()
        let valid = entries.filter {
            guard $0.fileName == $0.id.uuidString + ".png", $0.pointWidth > 0, $0.pointHeight > 0,
                  let attrs = try? image($0.id).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  attrs.isRegularFile == true, attrs.isSymbolicLink != true else { return false }
            return seen.insert($0.id).inserted
        }
        if let candidates = try read([UUID].self, at: journal) {
            for id in candidates where !seen.contains(id) { try removeFile(image(id)) }
            try removeFile(journal)
        }
        return valid
    }

    /// Startup can honor a saved preference but cannot lift a persisted veto.
    /// Only an explicit opt-in may start a new writable epoch after disable.
    func openStore(explicit: Bool) throws -> (Lease, [PersistedHistoryEntry]) {
        try locked {
            let prior = try read(Lease.self, at: fence)
            guard prior?.erasing != true, !fm.fileExists(atPath: marker.path) else {
                throw Failure.interruptedErase
            }
            guard explicit || prior?.enabled != false else { throw Failure.revoked }
            let entries = try readIndex()
            if let prior, prior.enabled { return (prior, entries) }
            return (try writeLease(enabled: true, erasing: false), entries)
        }
    }

    func erase(epoch: UUID?, keepEnabled: Bool, retry: Bool) throws -> Lease {
        try locked {
            let prior = try read(Lease.self, at: fence)
            if retry {
                guard prior?.erasing == true || fm.fileExists(atPath: marker.path) else {
                    throw Failure.revoked
                }
            } else if prior?.epoch != epoch || prior?.enabled != true {
                throw Failure.revoked
            }
            // Block peers before the first deletion, even if cleanup is interrupted.
            _ = try writeLease(enabled: false, erasing: true)
            if fm.fileExists(atPath: root.path) {
                try Data().write(to: marker, options: .atomic)
                for url in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                    guard url.lastPathComponent == ".publishing" ||
                        url.lastPathComponent == "manifest.json" ||
                        (url.pathExtension == "png" && UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil)
                    else { continue }
                    try removeFile(url)
                }
                try removeFile(marker)
                _ = rmdir(root.path) // never recursively delete unrelated files
            }
            return try writeLease(enabled: keepEnabled, erasing: false)
        }
    }

    /// Commit a delta, not a process-local list. The optional writer lets
    /// tests exercise failure after the PNG has been created.
    func commit(epoch: UUID, inserting entry: PersistedHistoryEntry?, data: Data?,
                removing: UUID?, limit: Int,
                writeIndex: (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) throws {
        try locked {
            guard let policy = try read(Lease.self, at: fence), policy.epoch == epoch,
                  policy.enabled, !policy.erasing, !fm.fileExists(atPath: marker.path)
            else { throw Failure.revoked }
            var entries = try readIndex()
            if let removing { entries.removeAll { $0.id == removing } }
            if let entry {
                guard data != nil, entry.fileName == entry.id.uuidString + ".png",
                      !fm.fileExists(atPath: image(entry.id).path) else { throw Failure.invalidStore }
                entries.insert(entry, at: 0)
                entries.sort { $0.date > $1.date }
            }
            let discarded = entries.dropFirst(limit).map(\.id) + [removing].compactMap { $0 }
            let next = Array(entries.prefix(limit))
            let payload = try JSONEncoder().encode(next)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let inserted = entry.map { [$0.id] } ?? []
            try JSONEncoder().encode(inserted + discarded).write(to: journal, options: .atomic)
            do {
                if let entry, let data, !discarded.contains(entry.id) {
                    try data.write(to: image(entry.id), options: .withoutOverwriting)
                }
                try writeIndex(payload, manifest)
            } catch {
                // The previous manifest still owns the old files. If cleanup
                // fails the journal remains so the next open can finish it.
                if let entry { try removeFile(image(entry.id)) }
                try removeFile(journal)
                throw error
            }
            for id in discarded { try removeFile(image(id)) }
            try removeFile(journal)
        }
    }
}
