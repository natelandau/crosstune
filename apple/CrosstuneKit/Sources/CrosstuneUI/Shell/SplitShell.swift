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
        static let sidebarMinWidth: CGFloat = 200
        static let contentIdealWidth: CGFloat = 340
        static let contentMinWidth: CGFloat = 300

        /// The least width the detail column keeps beside the Now Playing panel: the dock's for
        /// `dock`, what is loaded, and never less than the page's own, `pageMinWidth`, which the
        /// column cannot shrink past.
        static func leastDetailWidth(dock: PlayerDockBar.Controls, pageMinWidth: CGFloat) -> CGFloat {
            max(PlayerDockBar.leastWidth(dock), pageMinWidth)
        }

        /// Whether the Now Playing panel fits in `room`, the detail column's width with the panel's
        /// added back: only where the panel at its narrowest leaves the detail column
        /// ``leastDetailWidth(dock:pageMinWidth:)``. Elsewhere the panel stays hidden and the dock
        /// drops its button. Wider than that, ``panelMaxWidth(room:dock:pageMinWidth:)`` keeps the
        /// panel within the room, so a narrowing window shrinks it before it hides. The same with
        /// the panel shown or not, so showing it never hides it again.
        static func panelFits(room: CGFloat, dock: PlayerDockBar.Controls, pageMinWidth: CGFloat) -> Bool {
            room - MacStyle.nowPlayingPanelMinWidth >= leastDetailWidth(dock: dock, pageMinWidth: pageMinWidth)
        }

        /// The widest the person can drag the panel in `room`: where the detail column still keeps
        /// its least width, within the panel's own range, so a drag stops before the panel would
        /// no longer fit.
        static func panelMaxWidth(room: CGFloat, dock: PlayerDockBar.Controls, pageMinWidth: CGFloat) -> CGFloat {
            let fitting = room - leastDetailWidth(dock: dock, pageMinWidth: pageMinWidth)
            return max(MacStyle.nowPlayingPanelMinWidth, min(MacStyle.nowPlayingPanelMaxWidth, fitting))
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
        @Environment(\.openSheets) private var openSheets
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
        @State private var columnWidths = MacColumnWidths()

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
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { columnWidths.window = $0 }
                // The sidebar always offers Play for lists, and the Lists screen beside it shares
                // its read.
                .sharesListPlayability()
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
                .background { UnusedEscape { closesOpenPlace() } }
                #if DEBUG
                    .opensForSample(.recordingsMap, when: recordingsMap?.places.isEmpty == false) {
                        place.recordingsMap.open(place.recordingsMap.places.first?.key)
                    }
                #endif
        }

        /// Closes the place open on the recordings map. Returns false where none is open, where a
        /// page covers the map, or under a sheet, whose keys can reach the shell.
        private func closesOpenPlace() -> Bool {
            guard let recordingsMap, recordingsMap.view == .map, recordingsMap.openPlace != nil,
                place.detailPath.detail == .placeholder, openSheets?.isCovered != true
            else { return false }
            recordingsMap.open(nil)
            return true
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
                        .onGeometryChange(for: CGFloat.self, of: \.size.width) { columnWidths.content = $0 }
                        .navigationSplitViewColumnWidth(min: Self.contentMinWidth, ideal: Self.contentIdealWidth)
                        .environment(\.detailTune, detailTune)
                        .environment(\.detailRecording, detailRecording)
                        .environment(
                            \.recordingsMap,
                            place.sidebar == .recordings ? RecordingsScreenMap(place, drawnBy: .detailColumn) : nil
                        )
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
                player: player, stage: stage, columnWidths: columnWidths, sidebarHidden: sidebarHidden,
                twoColumn: twoColumn, pageMinWidth: pageMinWidth(twoColumn: twoColumn))
        }

        /// The least width the detail column's page takes: a recording page's, which holds the
        /// practice view's fixed controls, the map's, or any other page's beside the Now Playing panel.
        private func pageMinWidth(twoColumn: Bool) -> CGFloat {
            if !twoColumn, case .recording = place.detailPath.detail { return RecordingScreen.minimumWidth }
            // The map keeps its width under a tune.
            if !twoColumn, recordingsMap?.view == .map { return macMapMinimumWidth }
            return PageStyle.nowPlayingDetailMinWidth
        }

        private var sidebar: some View {
            MacSidebar(
                selection: sidebarSelection, lists: loadedLists, counts: counts?.value ?? nil,
                canRecord: recordShows, onRecord: onRecord.callAsFunction, newList: newList
            )
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { columnWidths.sidebar = $0 }
            .navigationSplitViewColumnWidth(min: Self.sidebarMinWidth, ideal: Self.sidebarIdealWidth)
        }

        /// The map beside the Recordings list, nil beside any other column.
        private var recordingsMap: RecordingsMapModel? {
            place.sidebar == .recordings ? place.recordingsMap : nil
        }

        private var detail: some View {
            RecordingsMapColumn(map: recordingsMap, hasPage: place.detailPath.detail != .placeholder) { isOverMap in
                detailPage(isOverMap: isOverMap)
            }
            // Inside the dock, so the banner rises clear of it.
            .windowBanner()
            // One dock for the column, so the embed it hosts never moves to a layer that is hidden.
            .playerDock(player, stage: stage)
        }

        private func detailPage(isOverMap: Bool) -> some View {
            let detail = place.detailPath.detail
            let covered = if case .recording = detail { true } else { false }
            return ZStack {
                // The tune page stays mounted under a recording page, so closing that returns to
                // the tune as it was left, scrolled where it was. Over the map with no tune there is
                // nothing to return to but the map.
                if !isOverMap || place.detailPath.tune != nil {
                    tunePage(isOverMap: isOverMap)
                        .opacity(covered ? 0 : 1)
                        .disabled(covered)
                        .accessibilityHidden(covered)
                }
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
        }

        @ViewBuilder private func tunePage(isOverMap: Bool) -> some View {
            if let detailTune = place.detailPath.tune {
                TuneScreen(tuneID: detailTune, onClose: isOverMap ? closeTune : nil)
            } else {
                TuneDetailPlaceholder()
            }
        }

        private func closeTune() {
            place.detailPath.tune = nil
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

    /// Runs `action` on an Escape that nothing in the window used, whether or not a view has the
    /// keyboard. It leaves an Escape pressed in a popover, whose keys also reach the window under
    /// it. `action` returns whether it used the key.
    ///
    /// Never an `onKeyPress` around the split view: one there, even one that ignores the key, keeps
    /// Escape from the `onKeyPress` of a field in a column.
    private struct UnusedEscape: NSViewRepresentable {
        let action: @MainActor () -> Bool

        func makeNSView(context: Context) -> UnusedEscapeView { UnusedEscapeView() }

        func updateNSView(_ view: UnusedEscapeView, context: Context) { view.action = action }
    }

    private final class UnusedEscapeView: NSView {
        private static let escapeKeyCode: UInt16 = 53

        var action: @MainActor () -> Bool = { false }

        /// Whether a popover over the window has the keyboard.
        private var isUnderPopover: Bool { window?.childWindows?.contains(where: \.isKeyWindow) ?? false }

        // AppKit sends an Escape that no view used, a text view included, through the window's views
        // as a key equivalent. It can send one press twice. A repeat is a key held down since it
        // did something else, such as empty a search.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard event.type == .keyDown, event.keyCode == Self.escapeKeyCode, !event.isARepeat,
                event.modifierFlags.isDisjoint(with: [.shift, .control, .option, .command]), !isUnderPopover
            else { return super.performKeyEquivalent(with: event) }
            return action()
        }
    }

    /// The Now Playing panel as the window's trailing column, open or closed as this device keeps
    /// it, and the panel the dock opens and closes. On the detail column, so the panel sits
    /// beside the dock rather than under it, and replaces nothing in the sidebar. It shows only
    /// where it fits beside the dock; elsewhere it stays hidden, the dock drops its button, and the
    /// person's choice stays for a wider window.
    private struct NowPlayingInspector: ViewModifier {
        let player: PlayerModel
        let stage: EmbedStage
        let columnWidths: MacColumnWidths
        let sidebarHidden: Bool
        let twoColumn: Bool
        /// The least width of the page in the detail column.
        let pageMinWidth: CGFloat

        @AppStorage(NowPlayingPanel.storageKey) private var isOpen = false
        /// Whether the system folded the open panel away for a narrow window.
        @State private var collapsed = false
        @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
        @Environment(\.playerWindow) private var window

        func body(content: Content) -> some View {
            let isOpen = $isOpen
            let collapsed = $collapsed
            let layout = MacColumnWidths.Layout(
                sidebarHidden: sidebarHidden, twoColumn: twoColumn,
                dock: PlayerDockBar.Controls(player, playback), pageMinWidth: pageMinWidth)
            let hasRoom = columnWidths.panelFits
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
                        .modifier(NowPlayingPanelColumnWidth(columnWidths: columnWidths))
                }
                .onChange(of: layout, initial: true) { columnWidths.layout = layout }
                .onChange(of: hasRoom) { if hasRoom { self.collapsed = false } }
                // The dock's button and the embed above the dock follow what shows, so a folded
                // panel reads as closed there. Where the panel does not fit, the dock has no button.
                .environment(
                    \.nowPlayingPanel,
                    hasRoom
                        ? NowPlayingPanelToggle(isOpen: self.isOpen && !self.collapsed, player: player) { open in
                            collapsed.wrappedValue = false
                            isOpen.wrappedValue = open
                        } : nil)
        }
    }

    /// The Now Playing panel's width range in the inspector column. Apart from the inspector, so
    /// a resize that moves the widest redraws only this, never the panel.
    private struct NowPlayingPanelColumnWidth: ViewModifier {
        let columnWidths: MacColumnWidths

        func body(content: Content) -> some View {
            content.inspectorColumnWidth(
                min: MacStyle.nowPlayingPanelMinWidth, ideal: MacStyle.nowPlayingPanelWidth,
                // A drag stops where the panel still fits, and the system restores it no wider.
                max: columnWidths.panelMaxWidth)
        }
    }

    /// The window's width and the sidebar's and content column's, which give the room the detail
    /// column has for the Now Playing panel. None of them changes as the panel shows or hides,
    /// so the room is the same either way. A reference that publishes only whether the panel fits
    /// and its widest, so a resize redraws only what reads those as they change.
    @MainActor @Observable
    final class MacColumnWidths {
        /// The columns that show and what the detail column keeps beside the panel.
        struct Layout: Equatable {
            let sidebarHidden: Bool
            let twoColumn: Bool
            let dock: PlayerDockBar.Controls
            /// The least width of the page in the detail column.
            let pageMinWidth: CGFloat
        }

        @ObservationIgnored var layout: Layout? { didSet { update() } }
        @ObservationIgnored var window: CGFloat = .infinity { didSet { update() } }
        @ObservationIgnored var sidebar: CGFloat = 0 { didSet { update() } }
        @ObservationIgnored var content: CGFloat = 0 { didSet { update() } }

        /// Whether the panel fits beside the dock; see ``SplitShell/panelFits(room:dock:pageMinWidth:)``.
        private(set) var panelFits = true
        /// The widest the person can drag the panel; see
        /// ``SplitShell/panelMaxWidth(room:dock:pageMinWidth:)``.
        private(set) var panelMaxWidth = MacStyle.nowPlayingPanelMaxWidth

        /// Publishes a new fit or widest only when it differs, since every resize sets the widths.
        private func update() {
            guard let layout else { return }
            // The detail column's width with the panel's added back: the window less the columns
            // that show.
            let room = window - (layout.sidebarHidden ? 0 : sidebar) - (layout.twoColumn ? 0 : content)
            let fits = SplitShell.panelFits(room: room, dock: layout.dock, pageMinWidth: layout.pageMinWidth)
            if fits != panelFits { panelFits = fits }
            let maxWidth = SplitShell.panelMaxWidth(room: room, dock: layout.dock, pageMinWidth: layout.pageMinWidth)
            if maxWidth != panelMaxWidth { panelMaxWidth = maxWidth }
        }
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
