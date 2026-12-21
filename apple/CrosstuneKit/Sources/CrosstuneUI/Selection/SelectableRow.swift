import SwiftUI

/// The button that enters selection mode, in a screen's More menu or a row's context menu.
struct SelectButton: View {
    let action: () -> Void

    var body: some View {
        Button(TuneRowActions.select, systemImage: "checkmark.circle", action: action)
    }
}

extension View {
    /// A row's swipe actions and context menu, or neither while the row is selecting, except that
    /// on the Mac a selected row then offers the whole selection's actions as its menu. `swipe`
    /// holds the actions a swipe left shows, the first at the outer edge. A long swipe only
    /// reveals the actions, and no swipe acts on its own. `id` names the row among the list's
    /// swipe rows. `selectionID` is the id the screen's selection holds for the row, nil for a row
    /// that cannot be selected.
    func selectableRowActions(
        id: some Hashable, isSelecting: Bool, selectionID: String? = nil,
        @SwipeActionsBuilder swipe: () -> [RowSwipeAction], @ViewBuilder menu: () -> some View
    ) -> some View {
        let menuItems = menu()
        return rowSwipes(id: id, isSelecting: isSelecting, actions: swipe())
            .contextMenu {
                rowMenu(isSelecting: isSelecting, selectionID: selectionID, menuItems: menuItems)
            }
    }

    /// ``selectableRowActions(id:isSelecting:selectionID:swipe:menu:)`` with a preview over the
    /// context menu.
    func selectableRowActions(
        id: some Hashable, isSelecting: Bool, selectionID: String? = nil,
        @SwipeActionsBuilder swipe: () -> [RowSwipeAction], @ViewBuilder menu: () -> some View,
        @ViewBuilder preview: () -> some View
    ) -> some View {
        let menuItems = menu()
        return rowSwipes(id: id, isSelecting: isSelecting, actions: swipe())
            .contextMenu {
                rowMenu(isSelecting: isSelecting, selectionID: selectionID, menuItems: menuItems)
            } preview: {
                preview()
            }
    }

    /// A row's own menu items, or while selecting the selection's on the Mac and none on iPhone
    /// and iPad.
    @ViewBuilder
    private func rowMenu(isSelecting: Bool, selectionID: String?, menuItems: some View) -> some View {
        if !isSelecting { menuItems }
        #if os(macOS)
            if isSelecting, let selectionID { SelectionRowMenuItems(rowID: selectionID) }
        #endif
    }

    @ViewBuilder
    private func rowSwipes(
        id: some Hashable, isSelecting: Bool, actions: [RowSwipeAction]
    ) -> some View {
        #if os(iOS)
            swipeRow(id: id, trailing: isSelecting ? [] : actions.map(\.swipeAction))
        #else
            // The condition sits inside the builder, so the row keeps one shape either way.
            swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !isSelecting { SystemSwipeButtons(swipes: actions) }
            }
        #endif
    }
}
