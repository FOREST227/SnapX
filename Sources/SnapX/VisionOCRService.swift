import AppKit
import Foundation
import SwiftUI
import Vision

struct VisionOCRResult: Sendable, Equatable {
    let indentedText: String
    let mergedParagraphText: String
    let barcodes: [String]

    var isEmpty: Bool {
        indentedText.isEmpty && barcodes.isEmpty
    }

    var primaryClipboardText: String {
        if !indentedText.isEmpty {
            return indentedText
        }
        return barcodes.joined(separator: "\n")
    }

    var detectedURLs: [URL] {
        barcodes.compactMap { raw in
            guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let scheme = url.scheme?.lowercased(),
                  ["http", "https", "mailto", "tel"].contains(scheme) else {
                return nil
            }
            return url
        }
    }

    var lineCount: Int {
        guard !indentedText.isEmpty else { return barcodes.count }
        return indentedText.components(separatedBy: "\n").count
    }
}

enum VisionOCRService {
    static func recognize(cgImage: CGImage) throws -> VisionOCRResult {
        let textRequest = VNRecognizeTextRequest()
        textRequest.recognitionLevel = .accurate
        textRequest.usesLanguageCorrection = true
        textRequest.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

        let barcodeRequest = VNDetectBarcodesRequest()

        let handler = VNImageRequestHandler(cgImage: cgImage)
        try handler.perform([textRequest, barcodeRequest])

        let observations = textRequest.results ?? []
        let formatted = formatObservations(observations)

        var seenBarcodes = Set<String>()
        var barcodes: [String] = []
        for barcode in barcodeRequest.results ?? [] {
            if let payload = barcode.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
               !payload.isEmpty,
               seenBarcodes.insert(payload).inserted {
                barcodes.append(payload)
            }
        }

        return VisionOCRResult(
            indentedText: formatted.indented,
            mergedParagraphText: formatted.merged,
            barcodes: barcodes
        )
    }

    private struct LineFragment {
        var minX: CGFloat
        var maxX: CGFloat
        var midY: CGFloat
        var height: CGFloat
        var text: String
    }

