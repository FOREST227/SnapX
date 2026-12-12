import AppKit
import SwiftUI

/// The original copy and a later save are independent. A save never implies a clipboard write.
enum QuickAccessCopyResult: Equatable {
    case copied
    case failed

    var feedback: OpticalFeedback {
        switch self {
        case .copied: .success("原图已复制")
        case .failed: .failure("原图未复制")
        }
    }

    var editorNotice: String {
        switch self {
        case .copied: "原图已复制 · 标注后请再次复制"
        case .failed: "原图未复制 · 标注后点「复制」重试"
        }
    }
}

struct QuickAccessCardLayout {
    static let radius: CGFloat = 27
    static let idealSize = CGSize(width: 334, height: 149)

    static func frame(in visible: CGRect) -> CGRect {
        let inset = min(18, max(0, (visible.width - 300) / 2), max(0, (visible.height - idealSize.height) / 2))
        let width = min(idealSize.width, visible.width - 2 * inset)
        return CGRect(x: visible.maxX - inset - width, y: visible.minY + inset,
                      width: width, height: min(idealSize.height, visible.height))
    }
}

@MainActor
final class QuickAccessOverlayState: ObservableObject {
    let image: NSImage
    let totalDuration: Double
    let dimensionText: String
    @Published private(set) var copyResult: QuickAccessCopyResult
    @Published private(set) var secondsLeft: Int
    @Published var isHovered = false
    @Published var isDragging = false
    @Published var isFocused = false
    @Published var isPinnedCountdown = false
    @Published var saveFeedback: OpticalFeedback?
    private var remainingSeconds: Double

    init(image: NSImage, totalDuration: Double, copied: Bool = true) {
        self.image = image
        self.totalDuration = totalDuration
        remainingSeconds = totalDuration
        secondsLeft = Int(ceil(totalDuration))
        copyResult = copied ? .copied : .failed
        let pixels = image.screenshotPixelSize
        dimensionText = "\(Int(pixels.width)) × \(Int(pixels.height)) px"
    }

    var feedback: OpticalFeedback { copyResult.feedback }

    var paused: Bool {
        isHovered || isDragging || isFocused || isPinnedCountdown || totalDuration <= 0 || copyResult == .failed
    }

    func retryCopy(using copy: (NSImage) -> Bool) {
        guard copyResult == .failed else { return }
        copyResult = copy(image) ? .copied : .failed
    }

    func save(using write: (NSImage) throws -> URL) {
        do {
            let url = try write(image)
            saveFeedback = .success("已保存到 \(url.lastPathComponent)")
        } catch {
            isPinnedCountdown = true
            saveFeedback = .failure("保存失败，请重试")
        }
    }

    /// Only publish whole-second changes so the preview does not redraw on every timer tick.
    func advance(by elapsed: Double) -> Bool {
        guard !paused else { return false }
        remainingSeconds = max(0, remainingSeconds - max(0, elapsed))
        let seconds = Int(ceil(remainingSeconds))
        if seconds != secondsLeft { secondsLeft = seconds }
        return remainingSeconds <= 0
    }
}
