import AppKit
import Carbon.HIToolbox
import SwiftUI

@MainActor
final class HistoryBrowserModel: ObservableObject {
    @Published var selection = HistorySelection()
    @Published var searchQuery = ""

    func filteredItems(from allItems: [HistoryItem]) -> [HistoryItem] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return allItems }
        let pixels = Self.normalizedSize(trimmed)
        return allItems.filter { item in
            let dateStr = item.date.formatted(date: .abbreviated, time: .standard).lowercased()
            let sizeStr: String
            if let px = item.pixelSize {
                sizeStr = "\(Int(px.width))x\(Int(px.height))"
            } else {
                sizeStr = "\(Int(item.pointSize.width))x\(Int(item.pointSize.height))"
            }
            return dateStr.contains(trimmed) || (!pixels.isEmpty && Self.normalizedSize(sizeStr).contains(pixels))
        }
    }

    static func normalizedSize(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "×", with: "x")
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "px", with: "")
            .filter { !$0.isWhitespace }
    }

    func reconcile(_ items: [HistoryItem]) { selection.reconcile(items.map(\.id)) }
    func select(_ item: HistoryItem, items: [HistoryItem]) {
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        selection.select(item.id, in: items.map(\.id), command: modifiers.contains(.command), shift: modifiers.contains(.shift))
    }
    func move(_ delta: Int, items: [HistoryItem]) { selection.move(delta, in: items.map(\.id)) }
}

@MainActor
final class HistoryWindowController: NSWindowController {
    private static var shared: HistoryWindowController?
    private weak var historyOwner: AppState?
    private let model = HistoryBrowserModel()
    private var largeWindow: NSWindow?
    private static let minimumContentSize = NSSize(width: 600, height: 400)

