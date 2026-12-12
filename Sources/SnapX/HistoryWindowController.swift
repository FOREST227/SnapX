import AppKit
import SwiftUI

@MainActor
final class HistoryWindowController: NSWindowController {
    private static var shared: HistoryWindowController?
    private weak var historyOwner: AppState?
    private let model: HistoryBrowserModel
    private var largeWindow: NSWindow?
    private static let layout = PrismPaneLayout.history

    init(appState: AppState) {
        model = HistoryBrowserModel(history: appState.history)
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: Self.layout.preferred),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        historyOwner = appState
        let host = NSHostingView(
            rootView: HistoryView(
                model: model,
                appState: appState,
                history: appState.history,
                onExpand: { [weak self] in self?.showLargePreview(appState: appState) }
            )
            .ignoresSafeArea(.container, edges: .top)
            .frame(minWidth: Self.layout.minimum.width, minHeight: Self.layout.minimum.height)
        )
        host.sizingOptions = [.minSize]
        host.wantsLayer = true
        host.layer?.backgroundColor = .clear
        Self.layout.configure(window, title: "截图历史", content: host)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func present(appState: AppState) {
        if shared?.historyOwner !== appState {
            shared?.largeWindow?.close()
            shared?.close()
            shared = HistoryWindowController(appState: appState)
        }
        if let window = shared?.window, let size = window.contentView?.bounds.size {
            window.setContentSize(NSSize(
                width: max(size.width, layout.minimum.width),
                height: max(size.height, layout.minimum.height)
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
            let previewLayout = PrismPaneLayout(preferred: size, minimum: CGSize(width: 560, height: 360))
            previewLayout.configure(panel, title: "截图预览", content: host)
            panel.setFrame(previewLayout.frame(near: screen, in: screen), display: false)
            largeWindow = panel
        }
        largeWindow?.makeKeyAndOrderFront(nil)
    }
}

struct HistoryView: View {
    @ObservedObject var model: HistoryBrowserModel
    let appState: AppState
    @ObservedObject var history: ScreenshotHistory
    let onExpand: () -> Void
    @State private var confirmsClear = false
    private enum Focus: Hashable { case results, search }
    @FocusState private var focus: Focus?

    static let indexWidth: CGFloat = 249

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                heading
                searchField
                index
                storageStatus
            }
            .prismSidebar(width: Self.indexWidth)
            HistoryDetailView(model: model, appState: appState, history: history, expanded: false, onExpand: onExpand)
        }
        .defaultFocus($focus, .results)
        .ignoresSafeArea(.container, edges: .top)
        .alert("清空全部截图历史？", isPresented: $confirmsClear) {
            Button("取消", role: .cancel) {}
            Button("清空全部", role: .destructive) { history.clear() }
        } message: {
            Text("将移除全部历史记录和已保存的历史文件，包括当前搜索结果以外的截图。此操作无法撤销。")
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            model.reconcile(history.items)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
            model.reconcile(history.items)
        }
    }

    private var heading: some View {
        HStack(spacing: 8) {
            // Reserve the native titlebar buttons, including the enlarged accessibility variant.
            Text("截图历史").font(.headline).padding(.leading, 88).allowsHitTesting(false)
            Spacer(minLength: 0)
            Menu {
                Button("全选当前结果") {
                    focus = .results
                    model.selection.selectAll(in: model.results.ids)
                }
                .disabled(model.results.ids.isEmpty)
                Divider()
                Button("清空全部历史", role: .destructive) { confirmsClear = true }
                    .disabled(history.items.isEmpty || history.cleaning)
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15)).frame(width: 30, height: 30)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("历史记录操作").help("历史记录操作")
        }
        .padding(.trailing, 14).frame(height: 64)
        .background(SettingsWindowDragArea().accessibilityHidden(true))
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("搜索名称、时间或尺寸", text: $model.searchQuery)
                .textFieldStyle(.plain).focused($focus, equals: .search)
                .onExitCommand {
                    if model.searchQuery.isEmpty { focus = .results } else { model.searchQuery = "" }
                }
                .onSubmit { focus = .results }
                .accessibilityLabel("搜索截图名称、时间或尺寸")
            if !model.searchQuery.isEmpty {
                Button { model.searchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel("清空搜索")
            }
        }
        .font(.system(size: 13)).padding(.horizontal, 10).frame(height: 36)
        .background(AppPanelStyle.controlFill, in: .rect(cornerRadius: 11))
        .overlay {
            if focus == .search {
                RoundedRectangle(cornerRadius: 11).strokeBorder(AppPanelStyle.opticalHighlightText, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 8)
    }

    private var index: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(model.results.days) { group in
                        Text("\(group.title)   ·   \(group.entries.count)")
                            .font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                            .padding(.top, 10)
                        ForEach(group.entries) { entry in
                            HistoryIndexRow(entry: entry, state: model.selection.rowState(for: entry.id)) {
                                focus = .results
                                model.select(entry)
                            }.id(entry.id)
                        }
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 12)
                .background(SettingsScrollAppearance().allowsHitTesting(false).accessibilityHidden(true))
            }
            .modifier(SettingsPlainScrollEdges())
            .focusable()
            .focused($focus, equals: .results)
            .focusEffectDisabled()
            .onChange(of: model.selection.focusedID) { _, id in
                if let id { reader.scrollTo(id) }
            }
        }
    }

    private var storageStatus: some View {
        VStack(alignment: .leading, spacing: 6) {
            if history.cleaning {
                ProgressView("正在清理历史…").controlSize(.small)
            } else if let error = history.diskError {
                Text(error).foregroundStyle(AppPanelStyle.error).lineLimit(3).help(error)
                if history.needsCleanup { Button("重试清理") { history.retryCleanup() } }
            } else {
                Label(history.isDiskPersistenceEnabled ? "已开启本机保存" : "仅本次会话",
                      systemImage: history.isDiskPersistenceEnabled ? "internaldrive" : "lock")
                Text("⌘ 多选   ⇧ 连选   空格预览").font(.system(size: 11))
            }
        }
        .foregroundStyle(AppPanelStyle.descriptionText).font(.callout)
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 18)
    }
}

private struct HistoryIndexRow: View {
    let entry: HistoryIndexEntry
    let state: HistorySelection.RowState
    let action: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: action) {
            HStack(spacing: 11) {
                Image(nsImage: entry.item.thumbnail).resizable().scaledToFill()
                    .frame(width: 84, height: 57).clipShape(.rect(cornerRadius: 8))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    Text(entry.time).font(.callout).monospacedDigit().opacity(state.selected ? 0.94 : 0.82)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .foregroundStyle(state.selected ? Color.white : Color.primary)
            .background(state.selected ? AppPanelStyle.opticalPrimarySolid : .clear, in: shape)
            .overlay {
                if state.previewed && (!state.selected || state.showsCheckmark) {
                    shape.inset(by: state.selected ? 2 : 0)
                        .strokeBorder(state.selected ? Color.white : AppPanelStyle.opticalHighlightText,
                                      lineWidth: contrast == .increased ? 2 : 1.5)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                if state.showsCheckmark {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.white, AppPanelStyle.opticalPrimarySolid)
                        .background(.white, in: Circle()).padding(11)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain).modifier(MenuHoverHighlight(color: .primary.opacity(0.06), radius: 14))
        .help("\(entry.name) · \(entry.detail)")
        .accessibilityLabel("\(entry.name)，\(entry.detail)")
        .accessibilityAddTraits(state.selected ? [.isSelected] : [])
        .accessibilityValue(state.previewed ? (state.selected ? "正在预览" : "正在预览，未选中") : "")
    }
}
