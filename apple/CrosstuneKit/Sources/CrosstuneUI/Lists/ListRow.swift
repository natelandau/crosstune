import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// The one list row, wherever lists are listed: the name, then how many tunes it holds and when
/// it was last edited.
public struct ListRow: View {
    private let summary: ListSummary

    @Environment(\.spacing) private var spacing

    public init(_ summary: ListSummary) {
        self.summary = summary
    }

    /// "12 tunes · Edited today", the row's second line.
    nonisolated static func detail(count: Int, edited: Timestamp, now: Date = .now) -> String {
        "\(CatalogSearch.tunes(count)) · \(EditedText.label(edited, now: now))"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: spacing.rowLineGap) {
            Text(summary.name)
                .contentMask()
                .font(.platform(.body))
                .rowLineLimit()
            Text(Self.detail(count: summary.count, edited: summary.lastEditedAt))
                .font(.platform(.subheadline))
                .monospacedDigit()
                .foregroundStyle(.textSecondary)
                .rowLineLimit(.app)
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Gives a list row its actions: Edit, which renames it, and Delete, as trailing swipe
    /// actions and as context menu items, Delete after a separator. With `onPlay`, the menu
    /// opens with Play and Shuffle, which pass whether to shuffle.
    func listRowActions(
        onPlay: ((Bool) -> Void)? = nil, onEdit: @escaping @MainActor () -> Void,
        onDelete: @escaping @MainActor () -> Void
    ) -> some View {
        self
            // A long swipe only reveals the actions; no swipe acts on its own.
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                ListRowSwipeButtons(onEdit: onEdit, onDelete: onDelete)
            }
            .contextMenu {
                if let onPlay {
                    Button(ListPlayText.play, systemImage: Transport.symbols.play) { onPlay(false) }
                    Button(ListPlayText.shuffle, systemImage: "shuffle") { onPlay(true) }
                    Divider()
                }
                ListRowMenuItems(onEdit: onEdit, onDelete: onDelete)
            }
    }

    /// Asks before deleting `list`, naming what stays, then deletes it. A failed delete shows in
    /// an alert, since the row that asked has no line of its own to show it on. On a row, pass
    /// `list` narrowed to that row, so the question points at it.
    func confirmsListDelete(_ list: Binding<ListSummary?>) -> some View {
        modifier(ConfirmsListDelete(list: list))
    }
}

#if os(iOS)
    extension TabContent {
        /// Gives a sidebar list row the same actions as ``SwiftUI/View/listRowActions(onEdit:onDelete:)``.
        func listRowActions(onEdit: @escaping @MainActor () -> Void, onDelete: @escaping @MainActor () -> Void)
            -> some TabContent<TabValue>
        {
            self
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    ListRowSwipeButtons(onEdit: onEdit, onDelete: onDelete)
                }
                .contextMenu {
                    ListRowMenuItems(onEdit: onEdit, onDelete: onDelete)
                }
        }
    }
#endif

private struct ListRowSwipeButtons: View {
    let onEdit: @MainActor () -> Void
    let onDelete: @MainActor () -> Void

    var body: some View {
        // The first action sits at the trailing edge, so Edit reads first from the left.
        SwipeActionButton(.delete, perform: onDelete)
        SwipeActionButton(.edit, perform: onEdit)
    }
}

private struct ListRowMenuItems: View {
    let onEdit: @MainActor () -> Void
    let onDelete: @MainActor () -> Void

    var body: some View {
        RowMenuButton(.edit, perform: onEdit)
        Divider()
        RowMenuButton(.delete, perform: onDelete)
    }
}

private struct ConfirmsListDelete: ViewModifier {
    @Binding var list: ListSummary?

    @Environment(\.commands) private var commands
    @Environment(\.analytics) private var analytics
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .coversShell(list != nil)
            .confirmationDialog(
                list.map { DeleteListMessage.title($0.name) } ?? "", item: $list, titleVisibility: .visible
            ) { list in
                Button(DeleteListMessage.delete, role: .destructive) {
                    Task { await delete(list) }
                }
            } message: { _ in
                Text(DeleteListMessage.message)
            }
            .coversShell(failure != nil)
            .alert(CatalogModel.actionFailed, item: $failure) { _ in
            } message: { failure in
                Text(failure)
            }
    }

    private func delete(_ list: ListSummary) async {
        guard let commands else { return }
        do {
            try await commands.deleteList(list.id)
            analytics.send(.listDeleted(listID: list.id, count: list.count))
        } catch {
            failure = failureMessage(error)
        }
    }
}
