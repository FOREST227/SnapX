import AppKit
import SwiftUI

enum OCRTextFormatMode: String, CaseIterable, Identifiable {
    case preserveIndentation
    case mergeParagraphs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .preserveIndentation:
            "保留缩进"
        case .mergeParagraphs:
            "合并自然段"
        }
    }

    func text(in result: VisionOCRResult) -> String {
        if self == .mergeParagraphs, !result.indentedText.isEmpty, !result.mergedParagraphText.isEmpty {
            return result.mergedParagraphText
        }
        return result.primaryClipboardText
    }
}

enum OCRCopyStatus: Equatable {
    case ready, copied, failed

    var title: String {
        switch self {
        case .ready: "复制全部"
        case .copied: "已复制"
        case .failed: "重试复制"
        }
    }

    var symbol: String {
        switch self {
        case .ready: "doc.on.doc"
        case .copied: "checkmark"
        case .failed: "exclamationmark.triangle.fill"
        }
    }
}

struct OCRResultHeader: View {
    let text: String
    let canFormat: Bool
    @Binding var mode: OCRTextFormatMode
    let status: OCRCopyStatus
    let copy: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                titleAndCount.fixedSize()
                Spacer(minLength: 4)
                controls
            }
            VStack(alignment: .leading, spacing: 8) {
                titleAndCount
                controls
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func summary(for text: String) -> String {
        let rows = text.isEmpty ? 0 : 1 + text.lazy.filter(\.isNewline).count
        return "\(rows) 行 · \(text.count) 字符"
    }

    private var titleAndCount: some View {
        HStack(spacing: 7) {
            Image(systemName: "text.viewfinder")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AppPanelStyle.opticalHighlightText)
                .accessibilityHidden(true)
            Text("OCR 提字完成")
                .font(.system(size: 15, weight: .bold))
            Text(Self.summary(for: text))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(AppPanelStyle.descriptionText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(AppPanelStyle.controlFill, in: Capsule())
                .overlay(Capsule().strokeBorder(AppPanelStyle.controlBorder, lineWidth: 0.8))
        }
        .lineLimit(1)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if canFormat {
                OpticalInlinePillSelector(items: OCRTextFormatMode.allCases, selection: $mode, title: \.title)
                    .accessibilityLabel("文字格式，切换时复制所选格式")
                    .help("切换格式时复制当前文字")
            }
            Button(action: copy) {
                HStack(spacing: 5) {
                    Image(systemName: status.symbol).accessibilityHidden(true)
                    Text(status.title)
                }
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 72)
            }
            .buttonStyle(OpticalActionStyle(status == .failed ? .destructive : .primary, height: 28, inset: 8))
            .disabled(text.isEmpty)
            .accessibilityIdentifier("ocr.copyAll")
            .accessibilityLabel("复制全部识别文字")
            .accessibilityValue(status == .failed ? "复制失败，请重试" : status.title)
            .help(status == .failed ? "复制失败，点击重试" : "复制当前格式的全部文字")
        }
        .fixedSize()
    }
}

struct RecognizedTextView: View {
    let result: VisionOCRResult
    let onCopyText: (String) -> Bool

    @State private var formatMode: OCRTextFormatMode = .preserveIndentation
    @State private var copyStatus: OCRCopyStatus = .ready
    @State private var barcodeFeedback: (index: Int, success: Bool)?
    @State private var feedbackID: UUID?

    init(text: String, onCopy: @escaping () -> Void) {
        self.result = VisionOCRResult(
            indentedText: text,
            mergedParagraphText: text,
            barcodes: []
        )
        self.onCopyText = { _ in onCopy(); return true }
    }

    init(result: VisionOCRResult, onCopyText: @escaping (String) -> Bool) {
        self.result = result
        self.onCopyText = onCopyText
    }

    private var activeText: String { formatMode.text(in: result) }

