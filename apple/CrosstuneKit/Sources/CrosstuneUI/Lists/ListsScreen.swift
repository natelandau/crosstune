import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneSync
import SwiftUI

/// Every list, on iPhone. iPad and Mac show them in the sidebar instead.
public struct ListsScreen: View {
    public static let addList = "Add List"
    public static let noListsTitle = "No lists yet"
    public static let noListsHint = "A list is an ordered set of tunes, like a setlist."

    @Environment(\.spacing) private var spacing
    @Environment(\.store) private var store
    @Environment(\.listSheets) private var listSheets
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @State private var lists: LiveQuery<[ListSummary]?>?
    @State private var deleting: ListSummary?
    @Environment(\.openList) private var openList
    @Namespace private var zoom
    @Environment(\.stackPath) private var stackPath
    @Environment(PlaybackQueue.self) private var playbackQueue: PlaybackQueue?
    /// What each list would play now, by list id.
    @State private var reports: [String: PlaylistReport] = [:]
    /// The empty state, held while it draws out as the first list arrives.
    @State private var emptyPresence = ListRowPresence.hidden

    public init() {}

    public var body: some View {
        let lists = lists?.value
        List {
            RootTitleListRows {
                ForEach(lists ?? []) { summary in
                    let report = reports[summary.id]
                    let isPlaying = playbackQueue?.listID == summary.id
                    HStack(spacing: spacing(4)) {
                        Button {
                            openList?(summary.id)
                        } label: {
                            ListRow(summary)
                                .foregroundStyle(.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        // The automatic style takes the list's row highlight; the slot beside it
                        // keeps its own tap through its label-only style.
                        .buttonStyle(.automatic)
                        .matchedTransitionSource(id: summary.id, in: zoom)
                        // Only the playing list shows a control here; Play and Shuffle for the
                        // others are in the row's menu.
                        if isPlaying {
                            RowActionSlot {
                                RowNowPlayingButton(
                                    pauseLabel: ListsPlayability.pauseLabel(listName: summary.name),
                                    playLabel: ListsPlayability.playLabel(listName: summary.name))
                            }
                        }
                    }
                    .listItemRow()
                    .listRowActions(
                        id: summary.id,
                        onPlay: report.map { report in
                            { shuffled in playbackQueue?.startList(summary, report: report, shuffled: shuffled) }
                        },
                        onEdit: { listSheets?.name(.rename(listID: summary.id, name: summary.name)) },
                        onDelete: { deleting = summary }
                    )
                    .confirmsListDelete($deleting.matching(summary.id))
                    .playingRowBackground(isPlaying: isPlaying)
                }
                // Under the rows, so the first list arrives above it and nothing slides over it.
                if emptyPresence.holdsRow {
                    emptyState
                        .emptyStateEntrance(.list, leaving: emptyPresence == .leaving)
                        .frame(maxWidth: .infinity)
                        .padding(.top, spacing(48))
                        .plainListRow()
                }
            }
        }
        .listStyle(.plain)
        .columnListBackground()
        #if os(iOS)
            .swipeGroup()
            .rootTitleList()
        #endif
        .navigationDestination(for: ListRoute.self) { route in
            ListScreen(listID: route.id)
                .clearsPadBottomBar()
                // A destination takes the stack's environment, not this screen's.
                .environment(\.stackPath, stackPath)
                #if os(iOS)
                    .navigationTransition(.zoom(sourceID: route.id, in: zoom))
                #endif
        }
        .listEmptyState(isEmpty: lists?.isEmpty, presence: $emptyPresence) { emptyState }
        .screenView(.lists)
        .navigationTitle(Destination.lists.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(Self.addList, systemImage: "plus") { listSheets?.name(.new) }
                    .disabled(listSheets == nil)
            }
            #if os(iOS)
                AccountToolbarItem()
            #endif
        }
        .modifier(RefreshesBySync(engine: engine))
        .task(id: store.map(ObjectIdentifier.init)) {
            guard let store else { return }
            self.lists = LiveQuery(store, initial: nil) { db in try ListSummary.fetchAll(db) }
        }
        .readsListPlayability(into: $reports)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(Self.noListsTitle, systemImage: Destination.lists.systemImage)
                .emptyStateTitle()
                .emptyStatePart(0)
        } description: {
            Text(Self.noListsHint)
                .emptyStatePart(1)
        } actions: {
            Button(Self.addList) { listSheets?.name(.new) }
                .buttonStyle(.filled)
                .disabled(listSheets == nil)
                .emptyStatePart(2)
        }
    }
}
