import AppKit
import SwiftUI

enum OCRTextFormatMode: String, CaseIterable, Identifiable {
    case preserveIndentation
    case mergeParagraphs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .preserveIndentation:
            "保留换行"
        case .mergeParagraphs:
            "合并段落"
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
        case .failed: "arrow.clockwise"
        }
    }
}

/// Keep the copy result separate from the displayed text. Equal barcode payloads
/// are distinct rows, and a stale timeout must never clear a newer attempt.
struct OCRCopyFeedback: Equatable {
    private(set) var status: OCRCopyStatus
    private(set) var barcodeIndex: Int?
    private(set) var attempt = 0

    init(_ status: OCRCopyStatus = .ready) { self.status = status }

    func status(for index: Int? = nil) -> OCRCopyStatus {
        index == barcodeIndex ? status : .ready
    }

    mutating func copy(_ text: String, barcodeIndex: Int? = nil, using write: (String) -> Bool) {
        let copied = !text.isEmpty && write(text)
        self.barcodeIndex = barcodeIndex
        status = copied ? .copied : .failed
        attempt += 1
    }

    mutating func dismissSuccess(for attempt: Int) {
        guard self.attempt == attempt, status == .copied else { return }
        status = .ready
        barcodeIndex = nil
    }

    mutating func resetTextStatus() {
        // A code's payload is independent of the full-text layout, including its retry action.
        if barcodeIndex == nil { status = .ready }
    }
}

/// The format picker can only change the preview. Clipboard access is supplied
/// at the point of an explicit copy action so switching formats cannot write.
struct OCRReadingState {
    var mode: OCRTextFormatMode = .preserveIndentation {
        didSet { if mode != oldValue { feedback.resetTextStatus() } }
    }
    var feedback: OCRCopyFeedback

    init(initialCopyStatus: OCRCopyStatus) {
        feedback = OCRCopyFeedback(initialCopyStatus)
    }

    mutating func copyAll(in result: VisionOCRResult, using write: (String) -> Bool) {
        feedback.copy(mode.text(in: result), using: write)
    }
}

struct OCRResultHeader: View {
    let text: String
    let canFormat: Bool
    @Binding var mode: OCRTextFormatMode
    let status: OCRCopyStatus
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Label("提取文字", systemImage: "text.viewfinder")
                .font(.system(size: 17, weight: .semibold)).fixedSize()
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(status == .ready ? Self.summary(for: text) : "\(Self.summary(for: text))，\(status == .failed ? "未复制" : "已复制")")
                .accessibilityAction(named: Text(status == .failed ? "重试复制" : "复制全部")) { if !text.isEmpty { copy() } }
            Spacer(minLength: 0)
            if canFormat {
                OpticalInlinePillSelector(items: OCRTextFormatMode.allCases, selection: $mode, title: \.title)
                    .accessibilityLabel("文字排版")
                    .accessibilityHint("切换只更新预览。选择复制全部后才会更新剪贴板。")
                    .help("预览保留换行或合并段落的效果。点「复制全部」复制当前排版。")
            }
        }
        .frame(minHeight: 30)
    }

    static func summary(for text: String) -> String {
        let rows = text.isEmpty ? 0 : 1 + text.lazy.filter(\.isNewline).count
        return "\(rows) 行 · \(text.count) 字符"
    }
}

struct RecognizedTextView: View {
    let result: VisionOCRResult
    let onCopyText: (String) -> Bool

    @State private var reading: OCRReadingState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(text: String, onCopy: @escaping () -> Void) {
        self.init(result: VisionOCRResult(indentedText: text, mergedParagraphText: text, barcodes: [])) { _ in
            onCopy()
            return true
        }
    }

    init(result: VisionOCRResult, initialCopyStatus: OCRCopyStatus = .ready, onCopyText: @escaping (String) -> Bool) {
        self.result = result
        self.onCopyText = onCopyText
        _reading = State(initialValue: OCRReadingState(initialCopyStatus: initialCopyStatus))
    }

    private var canFormat: Bool { !result.indentedText.isEmpty && !result.mergedParagraphText.isEmpty }

    var body: some View {
        let text = reading.mode.text(in: result)
        let status = reading.feedback.status()
        VStack(spacing: 0) {
            OCRResultHeader(text: text, canFormat: canFormat, mode: $reading.mode, status: status, copy: copyAll)
                .padding(.leading, 48).padding(.trailing, 22).frame(height: 64)
                .background(SettingsWindowDragArea().accessibilityHidden(true))

            readingPane(text: text)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 15))
                .padding(.horizontal, 15)

