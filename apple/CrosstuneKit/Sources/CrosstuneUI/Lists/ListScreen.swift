import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneSync
import SwiftUI

/// One list: its tunes in order, reordered by dragging or from each row's move menu, with the
/// sheets that add, rename, and edit them. Pushed on iPhone, in the content column on iPad and
/// Mac.
public struct ListScreen: View {
    public static let fallbackTitle = "List"
    public static let gone = "This list is gone"
    public static let addTunes = TunePickerSheet.title
    public static let rename = "Rename"
    public static let showArchived = CatalogFilterSheet.showArchived
    public static let deleteList = "Delete List"
    public static let emptyTitle = "Nothing in this list"
    public static let emptyHint = "Add tunes to start this list."
    public static let allArchivedTitle = "Every tune here is archived"
    /// Names the toggle, so the hint follows a rename of it.
    public static let archivedHint = "Turn on \(showArchived) to see them."

    /// The context menu's submenu that holds the move menu's places.
    public static let moveSubmenu = "Move"

    private let listID: String

    @Environment(\.analytics) private var analytics
    @Environment(\.store) private var store
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(AccountSession.self) private var session: AccountSession?
    @State private var model: ListModel?

    public init(listID: String) {
        self.listID = listID
    }

    public var body: some View {
        Group {
            if let model, model.listID == listID {
                ListContent(model: model)
                    // A new list starts with fresh sheets and dialogs.
                    .id(listID)
            } else {
                // Loading is silence.
                Color.clear
            }
        }
        .task(id: listID) {
            guard let store else { return }
            model = ListModel(
                store: store, listID: listID, analytics: analytics,
                syncSinceOpen: SyncSinceOpen(engine: engine, session: session))
        }
    }
}

