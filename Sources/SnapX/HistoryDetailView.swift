import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Arrow navigation can move the preview without changing a batch selection.
/// The separate preview window always acts on its own visible image.
struct HistoryActionTargets {
    let focused: HistoryIndexEntry?
    let items: [HistoryItem]
    let isBatch: Bool

    init(_ entries: [HistoryIndexEntry], selection: HistorySelection, expanded: Bool) {
        let focus = entries.first { $0.id == selection.focusedID }
        let selected = entries.filter { selection.selectedIDs.contains($0.id) }
        focused = focus
        isBatch = !expanded && !selected.isEmpty && (selected.count > 1 || selected.first?.id != focus?.id)
        items = expanded ? (focus.map { [$0.item] } ?? []) : selected.map(\.item)
    }
}

/// Freeze only the identifiers shown at confirmation time. No image or thumbnail
/// needs to survive while the alert waits for an answer.
struct HistoryDeletion {
    let ids: Set<UUID>

    init?(_ targets: HistoryActionTargets) {
        guard !targets.items.isEmpty else { return nil }
        ids = Set(targets.items.map(\.id))
    }

    var title: String {
        if ids.count == 1, let id = ids.first { return "删除「\(HistoryIndexEntry.name(for: id))」？" }
        return "删除所选的 \(ids.count) 张截图？"
    }
}

struct HistoryDetailView: View {
    @ObservedObject var model: HistoryBrowserModel
    let appState: AppState
    @ObservedObject var history: ScreenshotHistory
    let expanded: Bool
    let onExpand: () -> Void

