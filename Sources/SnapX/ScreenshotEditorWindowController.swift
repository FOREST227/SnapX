import SnapXCore
import AppKit
import Carbon.HIToolbox
import SwiftUI
import Vision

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

    init(
        image: NSImage,
        sourceRect: CGRect?,
        cropInfo: ScreenshotEditorCropInfo? = nil,
        existingWindow: NSWindow? = nil,
        textPasteboard: NSPasteboard = AppResources.clipboard,
        onPin: @escaping (NSImage) -> Void,
        onPinInPlace: ((NSImage, CGRect) -> Void)? = nil,
        onCopy: @escaping (NSImage) -> Bool,
        onSave: ((NSImage) -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        viewModel = ScreenshotEditorViewModel(image: image, cropInfo: cropInfo)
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
        cancelTextExtraction()
        super.close()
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
        let hostingView = ScreenshotEditorHostingView(rootView: rootView)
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
            if self.viewModel.hasActiveTextDraft { return event }

            if event.keyCode == UInt16(kVK_Escape) {
                if self.viewModel.isColorPalettePresented {
                    self.viewModel.isColorPalettePresented = false
                } else {
                    self.close()
                }
                return nil
            }

            if event.keyCode == UInt16(kVK_Return) {
                self.completeEditing()
                return nil
            }

            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let isUndo = flags == [.command] && event.keyCode == UInt16(kVK_ANSI_Z)
            let isRedo = (flags == [.command] && event.keyCode == UInt16(kVK_ANSI_Y))
                || (flags == [.command, .shift] && event.keyCode == UInt16(kVK_ANSI_Z))
            if isUndo || isRedo {
                if isUndo {
                    self.viewModel.undoLastAnnotation()
                } else {
                    self.viewModel.redoLastAnnotation()
                }
                return nil
            }

            if flags.isEmpty, event.keyCode == UInt16(kVK_ANSI_P) {
                self.pinImage()
                return nil
            }

            if let character = event.charactersIgnoringModifiers,
               let tool = ScreenshotEditorTool.allCases.first(where: { $0.shortcutKey == character }) {
                self.viewModel.activeTool = tool
                return nil
            }

            return event
        }
    }

    private func checkedOutput() -> NSImage? {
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
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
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
        guard verdict != .discard else { return }
        guard verdict == .mayWrite, PasteboardHelper.copyText(result.primaryClipboardText, to: textPasteboard) else {
            viewModel.showToast("剪贴板未改动，请手动复制")
            RecognizedTextPresenter.present(result: result, parentWindow: window)
            return
        }
        viewModel.showToast(result.barcodes.isEmpty ? "文字已复制到剪贴板" : "已识别文字与二维码")
        RecognizedTextPresenter.present(result: result, parentWindow: window)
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
        let toolbarWidth: CGFloat = min(ScreenshotEditorToolbarMetrics.contentWidth, visibleFrame.width - 24)
        let toolbarHeight: CGFloat = ScreenshotEditorToolbarMetrics.height
        let toolbarSpacing: CGFloat = 14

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

        let toolbarGlobalRect = resolvedToolbarGlobalRect(
            imageRect: imageGlobalRect,
            visibleFrame: visibleFrame,
            toolbarWidth: toolbarWidth,
            toolbarHeight: toolbarHeight,
            spacing: toolbarSpacing,
            margin: outerMargin
        )

        return ScreenshotEditorLayout(
            screenFrame: screenFrame,
            screenSize: screenFrame.size,
            imageRect: ScreenGeometry.screenLocalFlippedRect(fromCocoaGlobalRect: imageGlobalRect, in: screenFrame),
            toolbarRect: ScreenGeometry.screenLocalFlippedRect(fromCocoaGlobalRect: toolbarGlobalRect, in: screenFrame),
            displayScale: max(displayScale, 0.01)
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

    private static func resolvedToolbarGlobalRect(
        imageRect: CGRect,
        visibleFrame: CGRect,
        toolbarWidth: CGFloat,
        toolbarHeight: CGFloat,
        spacing: CGFloat,
        margin: CGFloat
    ) -> CGRect {
        let x = clampedAxis(
            imageRect.midX - (toolbarWidth / 2),
            minBound: visibleFrame.minX + margin,
            maxBound: visibleFrame.maxX - toolbarWidth - margin
        )

        let belowY = imageRect.minY - toolbarHeight - spacing
        let outerSubReserve = ScreenshotEditorToolbarMetrics.maxOuterSubBubbleHeight
        // Prefer below selection when full outer-track sub-capsule fits without clipping behind Dock
        if belowY - outerSubReserve >= visibleFrame.minY + margin {
            return CGRect(x: x, y: belowY, width: toolbarWidth, height: toolbarHeight).integral
        }

        let aboveY = imageRect.maxY + spacing
        if aboveY + toolbarHeight + outerSubReserve <= visibleFrame.maxY - margin {
            return CGRect(x: x, y: aboveY, width: toolbarWidth, height: toolbarHeight).integral
        }

        if belowY >= visibleFrame.minY + margin {
            return CGRect(x: x, y: belowY, width: toolbarWidth, height: toolbarHeight).integral
        }

        if aboveY + toolbarHeight <= visibleFrame.maxY - margin {
            return CGRect(x: x, y: aboveY, width: toolbarWidth, height: toolbarHeight).integral
        }

        let fallbackY = clampedAxis(
            visibleFrame.minY + margin,
            minBound: visibleFrame.minY + margin,
            maxBound: visibleFrame.maxY - toolbarHeight - margin
        )
        return CGRect(x: x, y: fallbackY, width: toolbarWidth, height: toolbarHeight).integral
    }

    private static func clampedAxis(_ value: CGFloat, minBound: CGFloat, maxBound: CGFloat) -> CGFloat {
        let resolvedMaxBound = max(minBound, maxBound)
        return min(max(value, minBound), resolvedMaxBound)
    }
}

private final class ScreenshotEditorHostingView<Content: View>: NSHostingView<Content> {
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
}
