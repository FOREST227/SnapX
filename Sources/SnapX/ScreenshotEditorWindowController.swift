import SnapXCore
import AppKit
import Carbon.HIToolbox
import SwiftUI
import Vision

enum EditorShortcut: Equatable {
    case close, copy, pin, undo, redo, tool(ScreenshotEditorTool), consume

    /// A text client owns all keys during composition. Swallow a blocked action instead of
    /// letting AppKit forward it to the default button or replaying it when a drag finishes.
    static func resolve(_ event: NSEvent, editingText: Bool, pointerBusy: Bool) -> Self? {
        guard !editingText else { return nil }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad])
        let code = event.keyCode
        if flags.isEmpty, code == UInt16(kVK_Escape) { return .close }
        if flags == .command, code == UInt16(kVK_ANSI_Z) { return pointerBusy ? .consume : .undo }
        if (flags == .command && code == UInt16(kVK_ANSI_Y)) ||
            (flags == [.command, .shift] && code == UInt16(kVK_ANSI_Z)) {
            return pointerBusy ? .consume : .redo
        }
        guard flags.isEmpty else { return nil }
        let blocked = pointerBusy || event.isARepeat
        if code == UInt16(kVK_Return) || code == UInt16(kVK_ANSI_KeypadEnter) { return blocked ? .consume : .copy }
        if code == UInt16(kVK_ANSI_P) { return blocked ? .consume : .pin }
        if let tool = ScreenshotEditorTool.allCases.first(where: { $0.shortcutKey == event.charactersIgnoringModifiers }) {
            return blocked ? .consume : .tool(tool)
        }
        return nil
    }
}

@MainActor
final class ScreenshotEditorWindowController: NSWindowController, NSWindowDelegate {
    private let viewModel: ScreenshotEditorViewModel
    private let onPin: (NSImage) -> Void
    private let onPinInPlace: ((NSImage, CGRect) -> Void)?
    private let onCopy: (NSImage) -> Bool
    private let onSave: ((NSImage) -> Void)?
    private let onClose: () -> Void
    private let textPasteboard: NSPasteboard
    private let layout: ScreenshotEditorLayout
    private var keyMonitor: Any?
    private var extractionTask: Task<Void, Never>?
    private var isFinishing = false

