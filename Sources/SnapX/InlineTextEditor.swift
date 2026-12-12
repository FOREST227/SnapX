import AppKit
import Carbon.HIToolbox
import SwiftUI

struct InlineTextEditor: NSViewRepresentable {
    @Binding var text: String
    var fontSize: CGFloat
    var fontWeight: NSFont.Weight
    var isItalic: Bool
    var isUnderline: Bool
    var textColor: NSColor
    var focused: Bool
    var onCommit: () -> Void
    var onEscape: () -> Void
    var onHeightChange: (CGFloat) -> Void = { _ in }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = InlineTextScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true

        let textView = InlineTextView()
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isRichText = false
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false

        scrollView.documentView = textView

        context.coordinator.textView = textView
        context.coordinator.scrollView = scrollView
        scrollView.onLayout = { [weak coordinator = context.coordinator] in coordinator?.updateTextSize() }
        textView.onCommit = { [weak coordinator = context.coordinator] in coordinator?.parent.onCommit() }
        textView.wantsKeyboardFocus = focused

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.parent = self

        // Focus immediately when attached; retain native IME ownership during composition.
        (textView as? InlineTextView)?.wantsKeyboardFocus = focused
        guard !textView.hasMarkedText() else { return }
        let style = Style(fontSize: fontSize, weight: fontWeight, italic: isItalic, underline: isUnderline, color: textColor)
        let styleChanged = context.coordinator.appliedStyle != style
        let replacedText = textView.string != text
        if styleChanged || replacedText {
            let selection = textView.selectedRange()
            let font = TextAnnotationLayout.makeFont(size: fontSize, weight: fontWeight, isItalic: isItalic)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: textColor, .paragraphStyle: paragraph,
            ]
            if isUnderline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            textView.textStorage?.beginEditing()
            if styleChanged {
                textView.font = font
                textView.textColor = textColor
                textView.defaultParagraphStyle = paragraph
            }
            if replacedText { textView.string = text }
            textView.typingAttributes = attrs
            textView.textStorage?.setAttributes(attrs, range: NSRange(location: 0, length: textView.string.utf16.count))
            textView.textStorage?.endEditing()
            if replacedText {
                textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
            } else if selection.location <= textView.string.utf16.count {
                textView.setSelectedRange(NSRange(
                    location: selection.location,
                    length: min(selection.length, textView.string.utf16.count - selection.location)
                ))
            }
            context.coordinator.appliedStyle = style
            context.coordinator.needsTextMeasurement = true
        }
        context.coordinator.updateTextSize()
    }

    struct Style: Equatable {
        let fontSize: CGFloat
        let weight: NSFont.Weight
        let italic: Bool
        let underline: Bool
        let color: NSColor
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineTextEditor
        weak var textView: NSTextView?
        weak var scrollView: NSScrollView?
        var appliedStyle: Style?
        var needsTextMeasurement = true

        private var reportedHeight: CGFloat = 0
        private var measuredHeight: CGFloat = 0
        private var measuredWidth: CGFloat = 0
        private var isMeasuring = false
        private var heightNotificationScheduled = false

        init(_ parent: InlineTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            needsTextMeasurement = true
            updateTextSize()
        }

        func textDidBeginEditing(_ notification: Notification) {}
        func textDidEndEditing(_ notification: Notification) {}
        func textShouldEndEditing(_ textView: NSText) -> Bool { true }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                return false
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onEscape()
                return true
            }
            return false
        }

        func updateTextSize() {
            guard !isMeasuring, let textView, let scrollView, let container = textView.textContainer,
                  let manager = textView.layoutManager else { return }
            isMeasuring = true
            defer { isMeasuring = false }
            let width = max(24, scrollView.contentSize.width)
            if abs(width - measuredWidth) > 0.5 || abs(textView.frame.width - width) > 0.5
                || abs(container.containerSize.width - width) > 0.5 {
                // Establish the native view width before measuring. On older
                // AppKit, widthTracksTextView invalidates wrapping when the
                // frame changes; measuring first would cache a one-line height.
                textView.setFrameSize(NSSize(
                    width: width,
                    height: max(textView.frame.height, scrollView.contentSize.height)
                ))
                container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
                measuredWidth = container.containerSize.width
                needsTextMeasurement = true
            }
            if needsTextMeasurement {
                manager.ensureLayout(for: container)
                measuredHeight = max(parent.fontSize * 1.25 + 4, ceil(manager.usedRect(for: container).height) + 4)
                needsTextMeasurement = false
            }
            let size = NSSize(width: width, height: max(measuredHeight, scrollView.contentSize.height))
            if textView.frame.size != size { textView.setFrameSize(size) }
            if abs(measuredHeight - reportedHeight) > 0.5 {
                reportedHeight = measuredHeight
                guard !heightNotificationScheduled else { return }
                heightNotificationScheduled = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.heightNotificationScheduled = false
                    self.parent.onHeightChange(self.reportedHeight)
                }
            }
        }
    }
}

private final class InlineTextScrollView: NSScrollView {
    var onLayout: (() -> Void)?
    override func layout() {
        super.layout()
        onLayout?()
    }
}

private final class InlineTextView: NSTextView {
    var onCommit: (() -> Void)?
    var wantsKeyboardFocus = false { didSet { focusIfNeeded() } }

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusIfNeeded()
    }

    private func focusIfNeeded() {
        guard wantsKeyboardFocus, let window, window.firstResponder !== self else { return }
        window.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Return), event.modifierFlags.contains(.command), !hasMarkedText() {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }
}
