import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneDiagnostics
import CrosstuneStore
import CrosstuneSync
import CrosstuneVocabulary
import SwiftUI
import UniformTypeIdentifiers

/// Every recording the musician has made or uploaded, under the account's storage: the unfiled
/// ones, then the filed ones, sorted and searched as the musician asks. iPhone's Recordings tab
/// and the sidebar's Recordings.
public struct RecordingsScreen: View {
    public static let emptyTitle = "No recordings yet"
    public static let emptyHint = "Use the record button to make one, or import an audio file."
    /// The heading over captures that were never saved as recordings.
    public static let unfinishedHeader = "Not saved"

    /// The note beside the count with no account, saying the recordings are only on `device`,
    /// which hands `open` the offer to create one. Nil with an account.
    static func countNote(
        isDevice: Bool, device: DeviceFamily, open: @escaping (AccountOffer) -> Void
    ) -> ListHeaderNote? {
        guard isDevice else { return nil }
        return ListHeaderNote(label: AccountOffer.onlyOnThisDevice(device)) { open(.recordingsOnDevice(for: device)) }
    }

    @Environment(RecordingsModel.self) private var model: RecordingsModel?
    @Environment(\.recordingsMap) private var map
    @Environment(\.phoneIsSideways) private var isSideways

    public init() {}

    public var body: some View {
        Group {
            if let model {
                // With no recordings the list says how to make one.
                let isMapChosen = map?.model.view == .map && !model.hasNoRecordings
                RecordingsContent(
                    model: model, map: map?.model, isMapChosen: isMapChosen,
                    mapPlacement: isMapChosen && map?.drawer == .screen
                        ? (isSideways ? .besideList : .inPlaceOfList) : nil
                )
                .screenView(.recordings, second: isMapChosen ? .recordingsMap : nil)
            } else {
                // Loading is silence.
                Color.clear
            }
        }
        #if os(iOS)
            .navigationTitle(Destination.recordings.title)
        #endif
    }
}

extension RecordingsScreen {
    /// Opens the page of the recording a Mac click or arrow key selected, leaving playback as it
    /// is. Every listed recording opens, whether or not it can play. `source` is the list it was
    /// selected in.
    static func openSelected(
        _ id: String?, from source: ActionSource = .recordings, isListed: (String) -> Bool,
        open: RecordingPageOpener?
    ) {
        guard let id, isListed(id) else { return }
        open?(id, source: source)
    }

    #if os(macOS)
        /// Opens the selected recording's page unless a pointer press made the selection. A click
        /// on a row lands on the row's own button, which opens the page, or on its slot's, which
        /// never does, so the list's selection opens only for the arrow keys. `cause` is the event
        /// the selection came from, nil when there is none.
        static func openSelected(
            _ id: String?, from source: ActionSource = .recordings, isListed: (String) -> Bool,
            open: RecordingPageOpener?, cause: NSEvent.EventType?
        ) {
            guard !(cause.map(isPointerPress) ?? false) else { return }
            openSelected(id, from: source, isListed: isListed, open: open)
        }

        private static func isPointerPress(_ type: NSEvent.EventType) -> Bool {
            switch type {
            case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .otherMouseDown,
                .otherMouseUp:
                true
            default: false
            }
        }
    #endif
}

private struct RecordingsContent: View {
    @Bindable var model: RecordingsModel
    /// The map that can show in place of the list or beside it. Nil where there is none.
    let map: RecordingsMapModel?
    let isMapChosen: Bool
    /// Where this screen draws the map while nothing is selected. Nil where it draws none, as with
    /// the map in a detail column.
    let mapPlacement: RecordingsOwnMap?

