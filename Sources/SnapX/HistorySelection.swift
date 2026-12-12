import Foundation

/// Keeps navigation independent from batch selection and preserves a nearby item after deletion.
struct HistorySelection {
    var focusedID: UUID?
    var selectedIDs: Set<UUID> = []
    private var anchorID: UUID?
    private var previousIDs: [UUID] = []

    struct RowState: Equatable {
        let selected: Bool
        let previewed: Bool
        let showsCheckmark: Bool
    }

    func rowState(for id: UUID) -> RowState {
        let selected = selectedIDs.contains(id)
        let previewed = focusedID == id
        return RowState(selected: selected, previewed: previewed,
                        showsCheckmark: selected && (selectedIDs.count > 1 || !previewed))
    }

    mutating func reconcile(_ ids: [UUID]) {
        let oldIndex = focusedID.flatMap { previousIDs.firstIndex(of: $0) } ?? 0
        selectedIDs.formIntersection(ids)
        if focusedID.map(ids.contains) != true {
            focusedID = ids.isEmpty ? nil : ids[min(oldIndex, ids.count - 1)]
        }
        // Filtering out an entire batch can leave its unselected preview visible.
        if selectedIDs.isEmpty, let focusedID { selectedIDs = [focusedID] }
        if anchorID.map(ids.contains) != true { anchorID = focusedID }
        previousIDs = ids
    }

    mutating func select(_ id: UUID, in ids: [UUID], command: Bool = false, shift: Bool = false) {
        guard let index = ids.firstIndex(of: id) else { return }
        if shift, let anchorID, let anchor = ids.firstIndex(of: anchorID) {
            let range = Set(ids[min(anchor, index)...max(anchor, index)])
            selectedIDs = command ? selectedIDs.union(range) : range
        } else if command {
            // A visible preview always has an explicit action target. Never
            // silently treat an empty selection as permission to delete it.
            if selectedIDs.contains(id) {
                if selectedIDs.count > 1 { selectedIDs.remove(id) }
            } else {
                selectedIDs.insert(id)
            }
            anchorID = id
        } else {
            selectedIDs = [id]
            anchorID = id
        }
        focusedID = id
        previousIDs = ids
    }

    mutating func selectAll(in ids: [UUID]) {
        reconcile(ids)
        selectedIDs = Set(ids)
        anchorID = focusedID
    }

    mutating func move(_ delta: Int, in ids: [UUID], extending: Bool = false) {
        guard !ids.isEmpty else { return }
        let index = focusedID.flatMap { ids.firstIndex(of: $0) } ?? 0
        let next = ids[min(max(index + delta, 0), ids.count - 1)]
        if !extending && selectedIDs.count > 1 {
            focusedID = next
        } else {
            select(next, in: ids, shift: extending)
        }
    }
}
