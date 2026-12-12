import AppKit
import CoreGraphics
import SwiftUI
import XCTest
@testable import SnapX

final class OpticalGlassUpgradeTests: XCTestCase {
    @MainActor
    func testStepCounterAutoIncrementsAndUndoRestoresSequence() throws {
        let baseImage = Self.makeSolidImage(size: CGSize(width: 240, height: 160), color: .black)
        let vm = ScreenshotEditorViewModel(image: baseImage)

        XCTAssertEqual(vm.nextStepNumber, 1)
        vm.addStepCounter(at: CGPoint(x: 40, y: 40))
        XCTAssertEqual(vm.nextStepNumber, 2)
        vm.addStepCounter(at: CGPoint(x: 100, y: 80))
        XCTAssertEqual(vm.nextStepNumber, 3)

        vm.undoLastAnnotation()
        XCTAssertEqual(vm.nextStepNumber, 2, "Undoing step ② must restore nextStepNumber back to 2")

        let rendered = try vm.renderedImage()
        XCTAssertEqual(rendered.size, baseImage.size)
        XCTAssertNotNil(rendered.cgImageRepresentation)
    }

    @MainActor
    func testPasteboardCardRendererHandlesHexColorAndCodeSnippet() throws {
        let parsedShort = try XCTUnwrap(PasteboardCardRenderer.parseHexColor("#38F"))
        XCTAssertEqual(parsedShort.normalizedHex, "#3388FF")

        let parsedFull = try XCTUnwrap(PasteboardCardRenderer.parseHexColor("#0369A1"))
        XCTAssertEqual(parsedFull.normalizedHex, "#0369A1")
        let swatchCard = try XCTUnwrap(PasteboardCardRenderer.renderColorSwatchCard(hex: parsedFull.normalizedHex, color: parsedFull.color))
        XCTAssertGreaterThanOrEqual(swatchCard.size.width, 200)

        let codeCard = try XCTUnwrap(PasteboardCardRenderer.renderTextCard(text: "func snap() {\n    print(\"Optical Glass\")\n}"))
        XCTAssertGreaterThanOrEqual(codeCard.size.width, 200)
        XCTAssertGreaterThanOrEqual(codeCard.size.height, 60)
    }

    @MainActor
    func testInPlacePinMorphExpandsOutwardByExactRimWidthAndLocksBitmapCoordinates() throws {
        _ = NSApplication.shared
        let image = Self.makeSolidImage(size: CGSize(width: 300, height: 180), color: .systemBlue)
        let sourceRect = CGRect(x: 220, y: 260, width: 300, height: 180)

        let controller = PinnedScreenshotWindowController(
            image: image,
            sourceRect: sourceRect,
            rimStyle: .adaptive,
            initialOpacity: 0.9,
            onClose: { _ in }
        )
        defer { controller.close() }

        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(window.frame, sourceRect.insetBy(dx: -8, dy: -8), "8pt adaptive sticker rim must expand outward so bitmap stays at 0pt offset")
        XCTAssertEqual(window.alphaValue, 0.9, accuracy: 0.001, "In-place morph must start at target opacity without 0->1 dip")

        // Switching from 8pt adaptive rim to 1pt frameless contracts symmetrically around the exact same image rect
        controller.setRimStyle(.frameless)
        XCTAssertEqual(window.frame, sourceRect.insetBy(dx: -1, dy: -1))

        // Switching to explicit dark obsidian 8pt rim expands back out to exact -8pt
        controller.setRimStyle(.obsidianDark)
        XCTAssertEqual(window.frame, sourceRect.insetBy(dx: -8, dy: -8))
    }

    @MainActor
    func testOptionKeyTemporarilyWakesPassthroughPinAndCommandScrollAdjustsOpacity() throws {
        _ = NSApplication.shared
        let image = Self.makeSolidImage(size: CGSize(width: 240, height: 160), color: .darkGray)
        let controller = PinnedScreenshotWindowController(
            image: image,
            rimStyle: .porcelainLight,
            initialOpacity: 1.0,
            onClose: { _ in }
        )
        defer { controller.close() }
        controller.showWindow(nil)

        let window = try XCTUnwrap(controller.window)
        window.contentView?.layoutSubtreeIfNeeded()
        controller.setMousePassthrough(true)
        XCTAssertTrue(window.ignoresMouseEvents)

        // Holding Option temporarily suspends mouse passthrough so user can drag / right-click / exit passthrough
        controller.setOptionTemporaryWake(true)
        XCTAssertFalse(window.ignoresMouseEvents, "Holding Option must wake passthrough pin to prevent desktop deadlock")

        controller.setOptionTemporaryWake(false)
        XCTAssertTrue(window.ignoresMouseEvents, "Releasing Option restores passthrough state")

        // Command + Scroll adjusts individual pin opacity
        func findCanvas(_ view: NSView) -> HistoryImageCanvas? {
            if let canvas = view as? HistoryImageCanvas { return canvas }
            return view.subviews.lazy.compactMap { findCanvas($0) }.first
        }
        let canvas = try XCTUnwrap(findCanvas(XCTUnwrap(window.contentView)))
        canvas.scrollWheel(with: CommandScrollMockEvent(deltaY: -5))
        XCTAssertLessThan(window.alphaValue, 1.0)
        XCTAssertGreaterThanOrEqual(window.alphaValue, 0.25)
    }

