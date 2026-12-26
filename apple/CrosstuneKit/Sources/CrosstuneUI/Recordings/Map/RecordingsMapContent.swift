import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import MapKit
import SwiftUI

/// Words the map of recordings shows, and the names VoiceOver reads for its controls.
enum RecordingsMapText {
    static let list = "List"
    static let map = "Map"
    static let noLocations = "No locations yet"
    static let noLocationsHint = "Recordings with a location show here. Add one from a recording's page."

    /// The count of the listed recordings the map cannot show: "12 without a location".
    static func withoutLocation(_ count: Int) -> String { "\(groupedThousands(count)) without a location" }

    // MARK: VoiceOver

    static let showAs = "Show Recordings As"
    static let expandPanel = "Expand Panel"
    static let collapsePanel = "Collapse Panel"
}

/// Where a phone's Recordings screen draws the map while Map is chosen.
enum RecordingsOwnMap {
    /// Over the list, on a phone held upright.
    case inPlaceOfList
    /// At the right of the list, on a phone held sideways.
    case besideList
}

/// Gives a view its part of the width of a phone held sideways, or all of it on any other. A layout
/// rather than a measured width, so a turn has the right width in its first frame.
struct SidewaysPart: Layout {
    enum Part {
        case list, map, whole
    }

    let part: Part

    /// The view's leading edge and width in `width`.
    private func span(in width: CGFloat) -> (leading: CGFloat, width: CGFloat) {
        let list = PhoneStyle.sidewaysListWidth(in: width)
        return switch part {
        case .list: (0, list)
        case .map: (list, width - list)
        case .whole: (0, width)
        }
    }