    @Environment(SyncEngine.self) private var engine: SyncEngine?
    @Environment(\.detailTune) private var detailTune
    @Environment(\.detailRecording) private var detailRecording
    @Environment(\.openRecordingPage) private var openRecordingPage
    @Environment(\.spacing) private var spacing
    @Environment(\.openSheets) private var openSheets
    @Environment(\.plan) private var planModel: PlanModel?
    @Environment(\.premium) private var premium
    @AppStorage(RecordingSortChoice.storageKey) private var sort = RecordingSortChoice.default
    @FocusState private var searchFocused: Bool
    private var plan: Plan { planModel?.plan ?? .unknown }
    /// Where this screen draws the map now. A selection needs the list, so the map leaves it to show
    /// until the selection ends.
    private var ownMap: RecordingsOwnMap? {
        mapPlacement == .inPlaceOfList && selection.isActive ? nil : mapPlacement
    }
    /// What covers the list, nil while it shows. Beside the map it shows until a place opens.
    private var cover: RecordingsListCover? {
        if ownMap == .inPlaceOfList { return .map }
        return isMapChosen && map?.openPlace != nil ? .place : nil
    }
    /// Whether the map is at the right of the list on a phone held sideways, where the search and
    /// the choice of list or map scroll with the list.
    private var isBesideOwnMap: Bool { ownMap == .besideList }
    @State private var isShown = false
    @State private var pushed: String?
    /// Set when the pushed tune opened from its tune label line, the one place that marks a zoom
    /// source; a flat row's tune line and Go to tune share a tune with other rows.
    @State private var pushZoom: Namespace.ID?
    @State private var importing = false
    @State private var dropTargeted = false
    @State private var showsFilters = false
    @State private var discarding: RecordingFile?
    @State private var selection = TuneSelection()
    #if os(macOS)
        @Environment(PlayerModel.self) private var player: PlayerModel?
        @Environment(\.recordingsMap) private var screenMap
        /// This screen's own Select recordings, never taken for another window's.
        @State private var selectActionID = UUID()
        @Environment(\.startRecording) private var startRecording
        /// The part of the column the no-recordings state may use.
        @State private var emptyStateRoom = MacEmptyStateRoom()
        @AccessibilityFocusState private var isPlaceFocused: Bool
        @State private var listPosition = PlaceListPosition()
    #endif
    @AccessibilityFocusState private var focusedRow: String?
    @Namespace private var zoom
    @Environment(\.store) private var store
    @Environment(\.diagnostics) private var diagnostics
    /// With no account, whether the reminder to create one shows.
    @State private var offerRows: LiveQuery<AccountOfferRows?>?
    /// Hides the reminder at once when answered, so it leaves with an animation instead of
    /// vanishing when the saved answer reaches the live query.
    @State private var reminderDismissed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The offer opened from the note beside the count.
    @State private var accountOffer: AccountOffer?
    /// The no-recordings empty state, held while it draws out as the first recording arrives.
    @State private var emptyPresence = ListRowPresence.hidden
    /// The reminder row, held while it draws in and out.
    @State private var reminderPresence = ListRowPresence.hidden
    #if os(iOS)
        @Environment(\.pulseRecordControl) private var pulseRecordControl
    #endif

    #if os(macOS)
        /// The map while the detail column draws it, nil where this screen does.
        private var mapBesideList: RecordingsScreenMap? {
            screenMap?.drawer == .detailColumn ? screenMap : nil
        }
    #endif

    private var countNote: ListHeaderNote? {
        RecordingsScreen.countNote(isDevice: store?.isDevice == true, device: .current) { accountOffer = $0 }
    }

    /// Whether the reminder should show, from the device store's `rows`.
    private func showsReminder(_ rows: AccountOfferRows) -> Bool {
        rows.showsRecordingsReminder(isPremium: plan.kind == .premium) && !reminderDismissed && !selection.isActive
    }

    /// Whether the list holds the reminder row: while it should show, and on iOS also while it
    /// draws out.
    private var reminderRowShows: Bool {
        reminderPresence.holdsRow(showing: offerRows?.value.map(showsReminder) == true)
    }

    /// The reminder to create an account, as the list's first row, while it shows.
    @ViewBuilder private var reminderRow: some View {
        if reminderRowShows {
            AccountOfferRow(accountOffer: .recordingsReminder) { _ in
                withAnimation(AccountOfferRow.dismissAnimation(reduceMotion: reduceMotion)) { reminderDismissed = true }
                AccountOfferRows.save(.recordingsReminderAnswered, in: store, diagnostics: diagnostics)
            }
            .drawnInList(reminderPresence)
            #if os(macOS)
                .listRowInsets(MacStyle.columnRowInsets(top: 8, bottom: 8))
            #else
                .listRowInsets(
                    EdgeInsets(
                        top: spacing.stackGap, leading: Spacing.rowSideInset, bottom: spacing.stackGap,
                        trailing: Spacing.rowSideInset))
            #endif
            .plainListRow()
            .selectionDisabled()
        }
    }