    private func copy(_ text: String, barcodeIndex: Int? = nil) {
        let success = !text.isEmpty && onCopyText(text)
        barcodeFeedback = barcodeIndex.map { ($0, success) }
        copyStatus = barcodeIndex == nil ? (success ? .copied : .failed) : .ready
        feedbackID = UUID()
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsWindowDragArea()
                .frame(height: 32)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 12) {
                OCRResultHeader(
                    text: activeText, canFormat: !result.indentedText.isEmpty,
                    mode: $formatMode, status: copyStatus, copy: { copy(activeText) }
                )
                // Observe exactly once, outside the adaptive header's alternative layouts.
                .onChange(of: formatMode) { _, mode in copy(mode.text(in: result)) }

                // QR / Barcode Action Strip if detected
                if !result.barcodes.isEmpty {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(result.barcodes.enumerated()), id: \.offset) { index, payload in
                                HStack(spacing: 8) {
                                    Image(systemName: "qrcode.viewfinder")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(AppPanelStyle.opticalHighlightText)
                                    Text(payload)
                                        .font(.system(size: 12, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    if let url = URL(string: payload),
                                       let scheme = url.scheme?.lowercased(),
                                       ["http", "https", "mailto"].contains(scheme) {
                                        Button {
                                            NSWorkspace.shared.open(url)
                                        } label: {
                                            Text("打开链接")
                                                .font(.system(size: 11.5, weight: .semibold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 4.5)
                                                .background(AppPanelStyle.opticalPrimarySolid, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    let feedback = barcodeFeedback?.index == index ? barcodeFeedback?.success : nil
                                    Button(feedback == nil ? "复制码值" : (feedback == true ? "已复制" : "复制失败")) {
                                        copy(payload, barcodeIndex: index)
                                    }
                                    .buttonStyle(PanelNeutralButtonStyle())
                                    .fixedSize()
                                    .accessibilityLabel("复制第 \(index + 1) 个码值")
                                    .accessibilityValue(feedback == nil ? "" : (feedback == true ? "已复制" : "复制失败，请重试"))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(AppPanelStyle.opticalPrimarySolid.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(AppPanelStyle.opticalHighlightText.opacity(0.32), lineWidth: 1)
                                )
                            }
                        }
                    }
                    .frame(height: result.barcodes.count == 1 ? 46 : 94)
                    .scrollBounceBehavior(.basedOnSize)
                }

                RecognizedTextScrollView(
                    text: activeText,
                    usesMonospace: formatMode == .preserveIndentation
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(.clear, in: .rect(cornerRadius: 12))
            }
            .padding(.horizontal, AppPanelStyle.padding)
            .padding(.top, 2)
            .padding(.bottom, AppPanelStyle.padding)
        }
        .frame(minWidth: 420, minHeight: 280)
        .ignoresSafeArea(.container, edges: .top)
        .task(id: feedbackID) {
            guard feedbackID != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !Task.isCancelled else { return }
            if copyStatus == .copied { copyStatus = .ready }
            if barcodeFeedback?.success == true { barcodeFeedback = nil }
        }
    }
}

private struct RecognizedTextScrollView: NSViewRepresentable {
    let text: String
    let usesMonospace: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = PanelOverlayScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        PanelScrollAppearance.configure(scroll)

        let textView = NSTextView(frame: .zero)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainerInset = CGSize(width: 14, height: 14)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = usesMonospace
            ? .monospacedSystemFont(ofSize: 12.5, weight: .regular)
            : .systemFont(ofSize: 13.5, weight: .regular)
        textView.textColor = .labelColor
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        textView.defaultParagraphStyle = paragraph
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.string = text
        textView.setAccessibilityLabel("识别出的文字")
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        PanelScrollAppearance.configure(scroll)
        if let textView = scroll.documentView as? NSTextView {
            let desiredFont: NSFont = usesMonospace
                ? .monospacedSystemFont(ofSize: 12.5, weight: .regular)
                : .systemFont(ofSize: 13.5, weight: .regular)
            if textView.font != desiredFont {
                textView.font = desiredFont
            }
            if textView.string != text {
                textView.string = text
            }
        }
    }
}