            HStack(spacing: 10) {
                if canFormat {
                    Text("切换排版只更新预览").font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                OCRCopyAction(status: status, action: copyAll)
                    .disabled(text.isEmpty)
            }
            .padding(.horizontal, 22).frame(height: 68)
            .animation(AppMotion.exit(reduceMotion), value: status)
        }
        .frame(minWidth: PrismPaneLayout.recognizedText.minimum.width, minHeight: PrismPaneLayout.recognizedText.minimum.height)
        .ignoresSafeArea(.container, edges: .top)
        .task(id: reading.feedback.attempt) {
            guard reading.feedback.status == .copied else { return }
            let attempt = reading.feedback.attempt
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !Task.isCancelled else { return }
            reading.feedback.dismissSuccess(for: attempt)
        }
    }

    private func copyAll() {
        reading.copyAll(in: result, using: onCopyText)
    }

    private func readingPane(text: String) -> some View {
        GeometryReader { space in
            VStack(spacing: 0) {
                // QR / Barcode Action Strip if detected
                if !result.barcodes.isEmpty {
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(result.barcodes.enumerated()), id: \.offset) { index, payload in
                                OCRBarcodeActions(index: index, payload: payload, status: reading.feedback.status(for: index)) {
                                    reading.feedback.copy(payload, barcodeIndex: index, using: onCopyText)
                                }
                            }
                        }
                    }
                    .frame(height: result.barcodes.count == 1 || space.size.height < 224 ? 40 : 84)
                    .scrollBounceBehavior(.basedOnSize)
                    .padding(.horizontal, 12).padding(.top, 9)
                }
                RecognizedTextScrollView(text: text, usesMonospace: reading.mode == .preserveIndentation)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(.rect(cornerRadius: 15))
                HStack(spacing: 8) {
                    Text(OCRResultHeader.summary(for: text)).monospacedDigit().foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if reading.feedback.status == .failed {
                        Label(reading.feedback.barcodeIndex == nil ? "未复制" : "码值未复制", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(AppPanelStyle.error).fixedSize()
                    }
                }
                .font(.callout.weight(.medium)).padding(.horizontal, 22)
                .frame(height: 40).padding(.bottom, 4)
            }
        }
    }
}

struct OCRCopyAction: View {
    let status: OCRCopyStatus
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(status.title, systemImage: status.symbol)
                .font(.system(size: 14, weight: .semibold)).fixedSize().frame(width: 86)
        }
        .buttonStyle(OpticalActionStyle(.primary, height: 35, inset: 13, radius: 18))
        .accessibilityIdentifier("ocr.copyAll")
        .accessibilityLabel(status == .failed ? "重试复制全部识别文字" : "复制全部识别文字")
        .accessibilityValue(status == .failed ? "复制失败，请重试" : status.title)
        .help(status == .failed ? "复制失败，点击重试" : "复制当前格式的全部文字")
    }
}

private struct OCRBarcodeActions: View {
    let index: Int
    let payload: String
    let status: OCRCopyStatus
    let copy: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "qrcode.viewfinder").foregroundStyle(AppPanelStyle.opticalHighlightText)
            Text(payload).font(.system(size: 12, design: .monospaced))
                .lineLimit(1).truncationMode(.middle).help(payload)
            Spacer(minLength: 0)
            if let url = URL(string: payload), let scheme = url.scheme?.lowercased(),
               ["http", "https", "mailto"].contains(scheme) {
                Button("打开链接") { NSWorkspace.shared.open(url) }
                    .buttonStyle(.borderless).fixedSize().help(payload)
            }
            Button(status == .ready ? "复制码值" : status.title, action: copy)
                .buttonStyle(PanelNeutralButtonStyle()).fixedSize()
                .accessibilityLabel("复制第 \(index + 1) 个码值")
                .accessibilityValue(status == .failed ? "复制失败，请重试" : (status == .copied ? "已复制" : ""))
        }
        .padding(.horizontal, 10).frame(height: 40)
        .background(AppPanelStyle.controlFill, in: .rect(cornerRadius: 9))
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
        textView.textContainerInset = CGSize(width: 22, height: 16)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.setAccessibilityLabel("识别出的文字")
        scroll.documentView = textView
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        PanelScrollAppearance.configure(scroll)
        guard let textView = scroll.documentView as? NSTextView else { return }
        let font: NSFont = usesMonospace ? .monospacedSystemFont(ofSize: 16, weight: .regular)
                                         : .systemFont(ofSize: 16, weight: .regular)
        // Never replace the selected range or scroll position for a copy status change.
        guard textView.font != font || textView.string != text else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 8
        textView.defaultParagraphStyle = paragraph
        textView.font = font
        textView.textColor = .labelColor
        textView.string = text
        textView.textStorage?.addAttribute(.paragraphStyle, value: paragraph,
                                           range: NSRange(location: 0, length: text.utf16.count))
    }
}
