import Observation
import SwiftUI

/// The swipe rows of one list, of which at most one is open. Rows read their own edge from it.
@MainActor @Observable
package final class SwipeGroupState {
    private struct OpenRow {
        let id: AnyHashable
        let edge: HorizontalEdge
    }

    private var open: OpenRow?

    package init() {}

    /// Whether any row in the group is open.
    package var hasOpenRow: Bool { open != nil }

    /// Records the row with `id` open on `edge`, which closes any other open row.
    package func opened(_ id: AnyHashable, edge: HorizontalEdge) {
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

    /// The edge the row with `id` is open on, or nil when it is closed.
    package func edge(of id: AnyHashable) -> HorizontalEdge? {
        open?.id == id ? open?.edge : nil
    }
}
