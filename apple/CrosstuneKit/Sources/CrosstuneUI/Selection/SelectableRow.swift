import SwiftUI

/// The button that enters selection mode, in a screen's More menu or a row's context menu.
struct SelectButton: View {
    let action: () -> Void

    var body: some View {
        Button(TuneRowActions.select, systemImage: "checkmark.circle", action: action)
    }
}

extension View {
    /// A row's swipe actions and context menu, or neither while the row is selecting. `swipe`
    /// holds the trailing actions, shown on a swipe left, and `leading` those shown on a swipe
    /// right; the first of each sits at the outer edge. A long swipe only reveals the actions,
    /// and no swipe acts on its own. `id` names the row among the list's swipe rows.
    func selectableRowActions(
        id: some Hashable, isSelecting: Bool, leading: [RowSwipeAction] = [],
        @SwipeActionsBuilder swipe: () -> [RowSwipeAction], @ViewBuilder menu: () -> some View
    ) -> some View {
        let menuItems = menu()
        return rowSwipes(id: id, isSelecting: isSelecting, leading: leading, trailing: swipe())
            .contextMenu {
                if !isSelecting { menuItems }
            }
    }

    /// ``selectableRowActions(id:isSelecting:leading:swipe:menu:)`` with a preview over the
    /// context menu.
    func selectableRowActions(
        id: some Hashable, isSelecting: Bool, leading: [RowSwipeAction] = [],
        @SwipeActionsBuilder swipe: () -> [RowSwipeAction], @ViewBuilder menu: () -> some View,
        @ViewBuilder preview: () -> some View
    ) -> some View {
        let menuItems = menu()
        return rowSwipes(id: id, isSelecting: isSelecting, leading: leading, trailing: swipe())
            .contextMenu {
                if !isSelecting { menuItems }
            } preview: {
                preview()
            }
    }

    @ViewBuilder
    private func rowSwipes(
        id: some Hashable, isSelecting: Bool, leading: [RowSwipeAction], trailing: [RowSwipeAction]
    ) -> some View {
        #if os(iOS)
            swipeRow(
                id: id, leading: isSelecting ? [] : leading.map(\.swipeAction),
                trailing: isSelecting ? [] : trailing.map(\.swipeAction))
        #else
            // The condition sits inside each builder, so the row keeps one shape either way.
            swipeActions(edge: .leading, allowsFullSwipe: false) {
                if !isSelecting { SystemSwipeButtons(swipes: leading) }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !isSelecting { SystemSwipeButtons(swipes: trailing) }
            }
        #endif
    }
}
