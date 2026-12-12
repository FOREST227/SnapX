import AppKit
import Combine
import Foundation

/// History keeps no window titles or extracted text. Derive a stable, searchable
/// name from the existing image identifier, even for session-only screenshots.
struct HistoryIndexEntry: Identifiable {
    let item: HistoryItem
    let day: Date
    let date: String
    let time: String
    let dimensions: String
    private let sizeKey: String

    var id: UUID { item.id }
    var name: String { Self.name(for: id) }
    static func name(for id: UUID) -> String { "截图 · \(id.uuidString.prefix(6))" }
    var detail: String { "\(date) \(time) · \(dimensions)" }

    @MainActor
    init(_ item: HistoryItem, calendar: Calendar = .autoupdatingCurrent) {
        self.item = item
        day = calendar.startOfDay(for: item.date)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: item.date)
        date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        // Match 09:28 even on Macs configured for a 12-hour clock.
        time = String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        let size = item.pixelSize ?? item.pointSize
        let width = Int(exactly: size.width.rounded()) ?? 0
        let height = Int(exactly: size.height.rounded()) ?? 0
        sizeKey = "\(width)x\(height)"
        dimensions = "\(width) × \(height) \(item.pixelSize == nil ? "pt" : "px")"
    }

    struct Query {
        let term: String
        let size: String

        init(_ input: String) {
            term = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            size = Self.normalizedSize(term)
        }

        static func normalizedSize(_ text: String) -> String {
            text.lowercased().replacingOccurrences(of: "×", with: "x")
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "px", with: "")
                .filter { !$0.isWhitespace }
        }
    }

    func matches(_ query: Query) -> Bool {
        query.term.isEmpty || name.lowercased().contains(query.term) ||
            (id.uuidString.lowercased() + ".png").contains(query.term) ||
            "\(date) \(time)".contains(query.term) ||
            (!query.size.isEmpty && sizeKey.contains(query.size)) ||
            item.date.formatted(date: .abbreviated, time: .standard).lowercased().contains(query.term)
    }
}

struct HistoryDay: Identifiable {
    let id: Date
    let entries: [HistoryIndexEntry]

    var title: String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDateInToday(id) { return "今天" }
        if calendar.isDateInYesterday(id) { return "昨天" }
        return id.formatted(date: .abbreviated, time: .omitted)
    }

    static func groups(for entries: [HistoryIndexEntry]) -> [Self] {
        let groups = Dictionary(grouping: entries, by: \.day)
        return groups.keys.sorted(by: >).map { HistoryDay(id: $0, entries: groups[$0] ?? []) }
    }
}

/// Both windows share a single immutable result in the same order as the sidebar.
/// Changing the selection never re-formats dates or filters and groups images.
final class HistoryResults {
    let days: [HistoryDay]
    let entries: [HistoryIndexEntry]
    let ids: [UUID]

    init(entries: [HistoryIndexEntry], searchQuery: String) {
        let query = HistoryIndexEntry.Query(searchQuery)
        days = HistoryDay.groups(for: query.term.isEmpty ? entries : entries.filter { $0.matches(query) })
        self.entries = days.flatMap(\.entries)
        ids = self.entries.map(\.id)
    }
}

@MainActor
final class HistoryBrowserModel: ObservableObject {
    @Published var selection = HistorySelection()
    @Published var searchQuery = "" {
        didSet { if oldValue != searchQuery { updateResults() } }
    }
    @Published private(set) var results = HistoryResults(entries: [], searchQuery: "")
    private var index: [HistoryIndexEntry] = []
    private var itemsObservation: AnyCancellable?

    init(history: ScreenshotHistory? = nil) {
        // Consume the incoming publication, not history.items during its willSet.
        // Dropping an item also releases the index's reference with the window closed.
        itemsObservation = history?.$items.sink { [weak self] items in self?.reconcile(items) }
    }

    static func normalizedSize(_ text: String) -> String {
        HistoryIndexEntry.Query.normalizedSize(text)
    }

    func reconcile(_ items: [HistoryItem]) {
        let calendar = Calendar.current
        index = items.map { HistoryIndexEntry($0, calendar: calendar) }
        updateResults()
    }

    private func updateResults() {
        let next = HistoryResults(entries: index, searchQuery: searchQuery)
        selection.reconcile(next.ids)
        results = next
    }

    func select(_ entry: HistoryIndexEntry) {
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        selection.select(entry.id, in: results.ids, command: modifiers.contains(.command), shift: modifiers.contains(.shift))
    }
}
