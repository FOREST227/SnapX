import AppKit
import SnapXCore

@MainActor
final class OutputCoordinator {
    static let shared = OutputCoordinator()
    private var intent = CopyIntent()
    func begin(_ board: NSPasteboard = AppResources.clipboard) -> CopyIntent.Job {
        intent.begin(changeCount: board.changeCount)
    }
    func invalidate() { intent.invalidate() }
    func finish(_ job: CopyIntent.Job, on board: NSPasteboard = AppResources.clipboard) -> CopyIntent.Verdict {
        intent.finish(job, changeCount: board.changeCount)
    }
}
