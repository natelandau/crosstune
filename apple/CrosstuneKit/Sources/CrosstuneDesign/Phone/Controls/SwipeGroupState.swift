import Observation

/// The swipe rows of one list, of which at most one is open. Rows read their own edge from it,
/// and ask it whether a tap should only close the open row.
@MainActor @Observable
package final class SwipeGroupState {
    private struct OpenRow {
        let id: AnyHashable
        let edge: SwipeEdge
    }

    private var open: OpenRow?

    package init() {}

    /// Whether any row in the group is open.
    package var hasOpenRow: Bool { open != nil }

    /// Records the row with `id` open on `edge`, which closes any other open row.
    package func opened(_ id: AnyHashable, edge: SwipeEdge) {
        open = OpenRow(id: id, edge: edge)
    }

    package func close() {
        open = nil
    }

    /// Closes the row with `id` when it is the open one, for a row that disappears, loses its
    /// actions, or starts selecting.
    package func rowLeft(_ id: AnyHashable) {
        if open?.id == id { open = nil }
    }

    /// Handles a tap on any row of the group, and returns whether the tap only closes the open
    /// row: true while any row is open, so a tap meant to close never opens or plays an item.
    package func tapOnRow() -> Bool {
        guard open != nil else { return false }
        open = nil
        return true
    }

    /// The edge the row with `id` is open on, or nil when it is closed.
    package func edge(of id: AnyHashable) -> SwipeEdge? {
        open?.id == id ? open?.edge : nil
    }
}