    init(
        image: NSImage,
        sourceRect: CGRect?,
        cropInfo: ScreenshotEditorCropInfo? = nil,
        quickCopyResult: QuickAccessCopyResult? = nil,
        existingWindow: NSWindow? = nil,
        textPasteboard: NSPasteboard = AppResources.clipboard,
        onPin: @escaping (NSImage) -> Void,
        onPinInPlace: ((NSImage, CGRect) -> Void)? = nil,
        onCopy: @escaping (NSImage) -> Bool,
        onSave: ((NSImage) -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        viewModel = ScreenshotEditorViewModel(image: image, cropInfo: cropInfo, quickCopyResult: quickCopyResult)
        self.onPin = onPin
        self.onPinInPlace = onPinInPlace
        self.onCopy = onCopy
        self.onSave = onSave
        self.onClose = onClose
        self.textPasteboard = textPasteboard
        layout = Self.makeLayout(for: image.size, sourceRect: sourceRect)

        let window = existingWindow ?? ScreenshotEditorWindow(
            contentRect: layout.screenFrame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )

        super.init(window: window)
        configureWindow(window)
        installKeyMonitor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func close() {
        isFinishing = true
        cancelTextExtraction()
        super.close()
    }

    func windowDidResignKey(_ notification: Notification) {
        // AppKit can transfer focus without delivering mouseUp to a dragged text label.
        viewModel.cancelInteraction()
    }

    private func cancelTextExtraction() {
        extractionTask?.cancel()
        extractionTask = nil
        viewModel.cancelTextExtraction()
    }

    func windowWillClose(_ notification: Notification) {
        cancelTextExtraction()
        for child in window?.childWindows ?? [] { child.close() }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        window?.contentView = nil
        window?.delegate = nil
        onClose()
    }

    private func configureWindow(_ window: NSWindow) {
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.ignoresMouseEvents = false
        window.setFrame(layout.screenFrame, display: false)

        ThemeManager.shared.applyTheme(to: window)

        let rootView = ScreenshotEditorRootView(
            viewModel: viewModel,
            layout: layout,
            allowsOnboardingHint: true,
            onClose: { [weak self] in self?.close() },
            onDone: { [weak self] in self?.completeEditing() },
            onPin: { [weak self] in self?.pinImage() },
            onSave: { [weak self] in self?.saveImageToDownloads() },
            onExtractText: { [weak self] in self?.extractTextFromImage() }
        )
        .preferredColorScheme(ThemeManager.shared.currentTheme.colorScheme)

        // A native image backing remains visible while SwiftUI prepares its first frame.
        let surface = NSImageView(frame: CGRect(origin: .zero, size: layout.screenSize))
        surface.image = viewModel.cropInfo?.fullScreenImage
        surface.imageScaling = .scaleAxesIndependently
        let hostingView = CaptureActionHostingView(rootView: rootView)
        hostingView.frame = surface.bounds
        hostingView.autoresizingMask = [.width, .height]
        surface.addSubview(hostingView)
        window.contentView = surface
        surface.layoutSubtreeIfNeeded()
        surface.displayIfNeeded()
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.window?.isKeyWindow == true else { return event }

            // NSTextView and the input method own all keys while typing, including
            // candidate numbers, Escape, Return, and text undo/redo.
            guard !self.isFinishing, let command = EditorShortcut.resolve(
                event, editingText: self.viewModel.hasActiveTextDraft,
                pointerBusy: self.viewModel.pointerInteraction != nil || NSEvent.pressedMouseButtons & 1 != 0
            ) else { return event }
            switch command {
            case .close: self.close()
            case .copy: self.completeEditing()
            case .pin: self.pinImage()
            case .undo: self.viewModel.undoLastAnnotation()
            case .redo: self.viewModel.redoLastAnnotation()
            case .tool(let tool): self.viewModel.selectTool(tool)
            case .consume: break
            }
            return nil
        }
    }

    private func checkedOutput() -> NSImage? {
        guard !isFinishing, viewModel.pointerInteraction == nil, !viewModel.hasActiveTextDraft else { return nil }
        do { return try viewModel.renderedImage() }
        catch {
            viewModel.showToast("标注合成失败，未输出图片。请重试。", kind: .warning)
            return nil
        }
    }

    private func completeEditing() {
        guard let image = checkedOutput() else { return }
        guard onCopy(image) else {
            viewModel.showToast("复制失败，请重试", kind: .warning)
            return
        }
        close()
    }

    private func pinImage() {
        guard let image = checkedOutput() else { return }
        guard onCopy(image) else {
            viewModel.showToast("复制失败，请重试", kind: .warning)
            return
        }
        isFinishing = true
        let localRect = viewModel.editorCropRect == .zero ? layout.imageRect : viewModel.editorCropRect
        let cocoaGlobalImageRect = ScreenGeometry.cocoaGlobalRect(
            fromScreenLocalFlippedRect: localRect,
            in: layout.screenFrame
        )
        if let onPinInPlace {
            // Order the pin window front at exact 1:1 bitmap coordinates BEFORE fading out editor backdrop (zero dip!)
            onPinInPlace(image, cocoaGlobalImageRect)
            fadeOutAndClose()
        } else {
            onPin(image)
            close()
        }
    }

    private func fadeOutAndClose() {
        guard let window, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            close()
            return
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            AppMotion.Phase.exit.apply(to: ctx)
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                self?.close()
            }
        })
    }

    private func saveImageToDownloads() {
        do {
            guard let image = checkedOutput() else { return }
            let url = try ScreenshotEditorFileIO.saveImageToDownloads(image)
            onSave?(image)
            viewModel.showToast("已保存到 \(url.lastPathComponent)")
        } catch {
            NSSound.beep()
            viewModel.showToast("保存失败", kind: .warning)
        }
    }

    func extractTextFromImage() {
        guard !viewModel.isExtractingText else { return }

        guard let image = checkedOutput() else { return }
        guard let cgImage = image.cgImageRepresentation else {
            NSSound.beep()
            viewModel.showToast("无法提取文字", kind: .warning)
            return
        }

        extractionTask?.cancel()
        let id = viewModel.beginTextExtraction()
        let job = OutputCoordinator.shared.begin(textPasteboard)
        let revision = viewModel.revision

        extractionTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let result = try VisionOCRService.recognize(cgImage: cgImage)
                guard !Task.isCancelled else { return }
                try await self?.finishTextExtraction(result: result, id: id, job: job, revision: revision)
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled, self.viewModel.ocrScan?.id == id else { return }
                    self.extractionTask = nil
                    self.viewModel.cancelTextExtraction()
                    NSSound.beep()
                    self.viewModel.showToast("提取失败：\(error.localizedDescription)", kind: .warning, duration: 8)
                }
            }
        }
    }

    private func finishTextExtraction(result: VisionOCRResult, id: UUID, job: CopyIntent.Job, revision: UInt64) async throws {
        guard viewModel.ocrScan?.id == id else { return }
        guard try await viewModel.finishTextExtractionScan(
            id: id,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        ) else { return }
        extractionTask = nil
        guard !result.isEmpty else {
            NSSound.beep()
            viewModel.showToast("未识别到文字或二维码", kind: .warning)
            return
        }
        guard viewModel.revision == revision else { return }
        let verdict = OutputCoordinator.shared.finish(job, on: textPasteboard)
        guard let status = RecognizedTextPresenter.automaticCopyStatus(for: result, verdict: verdict, write: {
            PasteboardHelper.copyText($0, to: textPasteboard)
        }) else { return }
        switch status {
        case .ready: viewModel.showToast("剪贴板已变化，请手动复制", kind: .warning)
        case .failed: viewModel.showToast("未能复制，请在提字窗口重试", kind: .warning)
        case .copied: viewModel.showToast(result.indentedText.isEmpty ? "码值已复制到剪贴板" : "文字已复制到剪贴板")
        }
        RecognizedTextPresenter.present(result: result, parentWindow: window, initialCopyStatus: status)
    }

    private static func makeLayout(for imageSize: CGSize, sourceRect: CGRect?) -> ScreenshotEditorLayout {
        let screens = NSScreen.screens
        let preferred = sourceRect.flatMap { rect in
            ImageGeometry.preferredDisplay(for: rect, among: screens.map { ($0.displayID, $0.frame) })
        }
        let targetScreen = screens.first { $0.displayID == preferred } ?? NSScreen.main ?? screens.first
        // The last display can disappear during a handoff. Avoid indexing
        // an empty list while AppKit is rebuilding its screen configuration.
        let fallback = CGRect(origin: .zero, size: CGSize(width: max(800, imageSize.width),
                                                         height: max(600, imageSize.height)))
        let screenFrame = targetScreen?.frame ?? fallback
        let visibleFrame = targetScreen?.visibleFrame ?? screenFrame
        let outerMargin: CGFloat = 8
        let imageGlobalRect: CGRect
        let displayScale: CGFloat

        if let sourceRect, let fitted = ImageGeometry.fit(imageSize, in: sourceRect.intersection(screenFrame)) {
            imageGlobalRect = fitted
            displayScale = imageGlobalRect.width / max(imageSize.width, 1)
        } else {
            let maxImageWidth = max(screenFrame.width - 32, 200)
            let maxImageHeight = max(screenFrame.height - 110, 140)
            let widthScale = maxImageWidth / max(imageSize.width, 1)
            let heightScale = maxImageHeight / max(imageSize.height, 1)
            let scale = min(1, widthScale, heightScale)

            let displayImageSize = CGSize(
                width: imageSize.width * scale,
                height: imageSize.height * scale
            )

            imageGlobalRect = resolvedImageGlobalRect(
                displayImageSize: displayImageSize,
                screenFrame: screenFrame,
                margin: outerMargin
            )
            displayScale = displayImageSize.width / max(imageSize.width, 1)
        }

        let visible = ScreenGeometry.screenLocalFlippedRect(fromCocoaGlobalRect: visibleFrame, in: screenFrame)
        let image = ScreenGeometry.screenLocalFlippedRect(fromCocoaGlobalRect: imageGlobalRect, in: screenFrame)
        // Prefer below selection when full outer-track sub-capsule fits without clipping behind Dock.
        let toolbar = ScreenshotEditorLayout.mainRow(for: image, in: visible.insetBy(dx: outerMargin, dy: outerMargin))
        return ScreenshotEditorLayout(
            screenFrame: screenFrame,
            screenSize: screenFrame.size,
            imageRect: image,
            toolbarRect: toolbar,
            displayScale: max(displayScale, 0.01),
            visibleRect: visible
        )
    }

    private static func resolvedImageGlobalRect(
        displayImageSize: CGSize,
        screenFrame: CGRect,
        margin: CGFloat
    ) -> CGRect {
        let origin = CGPoint(
            x: screenFrame.midX - (displayImageSize.width / 2),
            y: screenFrame.midY - (displayImageSize.height / 2)
        )

        return CGRect(
            x: clampedAxis(origin.x, minBound: screenFrame.minX + margin, maxBound: screenFrame.maxX - displayImageSize.width - margin),
            y: clampedAxis(origin.y, minBound: screenFrame.minY + margin, maxBound: screenFrame.maxY - displayImageSize.height - margin),
            width: displayImageSize.width,
            height: displayImageSize.height
        ).integral
    }

    private static func clampedAxis(_ value: CGFloat, minBound: CGFloat, maxBound: CGFloat) -> CGFloat {
        let resolvedMaxBound = max(minBound, maxBound)
        return min(max(value, minBound), resolvedMaxBound)
    }
}

/// The first click acts immediately even when an editor or a nonactivating card is in the background.
final class CaptureActionHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class ScreenshotEditorWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

struct ScreenshotEditorLayout {
    let screenFrame: CGRect
    let screenSize: CGSize
    let imageRect: CGRect
    let toolbarRect: CGRect
    let displayScale: CGFloat
    var visibleRect: CGRect? = nil
}