    @State private var notice: OpticalFeedback?
    @State private var pendingDelete: HistoryDeletion?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let targets = HistoryActionTargets(model.results.entries, selection: model.selection, expanded: expanded)
        VStack(spacing: 0) {
            if let entry = targets.focused {
                toolbar(for: entry, targets: targets)
                HistoryPreview(entry: entry, expanded: expanded, onExpand: onExpand)
            } else {
                emptyState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppPanelStyle.canvas)
        .overlay(alignment: .top) {
            if let notice { feedback(notice).padding(.top, 58) }
        }
        .animation(AppMotion.exit(reduceMotion), value: notice)
        .alert(pendingDelete?.title ?? "删除截图？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { deletion in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                history.removeAll { deletion.ids.contains($0.id) }
            }
        } message: { _ in
            Text("将从截图历史中移除，无法撤销。已另存的文件不受影响。")
        }
        .background(HistoryKeyboardHandler { code, modifiers in
            guard pendingDelete == nil else { return false }
            // Consecutive key events can arrive before SwiftUI draws the previous selection.
            let results = model.results
            let keys = modifiers.intersection([.command, .option, .control, .shift])
            if keys == .command && code == UInt16(kVK_ANSI_C) {
                let current = HistoryActionTargets(results.entries, selection: model.selection, expanded: expanded)
                guard !current.items.isEmpty else { return false }
                copy(current)
                return true
            }
            if keys == .command && code == UInt16(kVK_ANSI_A) && !expanded && !results.ids.isEmpty {
                model.selection.selectAll(in: results.ids)
                return true
            }
            guard keys.isEmpty || (keys == .shift && !expanded) else { return false }
            switch Int(code) {
            case kVK_LeftArrow, kVK_UpArrow: model.selection.move(-1, in: results.ids, extending: keys == .shift)
            case kVK_RightArrow, kVK_DownArrow: model.selection.move(1, in: results.ids, extending: keys == .shift)
            case kVK_Space:
                guard keys.isEmpty, model.selection.focusedID != nil else { return false }
                onExpand()
            case kVK_Escape:
                guard expanded else { return false }
                onExpand()
            default: return false
            }
            return true
        }.frame(width: 0, height: 0))
        .onChange(of: model.selection.focusedID) { notice = nil }
    }

    private func toolbar(for entry: HistoryIndexEntry, targets: HistoryActionTargets) -> some View {
        HStack(spacing: 5) {
            ViewThatFits(in: .horizontal) {
                Text(targets.isBatch ? "已选 \(targets.items.count) 张" : entry.name)
                    .font(.system(size: 17, weight: .semibold)).fixedSize()
                Text(targets.isBatch ? "\(targets.items.count) 张" : String(entry.id.uuidString.prefix(6)))
                    .font(.system(size: 13, weight: .semibold, design: .monospaced)).lineLimit(1)
            }
            .accessibilityLabel(targets.isBatch ? "已选 \(targets.items.count) 张" : entry.name)
            .help("\(entry.name) · \(entry.detail)").allowsHitTesting(false)
            Spacer(minLength: 0)
            if !targets.isBatch {
                HistoryToolButton("再标注", icon: "pencil.tip") {
                    withOriginal(entry.item) { appState.reannotateImage($0) }
                }
                HistoryToolButton("钉住", icon: "pin") { pin(targets) }
                HistoryToolButton("提字", icon: "text.viewfinder") {
                    withOriginal(entry.item) { appState.extractTextFromImage($0) }
                }
            }
            Menu {
                if targets.isBatch {
                    Button("复制所选", systemImage: "doc.on.doc") { copy(targets) }
                    Button("钉住所选", systemImage: "pin") { pin(targets) }
                } else {
                    Button("保存到下载", systemImage: "arrow.down.to.line") { save(entry.item) }
                }
                Divider()
                Button(targets.isBatch ? "删除所选" : "删除截图", systemImage: "trash", role: .destructive) {
                    pendingDelete = HistoryDeletion(targets)
                }
            } label: {
                if targets.isBatch {
                    Label("批量操作", systemImage: "ellipsis.circle").padding(.horizontal, 12).frame(height: 35)
                        .background(AppPanelStyle.controlFill, in: Capsule())
                } else {
                    Image(systemName: "ellipsis.circle").font(.system(size: 15)).frame(width: 35, height: 35)
                }
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(targets.isBatch ? "批量操作" : "更多操作")
            .help(targets.isBatch ? "复制、钉住或删除所选截图" : "保存或删除截图")
            if !targets.isBatch {
                Button { copy(targets) } label: {
                    Label("复制", systemImage: "doc.on.doc").font(.system(size: 14, weight: .semibold))
                }
                .buttonStyle(OpticalActionStyle(.primary, height: 35, inset: 13, radius: 18))
                .fixedSize().accessibilityLabel("复制截图").help("复制截图 ⌘C")
            }
        }
        .padding(.leading, expanded ? 88 : 22).padding(.trailing, 18).frame(height: 58)
        .background(SettingsWindowDragArea().accessibilityHidden(true))
    }

    private var emptyState: some View {
        let searching = !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 12) {
            SettingsWindowDragArea().frame(height: 40).accessibilityHidden(true)
            Spacer()
            Image(systemName: searching ? "magnifyingglass" : "photo.on.rectangle.angled")
                .font(.system(size: 36)).foregroundStyle(.secondary)
            Text(searching ? "没有匹配的截图" : "暂无截图历史").font(.title3.weight(.semibold))
            Text(searching ? "试试输入 09:28 或 1440×880" : "复制或保存截图后，可以在这里再次编辑。")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            if expanded {
                Button("返回历史", action: onExpand).buttonStyle(PanelNeutralButtonStyle())
            } else if searching {
                Button("清空搜索") { model.searchQuery = "" }.buttonStyle(PanelNeutralButtonStyle())
            } else {
                Button(action: appState.startFramedCapture) { Label("框选截图", systemImage: "viewfinder") }
                    .buttonStyle(OpticalActionStyle(.primary, height: 35, inset: 13, radius: 18))
            }
            Spacer()
        }
        .padding(.horizontal, 20).padding(.bottom, 40)
    }

    private func feedback(_ feedback: OpticalFeedback) -> some View {
        HStack(spacing: 8) {
            Image(systemName: feedback.symbol).foregroundStyle(feedback.tint)
            Text(feedback.message).font(.callout.weight(.medium)).lineLimit(3).help(feedback.message)
            Button { notice = nil } label: {
                Image(systemName: "xmark").frame(width: 24, height: 24)
            }.buttonStyle(.plain).accessibilityLabel("关闭提示")
        }
        .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 5)
        .background(AppPanelStyle.canvas, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AppPanelStyle.controlBorder))
        .shadow(color: .black.opacity(0.1), radius: 4, y: 2).padding(.horizontal, 16)
        .task(id: feedback) {
            guard case .success = feedback else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            if notice == feedback { notice = nil }
        }
    }

    private func withOriginal(_ item: HistoryItem, action: (NSImage) -> Void) {
        guard let original = item.original else { notice = .failure("原图不可用"); return }
        action(original)
    }

    private func pin(_ targets: HistoryActionTargets) {
        var pinned = 0
        for item in targets.items {
            guard let original = item.original else { continue }
            appState.pinImage(original)
            pinned += 1
        }
        notice = Self.pinFeedback(requested: targets.items.count, pinned: pinned)
    }

    static func pinFeedback(requested: Int, pinned: Int) -> OpticalFeedback {
        guard pinned > 0 else { return .failure("原图不可用，未钉住截图") }
        if pinned < requested {
            return .warning("已钉住 \(pinned) 张，另有 \(requested - pinned) 张原图不可用")
        }
        return .success("已钉住 \(pinned) 张截图")
    }

    private func copy(_ targets: HistoryActionTargets) {
        guard !targets.items.isEmpty else { return }
        let originals = targets.items.compactMap(\.original)
        guard originals.count == targets.items.count, PasteboardHelper.copyImages(originals) else {
            notice = .failure("复制失败，请检查原图后重试")
            return
        }
        notice = .success(targets.isBatch ? "已复制 \(targets.items.count) 张截图" : "已复制到剪贴板")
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
}