    init(appState: AppState) {
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        historyOwner = appState
        window.title = "截图历史"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        let host = NSHostingView(
            rootView: HistoryView(
                model: model,
                appState: appState,
                history: appState.history,
                onExpand: { [weak self] in self?.showLargePreview(appState: appState) }
            )
            .ignoresSafeArea(.container, edges: .top)
            .frame(minWidth: Self.minimumContentSize.width, minHeight: Self.minimumContentSize.height)
        )
        host.sizingOptions = [.minSize]
        host.wantsLayer = true
        host.layer?.backgroundColor = .clear
        window.contentView = AppPanelStyle.makeWindowGlassRootView(wrapping: host)
        window.contentMinSize = Self.minimumContentSize
        window.setContentSize(NSSize(width: 960, height: 640))
        window.center()
        ThemeManager.shared.applyTheme(to: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func present(appState: AppState) {
        if shared?.historyOwner !== appState {
            shared?.largeWindow?.close()
            shared?.close()
            shared = HistoryWindowController(appState: appState)
        }
        shared?.model.reconcile(appState.history.items)
        if let window = shared?.window, let size = window.contentView?.bounds.size {
            window.setContentSize(NSSize(
                width: max(size.width, minimumContentSize.width),
                height: max(size.height, minimumContentSize.height)
            ))
        }
        shared?.showWindow(nil)
        shared?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showLargePreview(appState: AppState) {
        guard model.selection.focusedID != nil else { return }
        if largeWindow == nil {
            let screen = window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
            let size = CGSize(width: min(1100, screen.width - 40), height: min(760, screen.height - 60))
            let panel = NSWindow(
                contentRect: CGRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.title = "截图预览"
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.titlebarSeparatorStyle = .none
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.isReleasedWhenClosed = false
            let host = NSHostingView(
                rootView: HistoryDetailView(
                    model: model,
                    appState: appState,
                    history: appState.history,
                    expanded: true,
                    onExpand: { [weak self] in
                        self?.largeWindow?.close()
                        self?.window?.makeKeyAndOrderFront(nil)
                    }
                )
                .ignoresSafeArea(.container, edges: .top)
                .frame(minWidth: 560, minHeight: 360)
            )
            host.sizingOptions = [.minSize]
            host.wantsLayer = true
            host.layer?.backgroundColor = .clear
            panel.contentView = AppPanelStyle.makeWindowGlassRootView(wrapping: host)
            panel.setContentSize(size)
            panel.center()
            ThemeManager.shared.applyTheme(to: panel)
            largeWindow = panel
        }
        largeWindow?.makeKeyAndOrderFront(nil)
    }
}

struct HistoryView: View {
    @State private var confirmsClear = false
    private var countLabel: String {
        if model.searchQuery.isEmpty { return "\(history.items.count) 张" }
        return "\(visibleItems.count) / \(history.items.count)"
    }
    @ObservedObject var model: HistoryBrowserModel
    let appState: AppState
    @ObservedObject var history: ScreenshotHistory
    let onExpand: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var visibleItems: [HistoryItem] {
        model.filteredItems(from: history.items)
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left Optical Glass Filmstrip Sidebar (Matches fusion_03)
            VStack(alignment: .leading, spacing: 0) {
                if history.cleaning {
                    ProgressView("正在清理历史…")
                } else if let error = history.diskError {
                    Text(error).foregroundStyle(.red)
                    if history.needsCleanup {
                        Button("重试清理") { history.retryCleanup() }
                    }
                }
                // Top Header Bar inline with window traffic lights
                ZStack {
                    SettingsWindowDragArea()
                        .accessibilityHidden(true)

                    HStack(spacing: 6) {
                        Spacer().frame(width: 68)
                        Spacer()
                        Text(countLabel)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(Color.primary.opacity(0.85))

                        Menu {
                            Button("清空全部历史", role: .destructive) {
                                confirmsClear = true
                            }
                            .disabled(history.items.isEmpty)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel("历史记录操作")
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                    .padding(.horizontal, 12)
                }
                .frame(height: 46)

                // Search by time or pixel dimensions
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("搜索时间或尺寸", text: $model.searchQuery)
                        .onExitCommand { model.searchQuery = "" }
                        .accessibilityLabel("搜索截图时间或尺寸")
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                    if !model.searchQuery.isEmpty {
                        Button {
                            model.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空搜索")
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(AppPanelStyle.controlFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(AppPanelStyle.controlBorder, lineWidth: 0.9)
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

                Rectangle()
                    .fill(AppPanelStyle.cardSurfaceBorder)
                    .frame(height: 1)

                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 9) {
                            ForEach(visibleItems) { item in
                                let isFocused = (model.selection.focusedID == item.id)
                                let isSelected = model.selection.selectedIDs.contains(item.id)
                                Button {
                                    model.select(item, items: visibleItems)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Image(nsImage: item.thumbnail)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 86)
                                            .background(
                                                Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06),
                                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                                        HStack {
                                            Text(item.date, style: .time)
                                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(isFocused ? Color.primary : AppPanelStyle.descriptionText)
                                            Spacer()
                                            if let px = item.pixelSize {
                                                Text("\(Int(px.width), format: .number.grouping(.never))×\(Int(px.height), format: .number.grouping(.never))")
                                                    .font(.system(size: 10, design: .monospaced))
                                                    .foregroundStyle(AppPanelStyle.descriptionText.opacity(0.85))
                                            }
                                        }
                                    }
                                    .padding(8)
                                    .liquidGlassCard(cornerRadius: 11)
                                    .overlay {
                                        if isFocused || isSelected {
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .strokeBorder(
                                                    AppPanelStyle.opticalHighlightText,
                                                    lineWidth: isFocused ? 1.6 : 1.1
                                                )
                                        }
                                    }
                                    .overlay(alignment: .topTrailing) {
                                        if isSelected && model.selection.selectedIDs.count > 1 {
                                            Image(systemName: "checkmark.circle.fill")
                                                .symbolRenderingMode(.palette)
                                                .foregroundStyle(.white, AppPanelStyle.opticalPrimarySolid)
                                                .padding(6)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("截图 \(item.date.formatted())")
                                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                                .accessibilityValue(isFocused ? "正在预览" : "")
                                .id(item.id)
                            }
                        }
                        .padding(11)
                    }
                    .onChange(of: model.selection.focusedID) { _, id in
                        if let id { reader.scrollTo(id) }
                    }
                }

                Rectangle()
                    .fill(AppPanelStyle.cardSurfaceBorder)
                    .frame(height: 1)

                Text("⌘ 多选   ⇧ 连选   空格预览")
                    .font(.system(size: 10))
                    .foregroundStyle(AppPanelStyle.descriptionText)
                    .padding(10)
            }
            .frame(width: 212)
            .background(Color.white.opacity(colorScheme == .dark ? 0.03 : 0.22))

            Rectangle()
                .fill(AppPanelStyle.cardSurfaceBorder)
                .frame(width: 1)

            HistoryDetailView(model: model, appState: appState, history: history, expanded: false, onExpand: onExpand)
        }
        .ignoresSafeArea(.container, edges: .top)
        .alert("清空全部截图历史？", isPresented: $confirmsClear) {
            Button("取消", role: .cancel) {}
            Button("清空全部", role: .destructive) {
                history.clear()
                model.reconcile(history.items)
            }
        } message: {
            Text("将移除全部历史记录和已保存的历史文件，包括当前搜索结果以外的截图。此操作无法撤销。")
        }
        .onAppear { model.reconcile(visibleItems) }
        .onChange(of: history.items.map(\.id)) { model.reconcile(visibleItems) }
        .onChange(of: model.searchQuery) { model.reconcile(visibleItems) }
    }
}

struct HistoryDetailView: View {
    @ObservedObject var model: HistoryBrowserModel
    let appState: AppState
    @ObservedObject var history: ScreenshotHistory
    let expanded: Bool
    let onExpand: () -> Void
    @StateObject private var zoom = HistoryZoomState()
    @State private var notice: OpticalFeedback?
    @State private var pendingDelete = Set<UUID>()
    @State private var confirmsDelete = false
    @Environment(\.colorScheme) private var colorScheme

    private var visibleItems: [HistoryItem] { model.filteredItems(from: history.items) }
    private var item: HistoryItem? { visibleItems.first { $0.id == model.selection.focusedID } }
    private var selected: [HistoryItem] { visibleItems.filter { model.selection.selectedIDs.contains($0.id) } }
    private var isBatch: Bool { !expanded && !selected.isEmpty && (selected.count > 1 || selected.first?.id != item?.id) }

    var body: some View {
        VStack(spacing: 0) {
            if let item {
                // Top Glass Header Bar inline with left sidebar header (Matches fusion_03)
                ZStack {
                    SettingsWindowDragArea()
                        .accessibilityHidden(true)

                    ViewThatFits(in: .horizontal) {
                        detailBar(item, compact: false)
                        detailBar(item, compact: true)
                    }
                    .padding(.horizontal, 12)
                }
                .frame(height: 46)

                Rectangle()
                    .fill(AppPanelStyle.cardSurfaceBorder)
                    .frame(height: 1)

                ZStack(alignment: .bottom) {
                    HistoryImageViewer(item: item, zoom: zoom)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("截图预览，滚轮或捏合缩放，拖动平移，双击切换适配与原始像素")

                    // Floating Optical Glass Zoom Capsule (Matches fusion_03)
                    HStack(spacing: 11) {
                        Button { zoom.zoom(1 / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                            .help("缩小").accessibilityLabel("缩小")
                        Text("\(zoom.percent)%")
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .frame(minWidth: 44)
                        Button { zoom.zoom(1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                            .help("放大").accessibilityLabel("放大")

                        Rectangle()
                            .fill(Color.primary.opacity(0.16))
                            .frame(width: 1, height: 12)

                        Button {
                            zoom.fit()
                        } label: {
                            Text("适合窗口")
                                .foregroundStyle(AppPanelStyle.opticalHighlightText)
                        }
                        Button("100%") { zoom.actualSize() }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7.5)
                    .opticalGlassSurface(cornerRadius: 999)
                    .padding(.bottom, 16)
                }
            } else {
                ZStack(alignment: .top) {
                    SettingsWindowDragArea()
                        .frame(height: 44)
                        .accessibilityHidden(true)

                    VStack(spacing: 12) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 38))
                        Text(model.searchQuery.isEmpty ? "暂无截图历史" : "未找到匹配的截图")
                            .font(.system(size: 14, weight: .semibold))
                        Text(model.searchQuery.isEmpty ? "复制或保存截图后，可以在这里再次编辑。" : "试试时间或尺寸，例如 1440×900。")
                            .panelDescription(size: 12)
                        if !model.searchQuery.isEmpty {
                            Button("清空搜索") { model.searchQuery = "" }
                                .buttonStyle(PanelNeutralButtonStyle())
                        } else if expanded {
                            Button("返回历史", action: onExpand)
                        } else {
                            Button(action: appState.startFramedCapture) {
                                Label("框选截图", systemImage: "viewfinder")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(AppPanelStyle.opticalPrimarySolid, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

        }
        .overlay(alignment: .top) {
            if let notice {
                HStack(spacing: 8) {
                    Image(systemName: notice.symbol).foregroundStyle(notice.tint)
                    Text(notice.message)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { self.notice = nil } label: {
                        Image(systemName: "xmark").frame(width: 24, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("关闭提示")
                }
                .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 5)
                .opticalGlassSurface(cornerRadius: 12)
                .padding(.horizontal, 16)
                .padding(.top, 54)
                .task(id: notice) {
                    if case .success = notice {
                        do { try await Task.sleep(for: .seconds(2)) } catch { return }
                        if self.notice == notice { self.notice = nil }
                    }
                }
            }
        }
        .alert("删除 \(pendingDelete.count) 张截图？", isPresented: $confirmsDelete) {
            Button("取消", role: .cancel) { pendingDelete.removeAll() }
            Button("删除", role: .destructive) {
                let ids = pendingDelete
                history.removeAll { ids.contains($0.id) }
                pendingDelete.removeAll()
                model.reconcile(visibleItems)
            }
        } message: {
            Text("将从截图历史中移除，无法撤销。已另存的文件不受影响。")
        }
        .background {
            if expanded {
                AppPanelStyle.glassBackground
            }
        }
        .background(HistoryKeyboardHandler { code, modifiers in
            guard !confirmsDelete else { return false }
            guard modifiers.intersection([.command, .option, .control]).isEmpty else {
                if modifiers.contains(.command), code == UInt16(kVK_ANSI_C) { copy(); return true }
                return false
            }
            switch Int(code) {
            case kVK_LeftArrow, kVK_UpArrow: model.move(-1, items: visibleItems)
            case kVK_RightArrow, kVK_DownArrow: model.move(1, items: visibleItems)
            case kVK_Space: guard item != nil else { return false }; onExpand()
            case kVK_Escape: if expanded { onExpand() } else { return false }
            default: return false
            }
            return true
        }.frame(width: 0, height: 0))
        .onChange(of: history.items.map(\.id)) { model.reconcile(visibleItems) }
        .onChange(of: model.selection.focusedID) { notice = nil }
    }

    private func detailBar(_ item: HistoryItem, compact: Bool) -> some View {
        HStack(spacing: 6) {
            if expanded { Color.clear.frame(width: 64, height: 1).allowsHitTesting(false) }
            let size = pixelDescription(item)
            let date = item.date.formatted(date: .abbreviated, time: .shortened)
            Text(isBatch ? "已选 \(selected.count) 张" : (compact ? size : "\(date) · \(size)"))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(AppPanelStyle.secondaryText)
                .help("\(date) · \(size)")
                .layoutPriority(-1)
            Spacer(minLength: 0)
            historyAction(isBatch ? "复制所选" : "复制", "doc.on.doc", compact, role: .primary, action: copy)
            historyAction("钉住", "pin", compact) {
                let batch = targets
                var pinned = 0
                for target in batch {
                    guard let original = target.original else { continue }
                    appState.pinImage(original)
                    pinned += 1
                }
                notice = Self.pinFeedback(requested: batch.count, pinned: pinned)
            }
            if !isBatch {
                historyAction("标注", "square.and.pencil", compact) {
                    guard let original = item.original else { notice = .failure("原图不可用"); return }
                    appState.reannotateImage(original)
                }
                historyAction("提字", "text.viewfinder", compact) {
                    guard let original = item.original else { notice = .failure("原图不可用"); return }
                    appState.extractTextFromImage(original)
                }
                historyAction("保存", "arrow.down.to.line", compact) { save(item) }
            }
            Divider().frame(height: 16)
            historyAction("删除", "trash", true, role: .destructive) {
                pendingDelete = Set(targets.map(\.id))
                confirmsDelete = !pendingDelete.isEmpty
            }
            historyAction(expanded ? "返回历史（Esc）" : "大图预览（空格）",
                          expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                          true, action: onExpand)
        }
    }

    private func historyAction(_ title: String, _ symbol: String, _ compact: Bool,
                               role: OpticalActionStyle.Role = .neutral, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).frame(width: 14)
                if !compact { Text(title) }
            }
        }
        .buttonStyle(OpticalActionStyle(role, inset: compact ? 7 : 9))
        .fixedSize()
        .accessibilityLabel(title)
        .help(title)
    }

    static func pinFeedback(requested: Int, pinned: Int) -> OpticalFeedback {
        guard pinned > 0 else { return .failure("原图不可用，未钉住截图") }
        if pinned < requested {
            return .warning("已钉住 \(pinned) 张，另有 \(requested - pinned) 张原图不可用")
        }
        return .success("已钉住 \(pinned) 张截图")
    }

    private var targets: [HistoryItem] { isBatch ? selected : item.map { [$0] } ?? [] }

    private func copy() {
        guard !targets.isEmpty else { return }
        let originals = targets.compactMap(\.original)
        guard originals.count == targets.count, PasteboardHelper.copyImages(originals) else { notice = .failure("复制失败，请检查原图后重试"); return }
        notice = .success(isBatch ? "已复制 \(targets.count) 张截图" : "已复制到剪贴板")
    }

    private func save(_ item: HistoryItem) {
        do {
            guard let original = item.original else { throw CocoaError(.fileReadUnknown) }
            let url = try ScreenshotEditorFileIO.saveImageToDownloads(original)
            notice = .success("已保存到下载：\(url.lastPathComponent)")
        } catch {
            notice = .failure("保存失败：\(error.localizedDescription)")
        }
    }

    private func pixelDescription(_ item: HistoryItem) -> String {
        if let size = item.pixelSize {
            return "\(Int(size.width))×\(Int(size.height))"
        }
        guard let cg = item.image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "" }
        return "\(cg.width)×\(cg.height)"
    }
}