    @MainActor
    func testScreenshotHistoryPersistsAcrossReloadAndPrivacyToggleWipesDisk() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SnapXHistoryPersistenceTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let history1 = ScreenshotHistory(storageDirectory: tempDir, isPersistenceEnabled: true)
        let img = Self.makeSolidImage(size: CGSize(width: 120, height: 80), color: .systemTeal)
        let addedID = history1.add(img)

        // Allow background PNG compression + disk write to complete
        await history1.waitForPersistence()

        let reloaded = ScreenshotHistory(storageDirectory: tempDir, isPersistenceEnabled: true)
        XCTAssertEqual(reloaded.items.count, 1)
        XCTAssertEqual(reloaded.items.first?.id, addedID)
        XCTAssertEqual(reloaded.items.first?.image.size.width ?? 0, 120, accuracy: 0.5)

        // Toggling privacy memory-only mode deletes on-disk directory while preserving current session items
        reloaded.setDiskPersistenceEnabled(false)
        await reloaded.waitForPersistence()
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempDir.path))
        XCTAssertEqual(reloaded.items.count, 1)
    }

    @MainActor
    func testOpticalLoupeSamplesExactPixelAndAppliesEdgeFlipHysteresis() throws {
        let loupe = OpticalLoupeView(frame: .zero)
        let container = CGRect(x: 0, y: 0, width: 800, height: 600)
        let cgImage = try XCTUnwrap(Self.makeSolidImage(size: CGSize(width: 800, height: 600), color: NSColor(srgbRed: 3.0 / 255, green: 105.0 / 255, blue: 161.0 / 255, alpha: 1)).cgImageRepresentation)

        loupe.update(at: CGPoint(x: 200, y: 200), in: container, frozenImage: cgImage)
        XCTAssertFalse(loupe.isHidden)
        XCTAssertEqual(loupe.currentSample?.hexString, "#0369A1")
        XCTAssertGreaterThan(loupe.frame.minX, 200, "Loupe starts to the bottom-right of cursor")

        // Move near right edge (< 172pt margin) -> flips left of cursor
        loupe.update(at: CGPoint(x: 700, y: 200), in: container, frozenImage: cgImage)
        XCTAssertLessThan(loupe.frame.minX, 700, "Loupe must flip left near right screen edge")

        // Move slightly back into dead-zone (margin ~190pt, < 236pt restore threshold) -> stays left without oscillating!
        loupe.update(at: CGPoint(x: 610, y: 200), in: container, frozenImage: cgImage)
        XCTAssertLessThan(loupe.frame.minX, 610, "Dead-zone hysteresis must prevent flip-flop oscillation")
    }

    @MainActor
    func testOpticalLoupeRedrawsColorAndCoordinateReadoutsAtScreenEdges() throws {
        _ = NSApplication.shared
        let loupe = OpticalLoupeView(frame: .zero)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        func bitmap(_ width: Int, _ height: Int) throws -> CGContext {
            try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: space, bitmapInfo: format))
        }
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        let source = try bitmap(16, 12)
        source.setFillColor(NSColor.black.cgColor)
        source.fill(CGRect(x: 0, y: 0, width: 16, height: 12))
        source.setFillColor(NSColor.white.cgColor)
        source.fill(CGRect(x: 8, y: 0, width: 8, height: 12))
        let image = try XCTUnwrap(source.makeImage())

        let output = try bitmap(Int(loupe.bounds.width), Int(loupe.bounds.height))
        output.translateBy(x: 0, y: loupe.bounds.height)
        output.scaleBy(x: 1, y: -1)
        let bytes = try XCTUnwrap(output.data).assumingMemoryBound(to: UInt8.self)
        func hasText(x: Range<Int>, y: Range<Int>) -> Bool {
            y.contains { row in x.contains { col in bytes[row * output.bytesPerRow + col * 4] > 100 } }
        }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: output, flipped: true)

        for i in 0..<64 {
            let left = i.isMultiple(of: 2)
            let point = left ? CGPoint.zero : CGPoint(x: bounds.maxX, y: bounds.maxY)
            loupe.update(at: point, in: bounds, frozenImage: image)
            let sample = try XCTUnwrap(loupe.currentSample)
            XCTAssertEqual(sample.hexString, left ? "#000000" : "#FFFFFF")
            XCTAssertEqual(sample.p3R, left ? 0 : 1, accuracy: 0.01)
            XCTAssertEqual(sample.pixelX, left ? 0 : 15)
            XCTAssertEqual(sample.pixelY, left ? 0 : 11)

            output.clear(loupe.bounds)
            loupe.draw(loupe.bounds)
            let y = Int(OpticalLoupeView.readoutRect.minY)
            XCTAssertTrue(hasText(x: 40..<106, y: (y + 8)..<(y + 26)), "HEX")
            XCTAssertTrue(hasText(x: 115..<148, y: (y + 11)..<(y + 26)), "sRGB")
            XCTAssertTrue(hasText(x: 14..<150, y: (y + 33)..<(y + 49)), "Centered pixel coordinates")
        }
        loupe.update(at: .zero, in: bounds, frozenImage: nil)
        XCTAssertNil(loupe.currentSample)
        XCTAssertTrue(loupe.isHidden)
    }

    @MainActor
    func testRenderLiveOpticalGlassSnapshotsIfRequested() throws {
        guard let outPath = ProcessInfo.processInfo.environment["SNAPX_SNAPSHOT_OUT_DIR"], !outPath.isEmpty else {
            return
        }
        _ = NSApplication.shared
        let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func snapshot<V: View>(_ view: V, size: CGSize, dark: Bool, filename: String) throws {
            let appearanceName: NSAppearance.Name = dark ? .darkAqua : .aqua
            let staged = ZStack {
                LinearGradient(
                    colors: dark
                        ? [Color(red: 0.06, green: 0.14, blue: 0.28),
                           Color(red: 0.08, green: 0.26, blue: 0.38),
                           Color(red: 0.14, green: 0.11, blue: 0.28)]
                        : [Color(red: 0.80, green: 0.90, blue: 0.99),
                           Color(red: 0.88, green: 0.94, blue: 1.0),
                           Color(red: 0.85, green: 0.88, blue: 0.98)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(Color.cyan.opacity(dark ? 0.34 : 0.42))
                    .frame(width: 240, height: 240)
                    .blur(radius: 44)
                    .offset(x: -size.width * 0.22, y: -size.height * 0.20)
                Circle()
                    .fill(Color.indigo.opacity(dark ? 0.32 : 0.28))
                    .frame(width: 220, height: 220)
                    .blur(radius: 48)
                    .offset(x: size.width * 0.25, y: size.height * 0.22)
                view
            }
            .environment(\.colorScheme, dark ? .dark : .light)

            let host = NSHostingView(rootView: staged)
            let window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearanceName)
            window.contentView = host
            defer { window.close() }
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try SnapshotEvidence.write(rep, to: outDir.appendingPathComponent(filename))
        }

        let state = AppState()
        defer { state.tearDown() }

        // 1. Wide Tabbed Optical Glass Settings (668x488)
        try snapshot(
            SettingsView(appState: state, windowControlsInset: 36, usesGlassWindowChrome: true, usesTabbedToolbarLayout: true, fixedWidth: nil),
            size: CGSize(width: 668, height: 488),
            dark: true,
            filename: "live_settings_dark.png"
        )

        // 2. Native macOS 26 MenuBar Content
        try SnapshotEvidence.menu(state, scheme: .dark, to: outDir.appendingPathComponent("live_menubar_dark.png"))

        // 3. Two-Layer Non-Jumping Editor Capsules (Row 1 + Row 2)
        let vm = ScreenshotEditorViewModel(image: Self.makeSolidImage(size: CGSize(width: 480, height: 240), color: .darkGray))
        vm.selectedColor = .blue
        try snapshot(
            VStack(alignment: .leading, spacing: 8) {
                ScreenshotEditorToolbarView(
                    viewModel: vm,
                    onSelectTool: { _ in },
                    onUndo: {},
                    onExtractText: {},
                    onSave: {},
                    onPin: {},
                    onClose: {},
                    onDone: {}
                )
                ScreenshotEditorSecondaryCapsuleView(
                    viewModel: vm,
                    hasActiveTextDraft: false,
                    onCommitTextDraft: {}
                )
            }
            .padding(24),
            size: CGSize(width: 710, height: 148),
            dark: true,
            filename: "live_editor_toolbar_dark.png"
        )

        // 4. OCR Floating Panel
        let ocrResult = VisionOCRResult(
            indentedText: "let loupe = OpticalGlassLoupe(zoom: 8)\n    loupe.sampleColor(space: .sRGB)\n// 松手即自动复制并滑出快捷卡片",
            mergedParagraphText: "let loupe = OpticalGlassLoupe(zoom: 8) loupe.sampleColor(space: .sRGB) // 松手即自动复制并滑出快捷卡片",
            barcodes: []
        )
        try snapshot(
            RecognizedTextView(result: ocrResult, onCopyText: { _ in true }),
            size: CGSize(width: 620, height: 300),
            dark: true,
            filename: "live_ocr_dark.png"
        )
    }

    private static func makeSolidImage(size: CGSize, color: NSColor) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        color.setFill()
        NSBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
        image.unlockFocus()
        return image
    }
}

private final class CommandScrollMockEvent: NSEvent {
    private let dy: CGFloat
    init(deltaY: CGFloat) {
        self.dy = deltaY
        super.init()
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override var hasPreciseScrollingDeltas: Bool { false }
    override var scrollingDeltaY: CGFloat { dy }
    override var scrollingDeltaX: CGFloat { 0 }
    override var modifierFlags: NSEvent.ModifierFlags { [.command] }
    override var phase: NSEvent.Phase { [] }
    override var momentumPhase: NSEvent.Phase { [] }
}