private struct HistoryToolButton: View {
    let name: String
    let icon: String
    let action: () -> Void

    init(_ name: String, icon: String, action: @escaping () -> Void) {
        self.name = name
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium))
                .frame(width: 35, height: 35).contentShape(Circle())
        }
        .buttonStyle(.plain).modifier(MenuHoverHighlight(color: .primary.opacity(0.07), radius: 18))
        .accessibilityLabel(name).help(name)
    }
}

/// Keep zoom notifications local to the preview. Scrolling the bitmap should
/// neither refilter the history index nor rebuild the selection's action menu.
private struct HistoryPreview: View {
    let entry: HistoryIndexEntry
    let expanded: Bool
    let onExpand: () -> Void
    @StateObject private var zoom = HistoryZoomState()

    var body: some View {
        HistoryImageViewer(item: entry.item, zoom: zoom)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 10)
            .accessibilityLabel("截图预览，滚轮或捏合缩放，拖动平移，双击切换适配与原始像素")
        HStack(spacing: 3) {
            Text(entry.dimensions).font(.callout).monospacedDigit().foregroundStyle(AppPanelStyle.descriptionText)
                .lineLimit(1).minimumScaleFactor(0.82).help(entry.detail)
            Spacer(minLength: 2)
            HistoryToolButton("缩小", icon: "minus.magnifyingglass") { zoom.zoom(1 / 1.25) }
            Menu {
                Button("适合窗口") { zoom.fit() }
                Button("100% · 原始像素") { zoom.actualSize() }
            } label: {
                Text("\(zoom.percent)%").monospacedDigit().frame(minWidth: 48, minHeight: 32)
            }
            .menuStyle(.borderlessButton).fixedSize().help("适合窗口或按原始像素显示")
            .accessibilityLabel("缩放比例 \(zoom.percent)%")
            HistoryToolButton("放大", icon: "plus.magnifyingglass") { zoom.zoom(1.25) }
            Divider().frame(height: 16)
            HistoryToolButton(expanded ? "返回历史（Esc）" : "大图预览（空格）",
                              icon: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                              action: onExpand)
        }
        .padding(.horizontal, 16).frame(height: 61)
    }
}