    /// Whether the empty state for an account with no recordings shows over the list.
    private var hasNoRecordingsAtAll: Bool {
        model.hasNoRecordings && model.unfinished.isEmpty
    }

    /// The no-recordings state on iPhone and iPad, and Nothing matches on every platform, as a
    /// row under the header rows, so a count and its note above never sit under it at large text
    /// sizes.
    @ViewBuilder private func emptyStateRow(_ arrangement: RecordingArrangement?) -> some View {
        #if os(macOS)
            // The Mac draws the no-recordings state over the column instead, as its empty catalog does.
            let showsNoRecordings = false
        #else
            // The presence holds the row while it draws out, as the first recording arrives under it.
            let showsNoRecordings = hasNoRecordingsAtAll || emptyPresence.holdsRow
        #endif
        if showsNoRecordings || model.showsNothingMatches(arrangement) {
            VStack {
                if showsNoRecordings {
                    ContentUnavailableView {
                        Label(RecordingsScreen.emptyTitle, systemImage: Destination.recordings.systemImage)
                            .emptyStateTitle()
                            .emptyStatePart(0)
                    } description: {
                        Text(RecordingsScreen.emptyHint)
                            .emptyStatePart(1)
                    } actions: {
                        Button(RecordingImport.importAudio, action: importAudioFiles)
                            .buttonStyle(.filled)
                            .emptyStatePart(2)
                    }
                    .emptyStateEntrance(.recording, leaving: emptyPresence == .leaving)
                } else {
                    ContentUnavailableView(RecordingsListText.nothingMatches, systemImage: "magnifyingglass")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, spacing(48))
            .plainListRow()
            .selectionDisabled()
        }
    }

    #if os(iOS)
        /// Pulses the record control the first time on this device that the screen shows no
        /// recordings, once its navigation has settled, to point at how to make one.
        private func pulseRecordControlOnce() {
            guard hasNoRecordingsAtAll, !reduceMotion, let pulseRecordControl, RecordPulseHistory().claimFirstPulse()
            else { return }
            pulseRecordControl()
        }
    #endif

    /// With no recordings only a limited account has a count to show: the places it has.
    private var showsCount: Bool {
        !model.hasNoRecordings || planModel.playing.limit != nil
    }

    var body: some View {
        let arrangement = model.arrangement(sort)
        let sheetsOpen = openSheets?.isCovered == true
        #if os(macOS)
            let openPlace = openPlace(in: arrangement)
            let listed = openPlace?.arrangement ?? arrangement
            let source: ActionSource = openPlace == nil ? .recordings : .recordingsMap
        #else
            let listed = arrangement
            let source = ActionSource.recordings
        #endif
        let rows = listed?.views ?? []
        let ids = listed?.ids ?? []
        // More holds only Select, which needs the list.
        let offersMore = !rows.isEmpty && cover == nil
        List(
            selection: TuneSelection.listBinding($selection, visible: { ids }, detail: openRecording(from: source))
        ) {
            RootTitleListRows {
                if isBesideOwnMap {
                    RecordingsListTop(
                        query: $model.query, isSearchFocused: $searchFocused, showsPicker: !selection.isActive)
                }
                #if os(macOS)
                    // Title, then the set filters, then one header line, then the groups, as the
                    // catalog's column runs; the storage meter sits in a bar at the column's foot.
                    ColumnTitle(columnTitle)
                        .columnTitleBaseline(.insetList)
                        .listRowInsets(MacStyle.columnRowInsets())
                        .plainListRow()
                        .selectionDisabled()
                        .background { ListPositionReader(position: listPosition) }
                        .id(PlaceListPosition.firstRow)
                    if let mapBesideList, arrangement != nil, !model.hasNoRecordings, !selection.isActive {
                        MacSegmented(
                            selection: mapBesideList.chosenView,
                            options: RecordingsViewChoice.allCases, label: \.label, title: RecordingsMapText.showAs,
                            fillsWidth: true
                        )
                        .listRowInsets(MacStyle.columnRowInsets(top: 8, bottom: 2))
                        .plainListRow()
                        .selectionDisabled()
                    }
                    if selection.isActive {
                        SelectionBarSlot()
                            .listRowInsets(MacStyle.columnBarInsets)
                            .plainListRow()
                            .selectionDisabled()
                    } else if model.filterCount > 0 {
                        RecordingsFilterBar(tokens: model.filters.tokens(played: model.instruments)) { field in
                            Task { await model.setFilter(field, to: .any) }
                        }
                        .listRowInsets(MacStyle.columnRowInsets(top: 8, bottom: 2))
                        .plainListRow()
                        .selectionDisabled()
                    }
                    if let openPlace {
                        openPlaceHeader(openPlace)
                    } else {
                        reminderRow
                    }
                    if openPlace == nil, let arrangement, showsCount {
                        ListHeader(
                            count: model.countLabel(arrangement, playing: planModel.playing),
                            choice: arrangement.isEmpty ? nil : sortChoice, note: countNote
                        )
                        .listRowInsets(MacStyle.columnRowInsets())
                        .plainListRow()
                        .selectionDisabled()
                    }
                #else
                    reminderRow
                    if model.filterCount > 0 {
                        RecordingsFilterRow(tokens: model.filters.tokens(played: model.instruments)) { field in
                            Task { await model.setFilter(field, to: .any) }
                        }
                        .listRowInsets(
                            EdgeInsets(
                                top: spacing.stackGap, leading: Spacing.rowSideInset, bottom: spacing.stackGap,
                                trailing: Spacing.rowSideInset)
                        )
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }
                #endif
                #if os(macOS)
                    if model.showsUnfinished, openPlace == nil { unfinishedSection }
                    if let listed { recordingRows(listed, source: source) }
                #else
                    let order = RecordingArrangement.sectionOrder(
                        hasUnfinished: model.showsUnfinished, hasUnfiled: arrangement?.unfiled.isEmpty == false,
                        tuneCount: arrangement.map(Self.filedCount) ?? 0,
                        showsCountAlone: arrangement.map { $0.isEmpty && showsCount } ?? false,
                        showsEmptyState: hasNoRecordingsAtAll || model.showsNothingMatches(arrangement))
                    ForEach(order, id: \.self) { section in
                        switch section {
                        case .unfinished: unfinishedSection
                        case .count: arrangement.map(countSection)
                        case .unfiled: arrangement.map { recordingRows($0, parts: [.unfiled]) }
                        case .tunes: arrangement.map { recordingRows($0, parts: [.filed]) }
                        case .storage:
                            if let storage = model.storage(plan: plan) {
                                StorageSummary(storage: storage)
                                    .listRowInsets(
                                        EdgeInsets(
                                            top: spacing.stackGap, leading: Spacing.rowSideInset,
                                            bottom: spacing.stackGap,
                                            trailing: Spacing.rowSideInset)
                                    )
                                    .listRowSeparator(.hidden)
                                    .listRowBackground(Color.clear)
                            }
                        }
                    }
                #endif
                emptyStateRow(arrangement)
            }
        }
        #if os(iOS)
            .listStyle(.plain)
            .columnListBackground()
            .accentSelectionTint()
            .swipeGroup()
            .rootTitleList(isSelecting: selection.isActive)
            .fadesPushedHeadings()
        #endif
        #if os(macOS)
            // Inside the pane bar, so the outline frames the rows and never crosses the search.
            .overlay {
                if dropTargeted { DropOverlay() }
            }
            // Before the failure inset, so the measured frame stops at it as at the bars.
            .measuresMacEmptyStateRoom($emptyStateRoom, isMeasuring: hasNoRecordingsAtAll)
            // A place opened from the map shows from its name down, wherever the list was.
            .keepsPositionUnderPlace(
                listPosition, showsPlace: openPlace != nil, map: map,
                rows: ListRowsChoice(query: model.query, filters: model.filters, sort: sort)
            )
            .onChange(of: map?.openings) {
                // A turn later, once the place's name is there to take it.
                Task { isPlaceFocused = true }
            }
        #endif
        // On the list alone, so a place's recordings over the map have no pull to refresh.
        .modifier(RefreshesBySync(engine: engine))
        .modifier(
            RecordingsMapOverList(
                model: model, map: map, isMapChosen: isMapChosen, ownMap: ownMap,
                cover: listHoldsPlace ? nil : cover, showsPicker: !listHoldsPlace && !isBesideOwnMap,
                arrangement: arrangement, sort: $sort, isSelecting: selection.isActive,
                openRecording: openRecording(from: .recordingsMap), openTune: openTune)
        )
        .overlay {
            if isBesideOwnMap, !selection.isActive {
                MapToolbar {
                    importButton
                    if model.showsFilters { filtersButton }
                    if offersMore { moreMenu(hasRows: true).iconButtonMenuAppearance() }
                }
                .buttonStyle(.icon)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let failure = model.failure {
                SidewaysPart(part: isBesideOwnMap ? .list : .whole) {
                    Text(failure)
                        .font(.platform(.footnote))
                        .foregroundStyle(Palette.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, spacing.stackGap)
                }
            }
        }
        #if os(macOS)
            .macColumnList()
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if openPlace == nil, let storage = model.storage(plan: plan) {
                    StorageBar(storage: storage)
                }
            }
            // A row says Stop recording to play once, under its group's heading.
            .environment(\.mediaNoticeInHeading, true)
            // The screen's own actions share its search's bar, as the catalog's do.
            .paneBar(slot: PaneBarLayout.slotWidth(icons: 2)) {
                searchField
            } _: {
                Group {
                    importButton.labelStyle(.iconOnly)
                    // Select acts on the full list.
                    moreMenu(hasRows: !rows.isEmpty && openPlace == nil).help(TuneScreen.moreActions)
                }
                .disabled(selection.isActive)
            }
            .columnTitled(columnTitle)
            .overlay {
                if hasNoRecordingsAtAll {
                    MacEmptyRecordings(
                        onRecord: startRecording, onImport: importAudioFiles, room: emptyStateRoom)
                }
            }
        #else
            // Under the list rather than on it, so the list stays the same view where the search is
            // one of its rows instead.
            .background {
                if !isBesideOwnMap {
                    Color.clear
                    .listSearch(text: $model.query, prompt: RecordingsListText.search)
                    .searchFocused($searchFocused)
                    .onSubmit(of: .search) { searchFocused = false }
                }
            }
            .modifier(KeepsSearchFocus(isFocused: $searchFocused, isInList: isBesideOwnMap))
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(columnTitle)
            .toolbar {
                if !selection.isActive {
                    ToolbarItem(placement: .primaryAction) { importButton }
                    if model.showsFilters {
                        ToolbarItem(placement: .primaryAction) { filtersButton }
                    }
                    if offersMore {
                        ToolbarItem(placement: .primaryAction) { moreMenu(hasRows: true) }
                    }
                }
                AccountToolbarItem()
            }
        #endif
        .recordingSelectionMode($selection, rows: rows, visibleIDs: ids, focusedRow: $focusedRow)
        .modifier(
            SelectionBesideMap(
                selection: $selection, map: map, isMapChosen: isMapChosen, isListCovered: cover != nil)
        )
        .coversShell(importing)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio], allowsMultipleSelection: true) {
            result in
            switch result {
            case .success(let urls): Task { await model.importAudio(from: urls) }
            case .failure(let error): model.report(error)
            }
        }
        #if os(macOS)
            .dropDestination(for: URL.self) { urls, _ in
                // A link dragged from a browser arrives as a URL too, and has no file to add.
                let files = urls.filter(\.isFileURL)
                guard !files.isEmpty, premium?.gateAddition(files.count, for: .importAudio) != true else {
                    return false
                }
                Task { await model.importAudio(from: files) }
                return true
            } isTargeted: {
                dropTargeted = $0
            }
        #endif
        .environment(\.groupHeadingsScroll, isBesideOwnMap)
        .modifier(PushesTune(tuneID: $pushed, isPushing: detailTune == nil, zoom: pushZoom))
        .sheet(isPresented: $showsFilters) {
            RecordingsFilterSheet(model: model)
        }
        .modifier(AccountOfferSheets(offer: $accountOffer))
        .task(id: store.map(ObjectIdentifier.init)) { offerRows = store.flatMap(AccountOfferRows.live) }
        .tracksListEmptyState(isEmpty: hasNoRecordingsAtAll, presence: $emptyPresence)
        .tracksListRow(shows: offerRows?.value.map(showsReminder), presence: $reminderPresence)
        #if os(iOS)
            .afterNavigationSettles(id: hasNoRecordingsAtAll && pulseRecordControl != nil) {
                pulseRecordControlOnce()
            }
        #endif
        #if DEBUG
            .opensForSample(.recordingsFilters) { showsFilters = true }
            .opensForSample(.recordingsSetFilters) { Task { await model.setFilter(.source, to: .notSet) } }
        #endif
        .onAppear { isShown = true }
        .onDisappear {
            isShown = false
            model.clearFailure()
        }
        .onChange(of: pushed) { _, tuneID in
            if tuneID == nil { pushZoom = nil }
        }
        // A tab the musician is not looking at stays alive, so it must not answer the menu.
        .focusedSceneValue(
            \.recordingsSort,
            MenuCommandAvailability.sort(isShown: isShown, sheetsOpen: sheetsOpen, selecting: selection.isActive)
                ? $sort : nil
        )
        .focusedSceneValue(
            \.findAction,
            MenuCommandAvailability.find(isShown: isShown, sheetsOpen: sheetsOpen)
                ? MenuAction { searchFocused = true } : nil
        )
        #if os(macOS)
            .focusedSceneValue(
                \.selectAction,
                SelectMenuAction.column(
                    MenuCommand.selectRecordings, isShown: isShown, sheetsOpen: sheetsOpen,
                    selecting: selection.isActive, hasRows: !rows.isEmpty && openPlace == nil,
                    action: MenuAction(id: selectActionID) { selection.enter() })
            )
            .focusedSceneValue(
                \.recordingsView,
                MenuCommandAvailability.recordingsView(
                    hasMap: mapBesideList != nil && !model.hasNoRecordings, isShown: isShown, sheetsOpen: sheetsOpen,
                    selecting: selection.isActive)
                    ? mapBesideList?.chosenView : nil
            )
        #endif
    }

    /// Whether the list itself shows an open place's recordings, under the column's own title and
    /// filters, rather than having them laid over it.
    private var listHoldsPlace: Bool {
        #if os(macOS)
            mapBesideList != nil
        #else
            false
        #endif
    }

    #if os(macOS)
        /// An open place and its recordings, in the list's sort.
        private struct OpenPlace {
            let place: PlaceOfRecordings
            let arrangement: RecordingArrangement
        }

        /// The place whose recordings the list shows in place of all of `arrangement`.
        private func openPlace(in arrangement: RecordingArrangement?) -> OpenPlace? {
            guard listHoldsPlace, cover == .place, let place = map?.openPlace, let arrangement else { return nil }
            return OpenPlace(place: place, arrangement: model.arrangement(arrangement, in: place))
        }

        @ViewBuilder private func openPlaceHeader(_ open: OpenPlace) -> some View {
            PlaceHeader(
                place: open.place, showsCount: false, isFocused: $isPlaceFocused, onClose: { map?.open(nil) }
            )
            .listRowInsets(MacStyle.columnRowInsets(top: 12))
            .plainListRow()
            .selectionDisabled()
            ListHeader(count: StatsCopy.countRecordings(open.arrangement.count), choice: $sort)
                .listRowInsets(MacStyle.columnRowInsets())
                .plainListRow()
                .selectionDisabled()
        }
    #endif

    /// The column title, which counts the selection in its place.
    private var columnTitle: String {
        guard selection.isActive else { return Destination.recordings.title }
        #if os(macOS)
            return TuneSelection.selectedTitle(selection.ids.count)
        #else
            return RecordingsListText.recordings(selection.ids.count)
        #endif
    }

    /// The sort the list header offers, none while selecting, as the catalog's.
    private var sortChoice: Binding<RecordingSortChoice>? {
        selection.isActive ? nil : $sort
    }

    /// The screen's More menu, which holds Select, disabled with no recording to select.
    private func moreMenu(hasRows: Bool) -> some View {
        Menu {
            SelectButton { selection.enter() }
                .disabled(!hasRows)
        } label: {
            Label(TuneScreen.moreActions, systemImage: "ellipsis")
                .labelStyle(.iconOnly)
        }
    }

    /// How many tune groups or flat filed rows the filed section shows.
    private static func filedCount(_ arrangement: RecordingArrangement) -> Int {
        switch arrangement.filed {
        case .flat(let views): views.count
        case .byTune(let tunes): tunes.count
        }
    }

    /// `parts` of the recordings the list shows. The count and sort ride on the first group's
    /// header, never on the Mac, where they have a line of their own under the title.
    private func recordingRows(
        _ arrangement: RecordingArrangement, parts: [RecordingRows.Part] = [.unfiled, .filed],
        source: ActionSource = .recordings
    ) -> some View {
        #if os(macOS)
            let listHeader: ListHeader<RecordingSort>? = nil
        #else
            let listHeader = listHeader(arrangement, choice: sortChoice)
        #endif
        return RecordingRows(
            model: model, arrangement: arrangement, parts: parts, listHeader: listHeader, source: source,
            sort: sort.sort, offersSelect: source == .recordings, selection: $selection, focusedRow: $focusedRow,
            zoom: zoom, openTune: openTune)
    }

    private var unfinishedSection: some View {
        RecordingsGroup {
            ForEach(model.unfinished) { capture in
                // A capture shares its recording's id, so it must never replace that row.
                unfinishedRow(capture)
                    .selectionDisabled()
            }
        } header: {
            RecordingsGroupHeading(title: RecordingsScreen.unfinishedHeader)
                .headerInsets()
        }
    }

    #if os(iOS)
        private func countSection(_ arrangement: RecordingArrangement) -> some View {
            RecordingsGroup {
            } header: {
                listHeader(arrangement, choice: nil)
                    .textCase(nil)
                    .headerInsets()
            }
        }

        /// The count over the rows. Beside its own map it has what the map's count has on an upright
        /// phone: the recordings without a location, and no sort.
        private func listHeader(
            _ arrangement: RecordingArrangement, choice: Binding<RecordingSortChoice>?
        ) -> ListHeader<RecordingSort> {
            let count = model.countLabel(arrangement, playing: planModel.playing)
            guard isBesideOwnMap, let map else { return ListHeader(count: count, choice: choice, note: countNote) }
            return ListHeader(
                count: count, trailing: model.withoutLocationNote(map, isSelecting: selection.isActive))
        }
    #endif

    #if os(macOS)
        private var searchField: some View {
            FilterSearchField(
                prompt: RecordingsListText.search, query: $model.query, isFocused: $searchFocused,
                filterCount: model.showsFilters ? model.filterCount : nil,
                onSubmit: { searchFocused = false }, onFilters: { showsFilters = true })
        }

    #endif

    private var importButton: some View {
        #if os(macOS)
            let systemImage = "square.and.arrow.down"
        #else
            let systemImage = "plus"
        #endif
        return Button(RecordingImport.importAction, systemImage: systemImage, action: importAudioFiles)
            .help(RecordingImport.importAudio)
            .accessibilityLabel(RecordingImport.importAudio)
    }

    private var filtersButton: some View {
        FiltersButton(setCount: model.filterCount, iconOnly: true) { showsFilters = true }
    }

    /// Opens the file picker, or the Plan sheet when the plan has no room for one.
    private func importAudioFiles() {
        importing = premium?.gateAddition(for: .importAudio) != true
    }

    /// The recording whose page the detail column shows, as the list's selection, so its row reads
    /// as the open one and, on the Mac, the arrow keys open its neighbors. Nil on a phone, where the
    /// page replaces the list. `source` is the list the binding is for.
    private func openRecording(from source: ActionSource) -> Binding<String?>? {
        #if os(macOS)
            guard player != nil else { return nil }
        #else
            guard detailRecording != nil else { return nil }
        #endif
        return Binding<String?> {
            detailRecording?.value
        } set: { id in
            #if os(macOS)
                RecordingsScreen.openSelected(
                    id, from: source, isListed: { model.view($0) != nil }, open: openRecordingPage,
                    cause: NSApp.currentEvent?.type)
            #else
                RecordingsScreen.openSelected(
                    id, from: source, isListed: { model.view($0) != nil }, open: openRecordingPage)
            #endif
        }
    }

    /// Opens a tune: pushed on iPhone, in the detail column on iPad and Mac. Only a push from a
    /// tune label line zooms.
    private func openTune(_ tuneID: String, zoom: Namespace.ID?) {
        if let detailTune {
            detailTune.value = tuneID
        } else {
            pushZoom = zoom
            pushed = tuneID
        }
    }

    /// A capture never saved as a recording. It cannot be selected, and while the list selects
    /// it offers nothing, as the tune headings do.
    private func unfinishedRow(_ capture: RecordingFile) -> some View {
        let row = UnfinishedCaptureRowContent(capture: capture)
        let isSelecting = selection.isActive
        return MediaRow(
            glyph: .attention, title: row.title,
            secondLine: .text(UnfinishedCaptureRowContent.note),
            actionLabel: row.actionLabel, action: isSelecting ? nil : { discarding = capture }
        )
        .listItemRow(macVerticalInset: RecordingRows.macRowInset)
        .unselectedRowBackground(isSelected: false)
        .selectableRowActions(id: capture.id, isSelecting: isSelecting) {
            RowSwipeAction(.delete) { discarding = capture }
        } menu: {
            RowMenuButton(.delete) { discarding = capture }
        }
        .coversShell(discarding?.id == capture.id)
        .confirmationDialog(
            RecordingsModel.deleteTitle, item: $discarding.matching(capture.id), titleVisibility: .visible
        ) { capture in
            Button(RecordingRowActions.delete, role: .destructive) {
                Task { await model.discard(capture) }
            }
        } message: { _ in
            Text(RecordingsModel.deleteUnsyncedNote)
        }
    }
}