    private func proposal(_ proposal: ProposedViewSize) -> ProposedViewSize {
        guard let width = proposal.width, width.isFinite else { return proposal }
        return ProposedViewSize(width: span(in: width).width, height: proposal.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(self.proposal(proposal)) ?? .zero
        guard part != .whole, let width = proposal.width, width.isFinite else { return size }
        return CGSize(width: width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let span = span(in: bounds.width)
        subviews.first?.place(
            at: CGPoint(x: bounds.minX + span.leading, y: bounds.minY),
            proposal: ProposedViewSize(width: span.width, height: proposal.height ?? bounds.height))
    }
}

/// What covers the recordings list while Map is chosen.
enum RecordingsListCover {
    /// The map, on a screen that is the whole column.
    case map
    /// The open place's recordings, on a screen with the map beside it.
    case place
}

extension RecordingsModel {
    /// What opens the listed recordings the map cannot show, with every other filter and the
    /// search kept. Nil when the map shows them all, and while `isSelecting`, since it leaves the
    /// map that a selection beside it needs.
    func withoutLocationNote(_ map: RecordingsMapModel, isSelecting: Bool = false) -> ListHeaderNote? {
        guard !isSelecting, hasPlaces, map.withoutLocation > 0 else { return nil }
        return ListHeaderNote(label: RecordingsMapText.withoutLocation(map.withoutLocation)) {
            Task { await self.setFilter(.location, to: .notSet) }
            map.view = .list
        }
    }
}

/// Adds the List and Map choice over the recordings list, and what covers the list while Map is
/// chosen. The list stays under it, so it is where it was when it shows again.
struct RecordingsMapOverList: ViewModifier {
    let model: RecordingsModel
    /// Nil where the screen has no map, which leaves the list as it is.
    let map: RecordingsMapModel?
    let isMapChosen: Bool
    /// Where this screen draws the map. Nil where it draws none, as with the map in a detail column.
    var ownMap: RecordingsOwnMap?
    /// Nil while the list shows.
    let cover: RecordingsListCover?
    /// Off where the list holds the choice in a row of its own.
    var showsPicker = true
    /// Nil until the store is read.
    let arrangement: RecordingArrangement?
    @Binding var sort: RecordingSortChoice
    let isSelecting: Bool
    /// The recording the detail column shows, for a place beside the map. Nil on a phone.
    let openRecording: Binding<String?>?
    let openTune: (_ tuneID: String, _ zoom: Namespace.ID?) -> Void

    @AccessibilityFocusState private var isPlaceFocused: Bool
    @Environment(RootTitleCollapse.self) private var title: RootTitleCollapse?
    @Environment(\.analytics) private var analytics

    func body(content: Content) -> some View {
        SidewaysPart(part: isBesideOwnMap ? .list : .whole) {
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    if isBesideOwnMap { TitleOverList(isShown: !isSelecting) }
                }
                // Also takes the covered rows out of VoiceOver's reach. Beside the map the column
                // keeps its title, which the list draws, so there the place covers the rows instead.
                .opacity(cover == .map ? 0 : 1)
                .disabled(cover != nil)
                .accessibilityHidden(cover != nil)
                .overlay {
                    if cover == .place { openPlace.phoneTransition(.opacity) }
                }
                .phoneAnimation(Motion.state, value: cover == .place)
                .overlay(alignment: .trailing) {
                    // In a stack, which stands the divider upright.
                    if isBesideOwnMap { HStack { Divider() }.ignoresSafeArea() }
                }
        }
        // One view for both ways of holding the phone, so a turn keeps the map.
        .overlay {
            if ownMap != nil {
                ownMapView
                    .accessibilityElement(children: .contain)
                    // Read after the list beside it.
                    .accessibilitySortPriority(-1)
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) {
            // Leaving the list would end a selection.
            if showsPicker, map != nil, arrangement != nil, !model.hasNoRecordings, !isSelecting {
                RecordingsViewPicker()
                    .padding(.horizontal, Spacing.rowSideInset)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
            }
        }
        .onChange(of: places, initial: true) { former, places in
            guard let places, let map else { return }
            // An upload or another sort leaves the places as they are. The first call has no former.
            if let former, former != places, former.givesSamePlaces(as: places) { return }
            map.update(
                listed: places.arrangement.views, saved: places.saved, search: places.search,
                filters: places.filters)
        }
        .onChange(of: map?.openings) {
            guard let place = map?.openPlace else { return }
            analytics.send(.recordingsPlaceOpened(recordings: place.recordingIDs.count))
            // A turn later, once the place's name is there to take it.
            Task { isPlaceFocused = true }
        }
        .onChange(of: ownMap, initial: true) { title?.setHold(.map, ownMap != nil) }
        .onChange(of: isBesideOwnMap, initial: true) { title?.isDrawnByScreen = isBesideOwnMap }
    }

    private var isBesideOwnMap: Bool { ownMap == .besideList }

    @ViewBuilder private var ownMapView: some View {
        ZStack {
            if !isBesideOwnMap {
                Palette.pageBackground
                    .ignoresSafeArea()
            }
            if let map, let arrangement {
                RecordingsMapContent(
                    model: model, map: map, isBesideList: isBesideOwnMap,
                    toolbarReach: isBesideOwnMap && !isSelecting ? mapToolbarReach : 0,
                    arrangement: arrangement, sort: sort.sort, isPlaceFocused: $isPlaceFocused, openTune: openTune)
            }
        }
    }

    @ViewBuilder private var openPlace: some View {
        if let map, let arrangement, let place = map.openPlace {
            PlaceInListColumn(
                model: model, place: place, arrangement: model.arrangement(arrangement, in: place),
                fillsHeight: isBesideOwnMap, sort: $sort, isFocused: $isPlaceFocused, openRecording: openRecording,
                openTune: openTune, onClose: { map.open(nil) }
            )
            // Another place starts at the top of its own recordings.
            .id(map.openings)
        }
    }

    /// What the map's places are worked out from. Nil while the map does not show, or before the
    /// store is read, when an empty list would close the open place.
    private var places: PlacesInput? {
        guard isMapChosen, let arrangement else { return nil }
        return PlacesInput(
            arrangement: arrangement, saved: model.savedPlaces, search: model.query, filters: model.filters)
    }

    private struct PlacesInput: Equatable {
        let arrangement: RecordingArrangement
        let saved: [SavedPlace]
        let search: String
        let filters: RecordingsFilters

        /// Whether the places are the same as those of `other`, whatever else differs. Only for a
        /// change, since it reads every recording.
        func givesSamePlaces(as other: PlacesInput) -> Bool {
            search == other.search && filters == other.filters && saved == other.saved
                && placedRecordingsByID(arrangement.views) == placedRecordingsByID(other.arrangement.views)
        }
    }
}

/// The screen's title over its list beside the map. Rows scroll under it, and under the bar, whose
/// own background is hidden, while the bar holds a selection's controls and count.
private struct TitleOverList: View {
    let isShown: Bool

    var body: some View {
        VStack(spacing: 0) {
            if isShown {
                Text(Destination.recordings.title)
                    .font(.platform(.headline))
                    .foregroundStyle(Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, Spacing.rowSideInset)
                    // As high as the buttons beside it reach over the map.
                    .frame(maxWidth: .infinity, minHeight: mapToolbarReach, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
        .background { Palette.pageBackground.ignoresSafeArea(edges: [.top, .leading]) }
    }
}

/// The search and the choice of list or map as the list's first rows, where they scroll away with
/// it to leave more of a low screen to the recordings.
struct RecordingsListTop: View {
    @Binding var query: String
    let isSearchFocused: FocusState<Bool>.Binding
    let showsPicker: Bool

    @Environment(\.spacing) private var spacing

    var body: some View {
        let insets = EdgeInsets(
            top: 0, leading: Spacing.rowSideInset, bottom: spacing.stackGap, trailing: Spacing.rowSideInset)
        SearchField(prompt: RecordingsListText.search, query: $query, isFocused: isSearchFocused)
            .listRowInsets(insets)
            .plainListRow()
            .selectionDisabled()
        if showsPicker {
            RecordingsViewPicker()
                .listRowInsets(insets)
                .plainListRow()
                .selectionDisabled()
        }
    }
}

/// The choice of list or map over the recordings.
private struct RecordingsViewPicker: View {
    @Environment(\.recordingsMap) private var map

    var body: some View {
        if let map {
            SegmentedControl(
                RecordingsMapText.showAs, selection: map.chosenView, options: RecordingsViewChoice.allCases,
                label: \.label)
        }
    }
}

/// The set filters over what the Recordings screen shows in place of its list. Nothing while no
/// filter is set.
private struct SetFilters: View {
    let model: RecordingsModel

    @Environment(\.spacing) private var spacing

    var body: some View {
        if model.filterCount > 0 {
            RecordingsFilterRow(tokens: model.filters.tokens(played: model.instruments)) { field in
                Task { await model.setFilter(field, to: .any) }
            }
            .padding(.top, spacing.stackGap)
            .padding(.horizontal, Spacing.rowSideInset)
        }
    }
}

/// An open place in the list's column, beside the map: its name and address, then its recordings
/// under their count and sort, as the full list shows them. On a phone held sideways the count is
/// in its header, as in the upright phone's panel.
private struct PlaceInListColumn: View {
    let model: RecordingsModel
    let place: PlaceOfRecordings
    let arrangement: RecordingArrangement
    /// Whether the place takes the column from the top of the screen, over the title and the
    /// filters, as on a phone held sideways.
    let fillsHeight: Bool
    @Binding var sort: RecordingSortChoice
    let isFocused: AccessibilityFocusState<Bool>.Binding
    let openRecording: Binding<String?>?
    let openTune: (_ tuneID: String, _ zoom: Namespace.ID?) -> Void
    let onClose: @MainActor () -> Void

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(spacing: 0) {
            if !fillsHeight { SetFilters(model: model) }
            PlaceHeader(place: place, showsCount: fillsHeight, isFocused: isFocused, onClose: onClose)
                .padding(.horizontal, Spacing.rowSideInset)
                .padding(.top, fillsHeight ? spacing.rowInset : 8)
                .padding(.bottom, fillsHeight ? spacing.rowInset : 4)
                .background {
                    if fillsHeight {
                        Palette.pageBackground
                            .overlay(alignment: .bottom) { Divider() }
                            .ignoresSafeArea(edges: .leading)
                    }
                }
                // The list goes on under the bar's height, and so under the header.
                .zIndex(1)
            PlaceRecordings(
                model: model, arrangement: arrangement,
                listHeader: fillsHeight
                    ? nil : ListHeader(count: StatsCopy.countRecordings(arrangement.count), choice: $sort),
                sort: sort.sort, openRecording: openRecording, openTune: openTune
            )
            .contentMargins(.top, 0, for: .scrollContent)
        }
        .ignoresSafeArea(.container, edges: fillsHeight ? .top : [])
        .background { PlaceColumnBackground(edges: fillsHeight ? [.top, .leading, .bottom] : .bottom) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, onClose)
    }
}

/// The column's own background, opaque over the list under it, out to the window's `edges`. Leave
/// out the top where the list draws the column's title.
private struct PlaceColumnBackground: View {
    let edges: Edge.Set

    var body: some View {
        Palette.pageBackground
            #if os(iOS)
                .overlay { Color.clear.columnBandBackground() }
            #endif
            .ignoresSafeArea(edges: edges)
    }
}

/// The Recordings screen while Map is chosen: the set filters and the count over the map, and the
/// open place's recordings in a panel over its foot. For a screen that is the whole column, where
/// the place has no column of its own. Beside the list, which holds all of those, the map alone.
private struct RecordingsMapContent: View {
    let model: RecordingsModel
    let map: RecordingsMapModel
    let isBesideList: Bool
    /// How far down the screen's own buttons over the map reach. 0 where a bar holds them.
    let toolbarReach: CGFloat
    let arrangement: RecordingArrangement
    let sort: RecordingSort
    let isPlaceFocused: AccessibilityFocusState<Bool>.Binding
    let openTune: (_ tuneID: String, _ zoom: Namespace.ID?) -> Void

    @Environment(\.plan) private var plan
    @Environment(\.stackPath) private var stackPath

    var body: some View {
        VStack(spacing: 0) {
            if !isBesideList {
                SetFilters(model: model)
                ListHeader<RecordingSort>(
                    count: model.countLabel(arrangement, playing: plan.playing),
                    trailing: model.withoutLocationNote(map)
                )
                .padding(.horizontal, Spacing.rowSideInset)
            }
            // The list says that nothing matches, and the map beside it stays.
            if arrangement.isEmpty, !isBesideList {
                FitOrScroll(margin: 0) {
                    ContentUnavailableView(RecordingsListText.nothingMatches, systemImage: "magnifyingglass")
                }
            } else if !model.hasPlaces {
                SidewaysPart(part: isBesideList ? .map : .whole) { NoLocationsMessage() }
            } else {
                MapWithPanel(
                    model: model, map: map, isBesideList: isBesideList, toolbarReach: toolbarReach,
                    arrangement: arrangement, sort: sort, isPlaceFocused: isPlaceFocused, openTune: openTune
                )
                .modifier(ReportsMapOnShow(isCovered: stackPath.map { $0.value.detail != .placeholder } ?? false))
                // The keyboard covers the map rather than pushing the panel up over it.
                .ignoresSafeArea(.keyboard, edges: .bottom)
            }
        }
    }
}

/// Says that no recording has a location, in place of an empty map.
struct NoLocationsMessage: View {
    var body: some View {
        FitOrScroll(margin: 0) {
            ContentUnavailableView(
                RecordingsMapText.noLocations, systemImage: "mappin.slash",
                description: Text(RecordingsMapText.noLocationsHint))
        }
    }
}

/// The map to the foot of the window, with the open place's panel clear of the tab bar and the
/// player. Beside the list it goes to every edge of the window but the list's, and has no panel.
private struct MapWithPanel: View {
    let model: RecordingsModel
    let map: RecordingsMapModel
    let isBesideList: Bool
    let toolbarReach: CGFloat
    let arrangement: RecordingArrangement
    let sort: RecordingSort
    let isPlaceFocused: AccessibilityFocusState<Bool>.Binding
    let openTune: (_ tuneID: String, _ zoom: Namespace.ID?) -> Void

    @State private var isTall = false
    @State private var finder = PositionFinder()
    /// Room for the panel's header and one row.
    @ScaledMetric(relativeTo: .body) private var leastPanelHeight: CGFloat = 200
    /// Room for the panel's header alone.
    @ScaledMetric(relativeTo: .body) private var headerHeight: CGFloat = 110

    var body: some View {
        GeometryReader { geometry in
            let heights = PlacePanelHeights(
                clearHeight: geometry.size.height, header: headerHeight, leastSmall: leastPanelHeight)
            let isOpen = map.openPlace != nil && !isBesideList
            let edges = geometry.safeAreaInsets
            let controlTrailing =
                isBesideList ? PhoneStyle.sidewaysControlInset(safeArea: edges.trailing) : Spacing.rowSideInset
            // The map stays where it is under the tall panel. In a very low window the panel covers
            // some of the part counted as clear.
            let mostCovered = max(0, geometry.size.height - PlacePanelHeights.leastClearHeight)
            let panelHeight = isOpen ? min(heights.small + 2 * PlacePanelHeights.margin, mostCovered) : 0
            // An overlay, since `ignoresSafeArea` on the map itself reaches down no farther than the
            // height its own edges leave clear.
            Color.clear.overlay {
                RecordingsMapView(
                    model: map,
                    coveredEdges: EdgeInsets(
                        top: 0, leading: 0, bottom: edges.bottom + panelHeight,
                        trailing: isBesideList ? edges.trailing : 0),
                    controlReach: mapControlReach + toolbarReach + (isBesideList ? edges.top : 0),
                    takesTapsPastEdges: isBesideList
                ) {
                    map.open(nil)
                    finder.clearNote()
                }
            }
            .padding(
                .leading, isBesideList ? edges.leading + PhoneStyle.sidewaysListWidth(in: geometry.size.width) : 0
            )
            .ignoresSafeArea(edges: isBesideList ? .all : .bottom)
            .overlay {
                // Under the panel, which covers it when tall.
                MapControlRow(top: toolbarReach + mapControlMargin, trailing: controlTrailing) {
                    PositionButton(finder: finder, map: map)
                }
            }
            .accessibilityHidden(isOpen && isTall)
            .overlay(alignment: .bottom) {
                ZStack {
                    if isOpen, let place = map.openPlace {
                        PlacePanel(
                            place: place, heights: heights, isTall: $isTall, isHeaderFocused: isPlaceFocused,
                            onClose: { map.open(nil) }
                        ) {
                            PlaceRecordings(
                                model: model, arrangement: model.arrangement(arrangement, in: place),
                                sort: sort, openTune: openTune
                            )
                            // Another place starts at the top of its own recordings.
                            .id(map.openings)
                        }
                        .phoneTransition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .phoneAnimation(Motion.state, value: isOpen)
            }
            #if os(iOS)
                .overlay {
                    SidewaysPart(part: isBesideList ? .map : .whole) {
                        MapNote(finder: finder, map: map, trailing: controlTrailing)
                        .padding(.top, toolbarReach)
                    }
                }
            #endif
        }
        .onChange(of: map.openPlace == nil) { isTall = false }
    }
}

/// One place's recordings, as the Recordings list shows them.
private struct PlaceRecordings: View {
    let model: RecordingsModel
    let arrangement: RecordingArrangement
    /// Nil where the count shows elsewhere.
    var listHeader: ListHeader<RecordingSort>?
    let sort: RecordingSort
    /// The recording the detail column shows, whose row reads as the open one. Nil on a phone.
    var openRecording: Binding<String?>?
    let openTune: (_ tuneID: String, _ zoom: Namespace.ID?) -> Void

    @AccessibilityFocusState private var focusedRow: String?
    /// Apart from the list's own, which holds the same tunes while the map covers it.
    @Namespace private var zoom

    var body: some View {
        let ids = arrangement.ids
        // Never active, since these rows offer no selection.
        let selection = Binding.constant(TuneSelection())
        List(selection: TuneSelection.listBinding(selection, visible: { ids }, detail: openRecording)) {
            RecordingRows(
                model: model, arrangement: arrangement, listHeader: listHeader, source: .recordingsMap, sort: sort,
                offersSelect: false, selection: selection, focusedRow: $focusedRow, zoom: zoom,
                openTune: openTune)
        }
        .listStyle(.plain)
        .columnListBackground()
        #if os(iOS)
            .accentSelectionTint()
            .swipeGroup()
        #endif
    }
}