    private static func formatObservations(_ observations: [VNRecognizedTextObservation]) -> (indented: String, merged: String) {
        let candidates: [LineFragment] = observations.compactMap { obs in
            guard let str = obs.topCandidates(1).first?.string.trimmingCharacters(in: .newlines),
                  !str.trimmingCharacters(in: .whitespaces).isEmpty else {
                return nil
            }
            let box = obs.boundingBox
            return LineFragment(
                minX: box.minX,
                maxX: box.maxX,
                midY: box.midY,
                height: max(box.height, 0.008),
                text: str
            )
        }

        guard !candidates.isEmpty else { return ("", "") }

        // Vision normalized coordinates have origin at bottom-left: higher midY is higher on screen.
        let sorted = candidates.sorted { lhs, rhs in
            if abs(lhs.midY - rhs.midY) > min(lhs.height, rhs.height) * 0.55 {
                return lhs.midY > rhs.midY
            }
            return lhs.minX < rhs.minX
        }

        // Group fragments that sit on the same visual row.
        var rows: [[LineFragment]] = []
        for item in sorted {
            if var lastRow = rows.last,
               let anchor = lastRow.first,
               abs(anchor.midY - item.midY) <= max(anchor.height, item.height) * 0.55 {
                lastRow.append(item)
                rows[rows.count - 1] = lastRow.sorted { $0.minX < $1.minX }
            } else {
                rows.append([item])
            }
        }

        let baselineMinX = rows.compactMap { $0.first?.minX }.min() ?? 0
        let avgHeight = candidates.map(\.height).reduce(0, +) / CGFloat(candidates.count)
        let approxCharWidth = max(avgHeight * 0.55, 0.012)

        var indentedLines: [String] = []
        var mergedParagraphs: [String] = []
        var currentParagraph = ""
        var prevRowMinY: CGFloat?

        for row in rows {
            guard let first = row.first else { continue }
            var rowText = ""
            for (idx, seg) in row.enumerated() {
                if idx > 0 {
                    let gap = seg.minX - row[idx - 1].maxX
                    rowText += gap > approxCharWidth * 1.5 ? "    " : " "
                }
                rowText += seg.text
            }

            let indentDelta = max(0, first.minX - baselineMinX)
            let indentSpaces = indentDelta > approxCharWidth * 1.2
                ? min(16, Int((indentDelta / approxCharWidth).rounded()))
                : 0
            indentedLines.append(String(repeating: " ", count: indentSpaces) + rowText)

            if let prevY = prevRowMinY, (prevY - first.midY) > avgHeight * 1.85 {
                if !currentParagraph.isEmpty {
                    mergedParagraphs.append(currentParagraph)
                    currentParagraph = ""
                }
            }
            if currentParagraph.isEmpty {
                currentParagraph = rowText
            } else {
                let needsSpace = shouldInsertSpaceBetween(currentParagraph.last, and: rowText.first)
                currentParagraph += (needsSpace ? " " : "") + rowText
            }
            prevRowMinY = first.midY
        }

        if !currentParagraph.isEmpty {
            mergedParagraphs.append(currentParagraph)
        }

        return (
            indentedLines.joined(separator: "\n").trimmingCharacters(in: .newlines),
            mergedParagraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func shouldInsertSpaceBetween(_ lastChar: Character?, and nextChar: Character?) -> Bool {
        guard let a = lastChar, let b = nextChar else { return false }
        let aASCII = a.unicodeScalars.allSatisfy { $0.value < 128 }
        let bASCII = b.unicodeScalars.allSatisfy { $0.value < 128 }
        return aASCII && bASCII
    }
}

/// Lightweight, non-activating HUD pill for silent actions (⌘⇧O OCR, C color pick, ⌘⇧V empty clipboard).
@MainActor
final class FloatingToastHUD {
    static let shared = FloatingToastHUD()

    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var presentation: UInt64 = 0

    private init() {}

    func show(message: String, symbol: String = "checkmark.circle.fill", isWarning: Bool = false, duration: TimeInterval = 2.0) {
        dismissTask?.cancel()
        presentation &+= 1

        let content = HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isWarning ? AppPanelStyle.warning : AppPanelStyle.success)
            Text(message)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(AppPanelStyle.hudSolidColor, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))

        let host = NSHostingView(rootView: content)
        let size = host.fittingSize

        let targetPanel: NSPanel
        if let existing = panel {
            targetPanel = existing
        } else {
            let created = NSPanel(
                contentRect: CGRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            created.isReleasedWhenClosed = false
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.level = .statusBar
            created.hidesOnDeactivate = false
            created.ignoresMouseEvents = true
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel = created
            targetPanel = created
        }

        targetPanel.contentView = host
        targetPanel.setContentSize(size)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        if let visible = screen?.visibleFrame {
            let origin = CGPoint(
                x: visible.midX - size.width / 2,
                y: visible.maxY - size.height - 28
            )
            targetPanel.setFrameOrigin(origin)
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !targetPanel.isVisible && !reduceMotion {
            targetPanel.alphaValue = 0
            targetPanel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                AppMotion.Phase.enter.apply(to: ctx)
                targetPanel.animator().alphaValue = 1
            }
        } else {
            targetPanel.alphaValue = 1
            targetPanel.orderFrontRegardless()
        }

        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hideImmediately() {
        presentation &+= 1
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
    }

    private func hide() {
        guard let panel, panel.isVisible else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            return
        }
        // The panel is reused. An older completion must not dismiss a newer notice.
        let outgoing = presentation
        NSAnimationContext.runAnimationGroup({ ctx in
            AppMotion.Phase.exit.apply(to: ctx)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.presentation == outgoing else { return }
                self.panel?.orderOut(nil)
            }
        })
    }
}