#if os(iOS)
    /// Keeps the keyboard in the search as its field moves between the bar and the list, which are
    /// two fields to the system.
    private struct KeepsSearchFocus: ViewModifier {
        let isFocused: FocusState<Bool>.Binding
        let isInList: Bool

        func body(content: Content) -> some View {
            content.onChange(of: isInList) {
                guard isFocused.wrappedValue else { return }
                // A turn later, once the other field is there to take it.
                Task { isFocused.wrappedValue = true }
            }
        }
    }
#endif

/// Goes on with the selection of the screen this one replaces, as when the largest iPhones turn,
/// and ends it once a place covers its rows or the musician chooses the map.
private struct SelectionBesideMap: ViewModifier {
    @Binding var selection: TuneSelection
    let map: RecordingsMapModel?
    let isMapChosen: Bool
    let isListCovered: Bool

    @Environment(\.recordingsMap) private var screenMap

    func body(content: Content) -> some View {
        content
            .onAppear {
                if let carried = screenMap?.takeCarriedSelection() { selection = carried }
            }
            .onChange(of: selection) { map?.selection = selection }
            .onChange(of: isListCovered) {
                if isListCovered { end() }
            }
            .onChange(of: isMapChosen) {
                if isMapChosen { end() }
            }
    }

    private func end() {
        if selection.isActive { selection.exit() }
    }
}

#if os(macOS)
    /// The Mac's Recordings column with no recordings: Record, while the shell offers it, over
    /// Import audio files.
    private struct MacEmptyRecordings: View {
        let onRecord: MenuAction?
        let onImport: () -> Void
        let room: MacEmptyStateRoom

        var body: some View {
            MacEmptyState(
                row: .recording, title: RecordingsScreen.emptyTitle, hint: RecordingsScreen.emptyHint,
                room: room
            ) {
                if let onRecord {
                    Button(
                        RecordControl.shortLabel, systemImage: RecordControl.systemImage,
                        action: onRecord.callAsFunction
                    )
                    .macEmptyStateButton(.record)
                    .accessibilityLabel(RecordControl.label)
                    .help(RecordControl.helpWithShortcut)
                }
                Button(RecordingImport.importAudio, action: onImport)
                    .macEmptyStateButton(.neutral)
            }
        }
    }
#endif
