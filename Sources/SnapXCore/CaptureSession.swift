import Foundation

/// Session identity is checked again after every asynchronous boundary.
public struct CaptureSession: Sendable {
    public enum Stage: Sendable { case idle, preparing, selecting, confirming }
    public private(set) var stage: Stage = .idle
    public private(set) var id: UUID?
    public init() {}

    public mutating func start() -> UUID? {
        guard stage == .idle else { return nil }
        id = UUID()
        stage = .preparing
        return id
    }

    public mutating func select(_ ticket: UUID) -> Bool {
        guard ticket == id, stage == .preparing else { return false }
        stage = .selecting
        return true
    }

    public mutating func confirm(_ ticket: UUID) -> Bool {
        guard ticket == id, stage == .selecting else { return false }
        stage = .confirming
        return true
    }

    public mutating func end() { id = nil; stage = .idle }
}

public struct CopyIntent: Sendable {
    public struct Job: Sendable {
        fileprivate let id: UUID
        fileprivate let changeCount: Int
    }
    public enum Verdict: Sendable { case discard, manualOnly, mayWrite }
    private var current: UUID?
    public init() {}
    public mutating func begin(changeCount: Int) -> Job {
        let job = Job(id: UUID(), changeCount: changeCount)
        current = job.id
        return job
    }
    public mutating func invalidate() { current = nil }
    public mutating func finish(_ job: Job, changeCount: Int) -> Verdict {
        guard current == job.id else { return .discard }
        current = nil
        return job.changeCount == changeCount ? .mayWrite : .manualOnly
    }
}

/// The first callback, timeout or cancellation wins. Never wait for a stalled producer.
public func firstReply<Value: Sendable>(
    timeout: Duration = .milliseconds(2500),
    start: @escaping @Sendable (@escaping @Sendable (Value?) -> Void) -> Void
) async -> Value? {
    guard !Task.isCancelled else { return nil }
    let (stream, sink) = AsyncStream<Value>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let timer = Task {
        try? await Task.sleep(for: timeout)
        sink.finish()
    }
    defer { timer.cancel(); sink.finish() }
    DispatchQueue.global(qos: .userInteractive).async {
        start { value in
            if let value { sink.yield(value) }
            sink.finish()
        }
    }
    var it = stream.makeAsyncIterator()
    let result = await it.next()
    return Task.isCancelled ? nil : result
}
