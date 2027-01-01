import CrosstuneDesign

#if os(iOS)
    import CrosstuneStore
    import SwiftUI

    /// The regular-width iPad frame: a tab view that is a sidebar in wide windows and a top bar
    /// in narrow ones, each tab a split of its content and the tune, recording page, or settings
    /// page it opens, Record in the bar's prominent slot, the player in a bottom bar at the
    /// window's lower edge, and the Now Playing panel at its trailing edge where it fits.
    struct PadShell: View {
        private let player: PlayerModel
        private let stage: EmbedStage
        @Bindable private var place: ShellPlace
        /// Changes when the Recordings tab should come forward.
        private let recordingsShown: Int
        private let onRecord: @MainActor () -> Void

        @Environment(\.store) private var store
        @Environment(\.listSheets) private var listSheets
        @Environment(CatalogModel.self) private var catalog: CatalogModel?
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @Environment(\.catalogCounts) private var counts
        @Environment(\.recordCover) private var recordCover
        /// Read from inside the tabs, since the tab view sets it only for its own content.
        @State private var inSidebar = false
        @State private var rowsHidden = false
        /// Nil until the first read, so a list open before the lists load is not taken for a
        /// deleted one.
        @State private var lists: LiveQuery<[ListSummary]?>?
        @State private var deleting: ListSummary?
        @State private var recordPulse = RecordTabPulse()
        @State private var tabWidth = PadTabWidth()
        /// Made once, so the screens' environment stays the same from one shell pass to the next.
        @State private var tabTunes: [Destination: ShellValue<String?>]
        @State private var scrollAnchors: [Destination: ShellValue<String?>]
        @State private var tabRecordings: [Destination: ShellValue<String?>]
        @State private var openList: ShellValue<SidebarItem>
        /// What the Recordings screen pushes, and its title, while it fills its tab.
        @State private var recordingsPath: ShellValue<PagePath>
        @State private var recordingsTitle = RootTitleCollapse()
        @Environment(\.legibilityWeight) private var legibilityWeight

        init(
            player: PlayerModel, stage: EmbedStage, place: ShellPlace, recordingsShown: Int,
            onRecord: @escaping @MainActor () -> Void
        ) {
            self.player = player
            self.stage = stage
            self.place = place
            self.recordingsShown = recordingsShown
            self.onRecord = onRecord
            _tabTunes = State(
                initialValue: Dictionary(
                    uniqueKeysWithValues: Destination.allCases.map { ($0, place.listedTuneValue(in: $0)) }))
            _tabRecordings = State(
                initialValue: Dictionary(
                    uniqueKeysWithValues: Destination.allCases.map { ($0, place.recordingValue(in: $0)) }))
            _recordingsPath = State(initialValue: place.stackPathValue(in: .recordings))
            _scrollAnchors = State(initialValue: Self.perDestination(\.scrollAnchors, of: place))
            _openList = State(
                initialValue: ShellValue {
                    PadTab.openList(place: place)
                } set: {
                    PadTab.openList($0, place: place)
                })
        }

        /// One value per destination, each reading and writing that destination's entry in `place`.
        private static func perDestination(
            _ field: ReferenceWritableKeyPath<ShellPlace, [Destination: String]>, of place: ShellPlace
        ) -> [Destination: ShellValue<String?>] {
            Dictionary(
                uniqueKeysWithValues: Destination.allCases.map { destination in
                    let value = ShellValue {
                        place[keyPath: field][destination]
                    } set: {
                        place[keyPath: field][destination] = $0
                    }
                    return (destination, value)
                })
        }

        var body: some View {
            PadNowPlayingColumn(player: player, stage: stage, tabWidth: tabWidth) {
                tabs
            }
        }

        private var tabs: some View {
            TabView(selection: selection) {
                Tab(
                    Destination.catalog.title, systemImage: Destination.catalog.systemImage,
                    value: PadSlot.tab(.destination(.catalog))
                ) {
                    split(.catalog)
                }
                // Every choice after Any is a status, whose id is that status.
                ForEach(StatusScope.choices(counts?.value ?? nil).dropFirst()) { choice in
                    Tab(choice.label, systemImage: choice.systemImage, value: PadSlot.tab(.status(choice.id))) {
                        split(.catalog)
                    }
                    .badge(sidebarCount(choice.count))
                    // A loose sidebar-only tab rather than a `TabSection`, which draws below every
                    // loose tab. iPadOS cannot indent a tab.
                    .tabPlacement(.sidebarOnly)
                    .hidden(rowsHidden)
                }
                destinationTab(.recordings)
                destinationTab(.tuner)
                destinationTab(.lists)
                ForEach(loadedLists ?? []) { list in
                    Tab(list.name, systemImage: Destination.lists.systemImage, value: PadSlot.tab(.list(id: list.id))) {
                        split(.lists)
                    }
                    .badge(sidebarCount(list.count))
                    .tabPlacement(.sidebarOnly)
                    .hidden(rowsHidden)
                    .listRowActions(
                        onEdit: { listSheets?.name(.rename(listID: list.id, name: list.name)) },
                        onDelete: { deleting = list })
                }
                Tab(SidebarItem.newList, systemImage: "plus", value: PadSlot.newList) {
                    Color.clear
                }
                .tabPlacement(.sidebarOnly)
                .hidden(rowsHidden)
                .disabled(listSheets == nil)
                destinationTab(.settings)
                // Left out rather than hidden where Record is no tab, since the search role it
                // would fall back to draws a search field in the iPad's bars.
                if RecordControl.isTab {
                    Tab(value: PadSlot.record, role: RecordControl.tabRole) {
                        Color.clear
                    } label: {
                        Label {
                            Text(RecordControl.shortLabel)
                        } icon: {
                            RecordTabDot(pulse: recordPulse, enabled: recordIsEnabled)
                        }
                    }
                    .accessibilityLabel(RecordControl.label)
                    .disabled(!recordIsEnabled)
                    // Unpinned, a narrow top bar draws it as a plain word on the bar's second page.
                    .tabPlacement(.pinned)
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .offersRecordPulse(recordPulse, enabled: recordIsEnabled)
            // The sidebar breaks its rows' words at accessibility sizes, so the window starts in
            // the top bar there. The person's toggle still wins.
            .defaultAdaptableTabBarPlacement(dynamicTypeSize.isAccessibilitySize ? .tabBar : .automatic)
            .tabViewSidebarHeader {
                // The header has no Select All competing for its edge, so the badge stays while selecting.
                SyncBadgeItem(hidesWhileSelecting: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Our own capsule, since the system bottom accessory spans only the detail column in
            // the sidebar form.
            .overlay(alignment: .bottom) {
                PadBottomBarSlot(player: player, recordPulses: recordPulse.plays, onRecord: onRecord)
            }
            .confirmsListDelete($deleting)
            // No zoom: a sheet cannot zoom out of an overlay, and the system accessory, which can
            // be a zoom source, crashes on iPadOS 26.5.
            .modifier(PlayerPresentations(player: player, stage: stage))
            .task(id: store?.userID) {
                lists = store.map { store in LiveQuery(store, initial: nil) { try ListSummary.fetchAll($0) } }
            }
            .onChange(of: lists?.value) {
                PadTab.closeDeletedList(place: place, lists: loadedLists?.map(\.id))
            }
            // A status set outside the sidebar, as from the filter row or a stats link, opens
            // another status row, where the last status's place does not belong.
            .onChange(of: catalog?.status) {
                place.scrollAnchors[.catalog] = nil
            }
            // Out of the sidebar the status and list rows hide, or the top bar keeps the last one
            // chosen as an extra item that crowds out the tabs. They hide a turn after the form
            // change, since hiding them within it leaves the columns' top inset under the bar.
            .task(id: inSidebar) {
                if inSidebar {
                    rowsHidden = false
                } else {
                    await Task.yield()
                    if !Task.isCancelled { rowsHidden = true }
                }
            }
            .onChange(of: recordingsShown) {
                place.tab = .recordings
            }
        }

        /// The chosen tab, read from the shell's place and the status filter, so a form change
        /// moves a status or list row back to its top-level tab, and a choice writes the place.
        private var selection: Binding<PadSlot> {
            Binding {
                .tab(PadTab.selected(place: place, status: catalog?.status, inSidebar: rowsShown))
            } set: { slot in
                switch slot {
                case .tab(let tab): PadTab.choose(tab, place: place, catalog: catalog, inSidebar: rowsShown)
                case .newList: listSheets?.name(.new)
                // Writes nothing, so the selection reads the current tab back.
                case .record: onRecord()
                }
            }
        }

        private var recordIsEnabled: Bool { TabSlot.recordIsEnabled(cover: recordCover) }

        /// Whether the sidebar's status and list rows show. A hidden row cannot be chosen, so a row
        /// shows as chosen, and a choice reads as the sidebar's, only once the rows show.
        private var rowsShown: Bool { inSidebar && !rowsHidden }

        /// A row's count, shown only in the sidebar: the top bar keeps the last chosen row as an
        /// extra item, where a count would read as a notification badge.
        private func sidebarCount(_ count: Int?) -> Int {
            inSidebar ? count ?? 0 : 0
        }

        /// The lists, nil until the first read.
        private var loadedLists: [ListSummary]? { lists?.value ?? nil }

        private func destinationTab(_ destination: Destination) -> some TabContent<PadSlot> {
            Tab(destination.title, systemImage: destination.systemImage, value: PadSlot.tab(.destination(destination)))
            {
                split(destination)
            }
        }

        /// A tab's columns, with the environment its screens read.
        private func split(_ destination: Destination) -> some View {
            let isSplit = !fillsTab(destination)
            let hasDetail = isSplit && destination != .settings
            return columns(destination)
                .environment(\.inPadSplit, isSplit)
                .environment(\.detailTune, hasDetail ? tabTunes[destination] : nil)
                .environment(\.detailRecording, hasDetail ? tabRecordings[destination] : nil)
                .environment(\.scrollAnchor, scrollAnchors[destination])
                .modifier(PadTabWidthReader(width: tabWidth))
                .background {
                    TabBarPlacementReader { inSidebar = $0 }
                }
        }

        /// Whether the screen shows as every iPhone shows it, with no detail column. The largest
        /// iPhones held sideways have this shell too.
        private func fillsTab(_ destination: Destination) -> Bool {
            destination == .recordings && place.recordingsFillSidewaysTab
        }

        /// Whether the text size leaves no room for the whole Recordings title beside its column's
        /// buttons. At the accessibility sizes the column is wide enough for both.
        private var recordingsTitleNeedsOwnLine: Bool {
            guard !dynamicTypeSize.isAccessibilitySize else { return false }
            return dynamicTypeSize >= (legibilityWeight == .bold ? .xLarge : .xxLarge)
        }

        /// The content column beside the detail column, or the content alone for a destination
        /// with no detail. A fixed pair rather than a `NavigationSplitView`, which in a narrow
        /// portrait window floats the content column over the detail behind a scrim and, with its
        /// visibility pinned, cannot bring it back.
        @ViewBuilder private func columns(_ destination: Destination) -> some View {
            let column = content(destination)
                .toolbarTitleDisplayMode(.inlineLarge)
                .modifier(PadBottomBarClearance(player: player))
            if PadTab.hasDetailColumn(destination) {
                let fillsTab = fillsTab(destination)
                PadColumns(width: tabWidth, listIsLeftmost: !inSidebar, showsDetail: !fillsTab) {
                    // The detail column shows the banners while there is one.
                    column.windowBanner(isActive: fillsTab)
                } detail: {
                    detail(destination)
                        .modifier(PadBottomBarClearance(player: player))
                }
            } else {
                column
            }
        }

        @ViewBuilder private func content(_ destination: Destination) -> some View {
            let screen = column(destination)
            switch destination {
            case .lists:
                NavigationStack(path: $place.listPath) { screen }
                    .environment(\.openList, .listOpener(place))
            case .settings:
                NavigationStack { screen }
                    // A row the root opens replaces the detail column's page rather than pushing here.
                    .environment(\.settingsPageOpener, SettingsPageOpener(place: place))
            case .catalog, .recordings, .tuner:
                NavigationStack { screen }
            }
        }

        @ViewBuilder private func column(_ destination: Destination) -> some View {
            let screen = DestinationScreen(destination: destination).clearsPadBottomBar()
            switch destination {
            case .catalog:
                // The sidebar's header holds the badge in the sidebar form.
                screen.syncBadgeToolbar(leading: true, isShown: !inSidebar)
            case .recordings:
                // One view for both, so a change of List or Map on a phone held sideways keeps where
                // the list is and what is searched.
                let fillsTab = fillsTab(destination)
                screen
                    .rootTitle(
                        destination.title, collapse: recordingsTitle,
                        placement: fillsTab ? .tab : recordingsTitleNeedsOwnLine ? .columnOwnLine : .column
                    )
                    .environment(fillsTab || recordingsTitleNeedsOwnLine ? recordingsTitle : nil)
                    .environment(\.stackPath, fillsTab ? recordingsPath : nil)
                    .environment(
                        \.recordingsMap, RecordingsScreenMap(place, drawnBy: fillsTab ? .screen : .detailColumn))
            case .tuner, .lists, .settings:
                screen
            }
        }

        @ViewBuilder private func detail(_ destination: Destination) -> some View {
            if destination == .settings {
                NavigationStack {
                    SettingsDetail(page: place.settingsPage)
                        .clearsPadBottomBar()
                }
                // A tune pushed over one page does not belong to the next.
                .id(place.settingsPage)
            } else {
                NavigationStack {
                    PadDetail(
                        detail: (place.tabPaths[destination] ?? PagePath()).detail,
                        recordingsMap: destination == .recordings ? place.recordingsMap : nil,
                        onCloseRecording: { place.tabPaths[destination]?.recording = nil },
                        onCloseTune: { place.tabPaths[destination]?.tune = nil }
                    )
                    .clearsPadBottomBar()
                }
                .windowBanner()
                // A tune page opens one of its lists on the Lists tab, never over the detail column.
                .environment(\.sidebarSelection, openList)
            }
        }

    }

    /// The bottom bar while it has anything to hold and no selection hides it. Its own view, so
    /// the player loading redraws the bottom bar rather than the whole shell.
    private struct PadBottomBarSlot: View {
        let player: PlayerModel
        let recordPulses: Int
        let onRecord: @MainActor () -> Void

        @Environment(\.selecting) private var selecting
        @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
        @Environment(\.playerWindow) private var window

        var body: some View {
            let isShown = PadBottomBar.isShown(showsRecord: !RecordControl.isTab, player, playback, in: window)
            ZStack {
                if selecting?.isCovered != true && isShown {
                    GlassEffectContainer {
                        PadBottomBar(
                            player: player, showsRecord: !RecordControl.isTab, recordPulses: recordPulses,
                            onRecord: onRecord)
                    }
                    .padding(.horizontal, PadStyle.bottomBarSideMargin)
                    .padding(.bottom, PadStyle.bottomBarInset)
                    // The player's bar leaves its rise to the bottom bar, so a capsule that arrives with
                    // it brings it in.
                    .phoneTransition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .phoneAnimation(.snappy, value: isShown)
        }
    }

    /// Tells a column's screens how much room the bottom bar takes while it shows.
    private struct PadBottomBarClearance: ViewModifier {
        let player: PlayerModel

        @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
        @Environment(\.playerWindow) private var window

        func body(content: Content) -> some View {
            let bottomBarShown = PadBottomBar.isShown(
                showsRecord: !RecordControl.isTab, player, playback, in: window)
            content.environment(
                \.padBottomBarClearance, PadStyle.bottomBarClearance(bottomBarShown: bottomBarShown))
        }
    }

    /// The tab view's width, which every tab's columns share. A reference, so a resize redraws
    /// the columns that read it rather than the whole shell and every tab's screens.
    @MainActor @Observable
    private final class PadTabWidth {
        var value: CGFloat = 0
        /// Whether the Now Playing panel fits in the width beside the sidebar, the panel's
        /// included. The same with the panel shown or not, so showing it never hides it again.
        /// Kept apart from `value`, so a resize redraws the panel only when the fit changes.
        var panelFits = false
    }

    extension EnvironmentValues {
        /// The width the Now Playing panel takes beside the tabs, 0 while it does not show.
        @Entry fileprivate var padPanelWidth: CGFloat = 0
    }

    /// Measures a tab's width, and the room beside the sidebar with the panel's width added back.
    /// The panel's width is read with the layout it was measured in, so the room never takes a
    /// stale width.
    private struct PadTabWidthReader: ViewModifier {
        let width: PadTabWidth

        @Environment(\.padPanelWidth) private var panelWidth

        func body(content: Content) -> some View {
            let panelWidth = panelWidth
            content
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width.value = $0 }
                .onGeometryChange(for: Bool.self) {
                    PadStyle.nowPlayingPanelFits(room: $0.size.width + panelWidth)
                } action: {
                    width.panelFits = $0
                }
        }
    }

    /// The tabs beside the Now Playing panel, which shows where it fits and the person left it
    /// open, at the window's full height, so it stays as the tabs change. Where it fits, the
    /// player's bar opens and closes it; elsewhere the bar opens the full player.
    private struct PadNowPlayingColumn<Content: View>: View {
        let player: PlayerModel
        let stage: EmbedStage
        let tabWidth: PadTabWidth
        @ViewBuilder let content: Content

        @AppStorage(NowPlayingPanel.storageKey) private var isOpen = false
        @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
        @Environment(\.playerWindow) private var window

        var body: some View {
            let fits = tabWidth.panelFits
            let shown = fits && NowPlayingPanel.isShown(isOpen: isOpen, player, playback, in: window)
            let isOpen = $isOpen
            let panel =
                fits
                ? NowPlayingPanelToggle(isOpen: isOpen.wrappedValue, player: player) { isOpen.wrappedValue = $0 }
                : nil
            HStack(spacing: 0) {
                content
                    .environment(\.nowPlayingPanel, panel)
                    .environment(\.padPanelWidth, shown ? PadStyle.nowPlayingPanelWidth : 0)
                if shown {
                    NowPlayingPanel(player: player, stage: stage) { isOpen.wrappedValue = false }
                        .frame(width: PadStyle.nowPlayingPanelWidth)
                        .overlay(alignment: .leading) {
                            Divider().ignoresSafeArea()
                        }
                        .phoneTransition(.move(edge: .trailing))
                }
            }
            .phoneAnimation(.snappy, value: shown)
            .onChange(of: fits && player.showsExpanded(in: window), initial: true) {
                NowPlayingPanel.answerFullPlayerRequest(player, panel: panel, in: window)
            }
        }
    }

    /// The content column at its share of the tab's width beside the detail column. The column
    /// sits on `surface` where it is the leftmost, that is, where no sidebar shows. Without the
    /// detail column it has the whole width.
    private struct PadColumns<Content: View, Detail: View>: View {
        let width: PadTabWidth
        let listIsLeftmost: Bool
        let showsDetail: Bool
        @ViewBuilder let content: Content
        @ViewBuilder let detail: Detail

        var body: some View {
            HStack(spacing: 0) {
                content
                    .frame(width: showsDetail ? PadStyle.contentColumnWidth(in: width.value) : nil)
                    .environment(\.columnIsLeftmost, showsDetail && listIsLeftmost)
                if showsDetail {
                    Divider().ignoresSafeArea()
                    detail
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// Reports whether the tab view around it shows as a sidebar.
    private struct TabBarPlacementReader: View {
        let onChange: @MainActor (Bool) -> Void

        @Environment(\.tabBarPlacement) private var placement

        var body: some View {
            Color.clear
                .onChange(of: placement == .sidebar, initial: true) { _, inSidebar in onChange(inSidebar) }
        }
    }
#endif
