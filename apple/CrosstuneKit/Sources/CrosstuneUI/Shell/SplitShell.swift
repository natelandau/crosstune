import CrosstuneDesign

#if os(macOS)
    import CrosstuneCommands
    import CrosstuneStore
    import GRDB
    import SwiftUI

    /// The Mac frame: a sidebar of destinations, status filters, and lists, a content column with
    /// the chosen one, and the tune or a recording's page in the detail column. The player docks
    /// across the foot of the detail column, and the Now Playing panel is the window's trailing
    /// column.
    struct SplitShell: View {
        static let sidebarIdealWidth: CGFloat = 240
        nonisolated static let sidebarMinWidth: CGFloat = 200
        static let contentIdealWidth: CGFloat = 340
        nonisolated static let contentMinWidth: CGFloat = 300

        /// Whether a window `windowWidth` wide holds the Now Playing panel at its least width
        /// beside a detail page of its least width and the other columns that show at theirs.
        /// Read from the window's width, which the panel showing or not leaves the same, so a
        /// close the person makes there is never taken for the system folding the panel.
        nonisolated static func panelHasRoom(windowWidth: CGFloat, sidebarHidden: Bool, twoColumn: Bool) -> Bool {
            let columns = (sidebarHidden ? 0 : sidebarMinWidth) + (twoColumn ? 0 : contentMinWidth)
            return windowWidth - columns >= MacStyle.nowPlayingPanelMinWidth + PageStyle.nowPlayingDetailMinWidth
        }

        let store: CrosstuneStore
        let player: PlayerModel
        let stage: EmbedStage
        @Bindable var place: ShellPlace
        /// Changes when the Recordings screen should come forward.
        let recordingsShown: Int
        /// The sidebar's and the toolbar's Record.
        let onRecord: MenuAction
        /// The empty Recordings screen's own Record, reported with that screen as its source.
        let onRecordFromRecordings: MenuAction

        @Environment(\.listSheets) private var listSheets
        @Environment(\.selecting) private var selecting
        @Environment(\.catalogCounts) private var counts
        @Environment(CatalogModel.self) private var catalog: CatalogModel?
        /// Nil until the first read, so a list chosen before the lists load is not taken for a deleted one.
        @State private var lists: LiveQuery<[ListSummary]?>?
        /// One value for both layouts, since a visibility means a different set of columns in a
        /// two-column split than in a three-column one.
        @State private var sidebarHidden = false
        /// The detail column's tune as the screens see it. A recording page takes the column, and
        /// opening any tune closes it.
        @State private var detailTune: ShellValue<String?>
        @State private var detailRecording: ShellValue<String?>
        @State private var openedRow: ShellValue<SidebarItem>
        @State private var panelRoom = MacPanelRoom()

        init(
            store: CrosstuneStore, player: PlayerModel, stage: EmbedStage, place: ShellPlace,
            recordingsShown: Int, onRecord: MenuAction, onRecordFromRecordings: MenuAction
        ) {
            self.store = store
            self.player = player
            self.stage = stage
            self.place = place
            self.recordingsShown = recordingsShown
            self.onRecord = onRecord
            self.onRecordFromRecordings = onRecordFromRecordings
            _detailTune = State(initialValue: place.listedTuneValue())
            _detailRecording = State(initialValue: place.recordingValue())
            _openedRow = State(
                initialValue: ShellValue {
                    place.sidebar
                } set: {
                    place.sidebar = $0
                })
        }

        /// The lists the sidebar shows, in the musician's order.
        nonisolated static func sidebarLists(_ db: Database) throws -> [ListSummary] {
            try ListSummary.fetchAll(db)
        }

        /// Whether `item` fills the content and detail columns rather than pairing a content
        /// column with the tune it opens. The tuner opens nothing to show beside it.
        nonisolated static func fillsDetail(_ item: SidebarItem) -> Bool {
            item == .tuner
        }

        /// Whether the sidebar is hidden with `columns`. A two-column split's double column is the
        /// sidebar and the detail; a three-column split's is the content and the detail.
        nonisolated static func sidebarHidden(_ columns: NavigationSplitViewVisibility, twoColumn: Bool) -> Bool {
            if columns == .detailOnly { return true }
            return !twoColumn && columns == .doubleColumn
        }

        /// The columns that show, with the sidebar hidden or not.
        nonisolated static func visibility(sidebarHidden: Bool, twoColumn: Bool) -> NavigationSplitViewVisibility {
            guard sidebarHidden else { return .all }
            return twoColumn ? .detailOnly : .doubleColumn
        }

        var body: some View {
            split
                // The sidebar always offers Play for lists, and the Lists screen beside it shares
                // its read.
                .sharesListPlayability()
                .onGeometryChange(for: MacPanelRoom.Fits.self) {
                    MacPanelRoom.Fits(windowWidth: $0.size.width)
                } action: {
                    panelRoom.fits = $0
                }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                // The dock shows a link's player in full, so a play here must not leave a full player
                // waiting to open.
                .onChange(of: player.isExpanded, initial: true) {
                    if player.isExpanded && player.item?.link != nil { player.isExpanded = false }
                }
                .task(id: store.userID) {
                    lists = LiveQuery(store, initial: nil) { try Self.sidebarLists($0) }
                }
                .onChange(of: recordingsShown) {
                    place.sidebar = .recordings
                }
                .onChange(of: lists?.value) {
                    guard let loaded = lists?.value ?? nil else { return }
                    place.sidebar = place.sidebar.kept(among: loaded.map(\.list))
                }
                .onChange(of: place.sidebar, initial: true) { syncSidebar(place: place, catalog: catalog) }
                .onChange(of: catalog?.status) { syncSidebar(place: place, catalog: catalog) }
        }

        @ViewBuilder private var split: some View {
            // The two layouts are different split views, so moving between them rebuilds the
            // sidebar, which keeps its selection in the place and scrolls back to it.
            if Self.fillsDetail(place.sidebar) {
                NavigationSplitView(columnVisibility: columns(twoColumn: true)) {
                    sidebar
                } detail: {
                    withShellToolbar(DestinationScreen(destination: .tuner))
                        .playerDock(player, stage: stage)
                        .columnBackground()
                        .modifier(inspector(twoColumn: true))
                        .environment(\.detailTune, detailTune)
                        .environment(\.sidebarSelection, openedRow)
                }
            } else {
                NavigationSplitView(columnVisibility: columns(twoColumn: false)) {
                    sidebar
                } content: {
                    withShellToolbar(content)
                        .columnBackground()
                        .navigationSplitViewColumnWidth(min: Self.contentMinWidth, ideal: Self.contentIdealWidth)
                        .environment(\.detailTune, detailTune)
                        .environment(\.detailRecording, detailRecording)
                        .environment(\.sidebarSelection, openedRow)
                        .environment(\.startRecording, recordShows ? onRecordFromRecordings : nil)
                } detail: {
                    detail
                        .columnBackground()
                        .modifier(inspector(twoColumn: false))
                        .environment(\.detailTune, detailTune)
                        .environment(\.sidebarSelection, openedRow)
                }
            }
        }

        private func inspector(twoColumn: Bool) -> NowPlayingInspector {
            NowPlayingInspector(
                player: player, stage: stage, panelRoom: panelRoom, sidebarHidden: sidebarHidden,
                twoColumn: twoColumn)
        }

        private var sidebar: some View {
            MacSidebar(
                selection: sidebarSelection, lists: loadedLists, counts: counts?.value ?? nil,
                canRecord: recordShows, onRecord: onRecord.callAsFunction, newList: newList
            )
            .navigationSplitViewColumnWidth(min: Self.sidebarMinWidth, ideal: Self.sidebarIdealWidth)
        }

        @ViewBuilder private var detail: some View {
            let detail = place.detailPath.detail
            let covered = if case .recording = detail { true } else { false }
            ZStack {
                // The tune page stays mounted under a recording page, so closing that returns to
                // the tune as it was left, scrolled where it was.
                tunePage
                    .opacity(covered ? 0 : 1)
                    .disabled(covered)
                    .accessibilityHidden(covered)
                if case .recording(let id) = detail {
                    // Its own stack, so the trim and split editors push over the page alone.
                    NavigationStack {
                        RecordingPage(
                            recordingID: id,
                            parent: RecordingPageParent(showsClose: true) { place.detailPath.recording = nil })
                    }
                    // The practice view's mode selector and controls hold a fixed width, so the
                    // column never squeezes it narrower than they need.
                    .frame(minWidth: RecordingScreen.minimumWidth)
                }
            }
            // Inside the dock, so the banner rises clear of it.
            .windowBanner()
            // One dock for the column, so the embed it hosts never moves to a layer that is hidden.
            .playerDock(player, stage: stage)
        }

        @ViewBuilder private var tunePage: some View {
            if let detailTune = place.detailPath.tune {
                TuneScreen(tuneID: detailTune)
            } else {
                TuneDetailPlaceholder()
            }
        }

        /// A selecting screen's toolbar holds only what acts on the selection.
        private var recordShows: Bool { selecting?.isCovered != true }

        /// True while the sidebar is open, so its own record button replaces the toolbar's.
        private var sidebarHoldsRecord: Bool { !sidebarHidden }

        private func columns(twoColumn: Bool) -> Binding<NavigationSplitViewVisibility> {
            Binding {
                Self.visibility(sidebarHidden: sidebarHidden, twoColumn: twoColumn)
            } set: {
                sidebarHidden = Self.sidebarHidden($0, twoColumn: twoColumn)
            }
        }

        /// A row is always chosen: clearing the selection chooses the catalog the content column
        /// falls back to anyway.
        private var sidebarSelection: Binding<SidebarItem?> {
            Binding {
                place.sidebar
            } set: {
                pickSidebarRow($0 ?? .catalog, place: place, catalog: catalog)
            }
        }

        /// The lists, nil until the first read.
        private var loadedLists: [ListSummary]? { lists?.value ?? nil }

        private func newList() {
            listSheets?.name(.new)
        }

        /// The first column after the sidebar, with Record while the sidebar is hidden and the
        /// sync badge.
        private func withShellToolbar(_ column: some View) -> some View {
            column
                .toolbar {
                    if recordShows && !sidebarHoldsRecord {
                        ToolbarItem(placement: .navigation) {
                            RecordToolbarButton(action: onRecord.callAsFunction)
                        }
                    }
                }
                .syncBadgeToolbar()
        }

        @ViewBuilder private var content: some View {
            if case .list(let id) = place.sidebar {
                ListScreen(listID: id)
                    // Each list starts with fresh sheets, dialogs, and moves.
                    .id(id)
            } else if let destination = place.sidebar.destination {
                DestinationScreen(destination: destination)
            }
        }
    }

    /// The Now Playing panel as the window's trailing column, open or closed as this device keeps
    /// it, and the panel the dock opens and closes. On the detail column, so the panel sits
    /// beside the dock rather than under it, and replaces nothing in the sidebar.
    private struct NowPlayingInspector: ViewModifier {
        let player: PlayerModel
        let stage: EmbedStage
        let panelRoom: MacPanelRoom
        let sidebarHidden: Bool
        let twoColumn: Bool

        @AppStorage(NowPlayingPanel.storageKey) private var isOpen = false
        /// Whether the system folded the open panel away for a narrow window.
        @State private var collapsed = false
        @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
        @Environment(\.playerWindow) private var window

        private var hasRoom: Bool {
            panelRoom.fits.hasRoom(sidebarHidden: sidebarHidden, twoColumn: twoColumn)
        }

        func body(content: Content) -> some View {
            let isOpen = $isOpen
            let collapsed = $collapsed
            let shows = NowPlayingPanel.isShown(isOpen: self.isOpen, player, playback, in: window)
            content
                .inspector(
                    isPresented: NowPlayingPanel.presentation(
                        shows: shows, isOpen: isOpen, collapsed: collapsed, hasRoom: hasRoom)
                ) {
                    NowPlayingPanel(player: player, stage: stage) { isOpen.wrappedValue = false }
                        // The panel's stage scrolls in a lazy list that can let go of its row;
                        // the embed then plays on here. The only offscreen host while the panel
                        // shows, since the dock draws nothing above itself then.
                        .modifier(OffscreenEmbed(player: player, stage: stage))
                        .inspectorColumnWidth(
                            min: MacStyle.nowPlayingPanelMinWidth, ideal: MacStyle.nowPlayingPanelWidth,
                            max: MacStyle.nowPlayingPanelMaxWidth)
                }
                .onChange(of: hasRoom) { if hasRoom { self.collapsed = false } }
                // The dock's button and the embed above the dock follow what shows, so a folded
                // panel reads as closed there.
                .environment(
                    \.nowPlayingPanel,
                    NowPlayingPanelToggle(
                        isOpen: self.isOpen && !self.collapsed, player: player, showsOnOpen: hasRoom
                    ) { open in
                        collapsed.wrappedValue = false
                        isOpen.wrappedValue = open
                    })
        }
    }

    /// Whether the Now Playing panel fits the window, which every column's panel reads. A
    /// reference, so a change redraws only what reads it.
    @MainActor @Observable
    final class MacPanelRoom {
        /// Whether the panel fits a window of one width, for each set of columns the window can
        /// show. Measured in place of the width, so a resize redraws nothing until a fit changes.
        nonisolated struct Fits: Equatable {
            private struct Columns: Hashable {
                let sidebarHidden: Bool
                let twoColumn: Bool
            }

            private let fitting: Set<Columns>

            init(windowWidth: CGFloat) {
                var fitting = Set<Columns>()
                for sidebarHidden in [false, true] {
                    for twoColumn in [false, true]
                    where SplitShell.panelHasRoom(
                        windowWidth: windowWidth, sidebarHidden: sidebarHidden, twoColumn: twoColumn)
                    {
                        fitting.insert(Columns(sidebarHidden: sidebarHidden, twoColumn: twoColumn))
                    }
                }
                self.fitting = fitting
            }

            /// Whether the panel fits beside the columns that show.
            func hasRoom(sidebarHidden: Bool, twoColumn: Bool) -> Bool {
                fitting.contains(Columns(sidebarHidden: sidebarHidden, twoColumn: twoColumn))
            }
        }

        var fits = Fits(windowWidth: .infinity)
    }

    extension View {
        /// A content or detail column on the page background, with no toolbar hairline until its
        /// content scrolls under the bar.
        fileprivate func columnBackground() -> some View {
            background(Palette.pageBackground)
                .scrollEdgeEffectStyle(.soft, for: .top)
        }
    }

    /// The musician picked `item` in the Mac sidebar. Picking the Catalog row or a status row is
    /// the only thing that writes the status filter, so a programmatic jump to the catalog
    /// never clears a status the musician set.
    @MainActor
    func pickSidebarRow(_ item: SidebarItem, place: ShellPlace, catalog: CatalogModel?) {
        if case .some(let status) = item.statusFilter, let catalog {
            StatusScope.choose(status, in: catalog)
        }
        place.sidebar = item
        syncSidebar(place: place, catalog: catalog)
    }

    /// Keeps a catalog row in step with the status filter in force, so a set status always shows
    /// as the selected row: after a jump to the catalog, a status set from a stats link or another
    /// window, or a failed write that put the stored filters back.
    @MainActor
    func syncSidebar(place: ShellPlace, catalog: CatalogModel?) {
        guard place.sidebar.statusFilter != nil else { return }
        let row = SidebarItem.catalogRow(status: catalog?.status)
        if place.sidebar != row { place.sidebar = row }
    }
#endif