private struct ListContent: View {
    @Environment(\.spacing) private var spacing
    let model: ListModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.sidebarSelection) private var sidebarSelection
    /// Whether this visit's screen view is sent, so a list back from a failed delete is not
    /// counted again.
    // periphery:ignore - read only as a $ binding
    @State private var visited = false

    var body: some View {
        switch model.phase {
        case .loading:
            Color.clear
        case .gone:
            ContentUnavailableView(ListScreen.gone, systemImage: Destination.lists.systemImage)
                .navigationTitle(ListScreen.fallbackTitle)
        case .deleting(let name):
            VStack(alignment: .leading, spacing: spacing.stackGap) {
                Text(DeleteTuneMessage.deleting)
                    .font(.platform(.footnote))
                    .foregroundStyle(.textSecondary)
                if let failure = model.failure {
                    FailureText(failure)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The inset grouped list's content margin, fixed so the text lines up with it.
            .padding(20)
            .navigationTitle(name)
        case .shown(let contents):
            ListTunes(model: model, list: contents.list, onDeleted: leave)
                .screenView(.list, visit: $visited, stillShown: { model.phase.isShown })
        }
    }

    /// Leaves a deleted list: back to the lists, or the catalog in the split view.
    private func leave() {
        if let sidebarSelection {
            sidebarSelection.value = .catalog
        } else {
            dismiss()
        }
    }
}

private struct ListTunes: View {
    let model: ListModel
    let list: TuneList
    let onDeleted: () -> Void

    @Environment(\.detailTune) private var detailTune
    @Environment(\.listSheets) private var listSheets
    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(RecordingTransferActions.self) private var transfers: RecordingTransferActions?
    @Environment(PlayerModel.self) private var player: PlayerModel?
    @Environment(PlaybackQueue.self) private var playbackQueue: PlaybackQueue?
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(RecorderHost.self) private var recorders: RecorderHost?
    @Environment(\.plan) private var plan
    @Environment(ScanTunes.self) private var scanTunes: ScanTunes?
    @Environment(\.tuneScreenActions) private var tuneScreenActions
    @State private var pushed: String?
    /// The list Add Tunes is open for.
    @State private var addingTunesTo: String?
    @State private var confirmsDelete = false
    @State private var selection = TuneSelection()
    @State private var nameShows = true
    @State private var listOrderTip = TipPresence.hidden
    #if os(macOS)
        @Environment(\.openSheets) private var openSheets
        /// This screen's own Select tunes, never taken for another window's.
        @State private var selectActionID = UUID()
    #endif
    @Environment(\.spacing) private var spacing
    @AccessibilityFocusState private var focusedRow: String?
    @Namespace private var zoom

    /// The play controls' row insets, which the room held for them while the list reads shares,
    /// so the rows never move when Play appears.
    private static let playControlsInsets = EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)

    var body: some View {
        let rows = model.rows
        content(rows)
            #if os(macOS)
                .macColumnList()
            #else
                .listStyle(.plain)
                .columnListBackground()
                .accentSelectionTint()
            #endif
            .overlay {
                if model.showArchived != nil {
                    emptyState(rows)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let failure = model.failure {
                    FailureText(failure)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, spacing.stackGap)
                }
            }
            #if os(iOS)
                .toolbar {
                    if !selection.isActive { toolbar(rows) }
                }
                .navigationTitle(selection.isActive ? TuneSelection.title(selection.ids.count) : list.name)
                .barTitle(
                    selection.isActive ? TuneSelection.title(selection.ids.count) : list.name,
                    shown: selection.isActive || model.showArchived == nil
                        || !nameShows
                )
            #else
                // The bar stays as it is while selecting, so nothing in it moves; the selection's
                // actions are in the list's selection bar.
                .paneBar {
                    listActions(rows)
                    .disabled(selection.isActive)
                }
                .columnTitled(macTitle)
                .focusedSceneValue(
                    \.selectAction,
                    SelectMenuAction.column(
                        MenuCommand.selectTunes, isShown: true, sheetsOpen: openSheets?.isCovered == true,
                        selecting: selection.isActive, hasRows: !rows.isEmpty,
                        action: MenuAction(id: selectActionID) { selection.enter() })
                )
            #endif
            .selectionMode(
                $selection, rows: rows.map(\.catalogEntry), instruments: model.instruments,
                list: SelectionList(
                    id: list.id, name: list.name,
                    itemIDs: Dictionary(
                        rows.map { ($0.tune.id, $0.item.id) }, uniquingKeysWith: { first, _ in first })),
                focusedRow: $focusedRow
            )
            .modifier(RefreshesBySync(engine: engine))
            .claimsTip(ListOrderTip(), presence: $listOrderTip, when: rows.count > 1 && !selection.isActive)
            .modifier(PushesTune(tuneID: $pushed, isPushing: detailTune == nil, zoom: zoom))
            .tunePickerSheet(addingTo: $addingTunesTo, onLateFailure: model.report)
            #if DEBUG
                .opensForSample(.tunePicker) { addingTunesTo = list.id }
            #endif
            .onChange(of: model.announcement) { _, announcement in
                if let announcement { AccessibilityNotification.Announcement(announcement.text).post() }
            }
    }

    @ViewBuilder private func content(_ rows: [ListEntry]) -> some View {
        // The rows wait for the archived setting, so an archived tune never flashes in or out.
        // Reordering stops while selecting.
        let reorder: ((IndexSet, Int) -> Void)? = selection.isActive ? nil : { move($0, $1) }
        let chosen = TuneSelection.listBinding(
            $selection, visible: { rows.map(\.tune.id) }, detail: detailTune?.binding)
        if model.showArchived != nil {
            List(selection: chosen) {
                #if os(macOS)
                    MacListTitle(
                        name: macTitle, play: offer(rows), isSelecting: selection.isActive,
                        waitsForPlay: !rows.isEmpty && awaitsAppleMusic
                    )
                    .listRowInsets(MacStyle.columnRowInsets())
                    .plainListRow()
                #else
                    // Stays in the list while selecting, hidden, so it keeps reporting its visibility.
                    ListNameHeading(name: list.name) { nameShows = $0 }
                        .opacity(selection.isActive ? 0 : 1)
                        .accessibilityHidden(selection.isActive)
                        .listRowInsets(EdgeInsets(top: PageStyle.pageMargin, leading: 20, bottom: 0, trailing: 20))
                        .plainListRow()
                    if let play = playOffer(rows) {
                        ListPlayControls(offer: play)
                            .listRowInsets(Self.playControlsInsets)
                            .plainListRow()
                    } else if !selection.isActive, !rows.isEmpty, awaitsAppleMusic {
                        // Holds the controls' room until the Apple Music access reads, so the rows
                        // never move down when Play appears.
                        ListPlayRoom(total: rows.count)
                            .listRowInsets(Self.playControlsInsets)
                            .plainListRow()
                    }
                #endif
                ForEach(rows.enumerated(), id: \.element.id) { index, entry in
                    row(entry, index: index, count: rows.count, reorderable: rows.count > 1 && !selection.isActive)
                        .listItemRow()
                }
                .onMove(perform: reorder)
                if listOrderTip != .hidden {
                    AppTipListRow(tip: ListOrderTip(), presence: listOrderTip)
                }
            }
            .keepsScrollAnchor(rows: rows.map(\.id))
            #if os(iOS)
                .swipeGroup()
            #endif
        } else {
            Color.clear
        }
    }

    @ToolbarContentBuilder private func toolbar(_ rows: [ListEntry]) -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) { addTunesButton }
        // The menu states the archived setting, so it waits until the setting is read.
        if let showArchived = model.showArchived {
            // One Menu keeps its divider and destructive styling; loose secondary items lose the divider.
            ToolbarItem(placement: .primaryAction) { moreMenu(rows, showArchived: showArchived) }
        }
    }

    /// What Play, Shuffle, and the line under them act on, or nil while they are disabled: with no
    /// tunes, while selecting, and until the Apple Music access has read.
    private func playOffer(_ rows: [ListEntry]) -> ListPlayAvailability? {
        selection.isActive ? nil : offer(rows)
    }

    /// ``playOffer(_:)`` whether selecting or not, for the Mac's list head, which keeps the
    /// controls' room while selecting.
    private func offer(_ rows: [ListEntry]) -> ListPlayAvailability? {
        guard !rows.isEmpty, !awaitsAppleMusic else { return nil }
        let report = playReport(rows)
        let playing = listPlaying
        return ListPlayAvailability(
            report: report, canStart: playbackQueue != nil && !(recorders?.isCapturing ?? false),
            playing: playing,
            onPlay: { playing == nil ? startPlaylist(report, shuffled: false) : togglePlaylist() },
            onShuffle: { startPlaylist(report, shuffled: true) })
    }

    /// This list as it plays, or nil while another list or nothing plays.
    private var listPlaying: ListPlayAvailability.Playing? {
        guard let playbackQueue, playbackQueue.listID == list.id else { return nil }
        // Until the tune loads, the transport still plays the tune being left.
        let settled = playbackQueue.isSettled
        return ListPlayAvailability.Playing(
            isPlaying: settled && player?.transport?.isPlaying == true, isSettled: settled,
            playsInBar: player?.playsInBar ?? true, isEmbedStopped: player?.isEmbedStopped ?? false)
    }

    /// Pauses or resumes the list, or plays a link stopped in its embed again, as the bar's Play does.
    private func togglePlaylist() {
        guard playbackQueue?.isSettled == true, let player else { return }
        PlayerPlayState(player).toggle?()
    }

    /// Whether the count and Play wait on the Apple Music access's first read.
    private var awaitsAppleMusic: Bool {
        player?.awaitsAppleMusicAccess == true
    }

    private func playReport(_ rows: [ListEntry]) -> PlaylistReport {
        let online = session?.hasNetwork ?? true
        return playlistReport(
            entries: rows.map {
                $0.playlistEntry(online: online, playsFullSongs: player?.playsFullAppleMusicSongs ?? false)
            },
            playFirst: model.playFirst, playing: plan.playing)
    }

    private func startPlaylist(_ report: PlaylistReport, shuffled: Bool) {
        guard let playbackQueue else { return }
        playbackQueue.startList(listID: list.id, name: list.name, report: report, shuffled: shuffled)
    }

    private func open(_ tuneID: String) {
        if let detailTune {
            detailTune.value = tuneID
        } else {
            pushed = tuneID
        }
    }

    #if os(macOS)
        /// The column title, which counts the selection in its place.
        private var macTitle: String {
            selection.isActive ? TuneSelection.selectedTitle(selection.ids.count) : list.name
        }

        /// Add tunes and the More menu, as glyphs with their names as tooltips.
        @ViewBuilder private func listActions(_ rows: [ListEntry]) -> some View {
            addTunesButton.labelStyle(.iconOnly).help(ListScreen.addTunes)
            if let showArchived = model.showArchived {
                moreMenu(rows, showArchived: showArchived).help(TuneScreen.moreActions)
            }
        }
    #endif

    private var addTunesButton: some View {
        Button(ListScreen.addTunes, systemImage: "plus") { addingTunesTo = list.id }
    }

    /// More, which also asks before deleting the list, so the question points at it.
    private func moreMenu(_ rows: [ListEntry], showArchived: Bool) -> some View {
        Menu {
            moreItems(rows, showArchived: showArchived)
        } label: {
            Label(TuneScreen.moreActions, systemImage: "ellipsis")
                .labelStyle(.iconOnly)
        }
        .coversShell(confirmsDelete)
        .confirmationDialog(
            DeleteListMessage.title(list.name), isPresented: $confirmsDelete, titleVisibility: .visible
        ) {
            Button(DeleteListMessage.delete, role: .destructive) {
                Task {
                    if await model.delete() { onDeleted() }
                }
            }
        } message: {
            Text(DeleteListMessage.message)
        }
    }

    @ViewBuilder private func moreItems(_ rows: [ListEntry], showArchived: Bool) -> some View {
        if !rows.isEmpty {
            SelectButton { selection.enter() }
        }
        Button(ListScreen.rename, systemImage: EditGlyph.systemImage) {
            listSheets?.name(.rename(listID: list.id, name: list.name))
        }
        .disabled(listSheets == nil)
        Toggle(
            ListScreen.showArchived, systemImage: "archivebox",
            isOn: Binding {
                showArchived
            } set: { show in
                Task { await model.setShowArchived(show) }
            })
        Divider()
        Button(ListScreen.deleteList, systemImage: "trash", role: .destructive) { confirmsDelete = true }
    }

    private func row(_ entry: ListEntry, index: Int, count: Int, reorderable: Bool) -> some View {
        let position = index + 1
        let moves = MovePlace.places(at: index, count: count)
        let playAction = ListRowPlay.action(
            for: entry, playFirst: model.playFirst, loaded: { player?.holds(.recording, id: $0) ?? false },
            downloading: { transfers?.isDownloading($0) ?? false }, playing: plan.playing.keeping(loadedIn: player),
            // A row never waits on the Apple Music read: it may change its choice once, at launch.
            online: session?.hasNetwork ?? true, playsFullSongs: player?.playsFullAppleMusicSongs ?? false)
        let isCurrent = ListRowPlay.isNowPlaying(
            listID: list.id, playingListID: playbackQueue?.listID, currentTuneID: playbackQueue?.currentKey,
            tuneID: entry.tune.id)
        let note = ListRowText.note(hasAction: playAction != nil, isCurrent: isCurrent)
        let tuneRow = TuneRow(
            tune: entry.tune, userTune: entry.userTune, instruments: model.instruments, position: position,
            note: note)
        let edit: @MainActor () -> Void = { open(entry.tune.id) }
        let remove: @MainActor () -> Void = { Task { await model.remove(entry) } }
        let scans = TuneRowActions.scansAction(
            tuneID: entry.tune.id, tunesWithScans: scanTunes, origin: .list(id: list.id),
            actions: tuneScreenActions)
        return HStack(spacing: spacing(4)) {
            if detailTune != nil || selection.isActive {
                // The list's selection drives the detail column, or is the selection.
                tuneRow
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .moveAccessibilityActions(reorderable: reorderable, places: moves) { model.move(entry, to: $0) }
                    #if os(macOS)
                        .selectionRow($selection, row: entry.tune.id, title: entry.tune.title)
                    #endif
            } else {
                Button {
                    pushed = entry.tune.id
                } label: {
                    tuneRow
                        .foregroundStyle(.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                // The automatic style takes the list's row highlight; the play button beside it
                // keeps its own tap through its label-only style.
                .buttonStyle(.automatic)
                .moveAccessibilityActions(reorderable: reorderable, places: moves) { model.move(entry, to: $0) }
                .matchedTransitionSource(id: entry.tune.id, in: zoom)
            }
            if !selection.isActive {
                ListRowPlayButton(entry: entry, action: playAction, listID: list.id)
            }
        }
        // Before the row's tag, background, and move rule: the visibility watch wraps the row, and
        // a wrapper around them hides them from the list.
        .scrollAnchorRow(entry.id)
        .selectableRowActions(id: entry.id, isSelecting: selection.isActive, selectionID: entry.tune.id) {
            RowSwipeAction(.removeFromList, perform: remove)
            RowSwipeAction(.edit, perform: edit)
            if let scans { RowSwipeAction(.scans, perform: scans) }
        } menu: {
            if let scans { RowMenuButton(.scans, perform: scans) }
            RowMenuButton(.edit, perform: edit)
            if reorderable { MoveSubmenu(places: moves) { model.move(entry, to: $0) } }
            RowMenuButton(.removeFromList, perform: remove)
            Divider()
            SelectButton { selection.enter(with: entry.tune.id) }
        } preview: {
            TunePreview(entry: entry.catalogEntry, instruments: model.instruments)
        }
        .playingRowBackground(
            isPlaying: isCurrent && !selection.isActive,
            isSelected: TuneSelection.rowIsSelected(entry.tune.id, selection: selection, detailTune: detailTune)
        )
        .statusRingOnFill(
            isCurrent && !selection.isActive
                || TuneSelection.rowIsSelected(entry.tune.id, selection: selection, detailTune: detailTune)
        )
        .accessibilityFocused($focusedRow, equals: entry.tune.id)
        #if os(macOS)
            .macRowSelected(TuneSelection.rowIsSelected(entry.tune.id, selection: selection, detailTune: detailTune))
        #endif
        .tag(entry.tune.id)
        .moveDisabled(!reorderable)
    }

    private func move(_ indices: IndexSet, _ offset: Int) {
        guard indices.count == 1, let from = indices.first else { return }
        model.move(from: from, to: MovePlace.dropTarget(from: from, offset: offset))
    }

    @ViewBuilder private func emptyState(_ rows: [ListEntry]) -> some View {
        if model.entries.isEmpty {
            ContentUnavailableView {
                Label(ListScreen.emptyTitle, systemImage: Destination.lists.systemImage)
            } description: {
                Text(ListScreen.emptyHint)
            } actions: {
                Button(ListScreen.addTunes) { addingTunesTo = list.id }
                    .buttonStyle(.filled)
            }
        } else if rows.isEmpty {
            ContentUnavailableView {
                Label(ListScreen.allArchivedTitle, systemImage: Destination.lists.systemImage)
            } description: {
                Text(ListScreen.archivedHint)
            } actions: {
                Button(ListScreen.showArchived) { Task { await model.setShowArchived(true) } }
                    .buttonStyle(.filled)
            }
        }
    }
}

#if os(iOS)
    /// The list's name as the first heading of the page, which scrolls away under the bar.
    private struct ListNameHeading: View {
        let name: String
        let onShows: (Bool) -> Void

        var body: some View {
            Text(name)
                .contentMask()
                .pageTitleFont()
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .onScrollVisibilityChange(threshold: 0.5, onShows)
        }
    }
#endif
