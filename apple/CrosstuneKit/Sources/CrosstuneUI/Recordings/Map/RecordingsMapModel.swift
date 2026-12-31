import CrosstuneCommands
import CrosstuneStore
import MapKit
import Observation
import SwiftUI

/// How the Recordings screen shows the recordings.
public enum RecordingsViewChoice: CaseIterable, Sendable {
    case list, map

    var label: String {
        switch self {
        case .list: RecordingsMapText.list
        case .map: RecordingsMapText.map
        }
    }
}

/// The choices of how the recordings show, the present one checked, for the menu bar's View > Show
/// Recordings As.
public struct RecordingsViewChoices: View {
    @Binding var choice: RecordingsViewChoice

    public init(choice: Binding<RecordingsViewChoice>) {
        _choice = choice
    }

    public var body: some View {
        ForEach(RecordingsViewChoice.allCases, id: \.self) { option in
            // Choosing the checked item turns its toggle off, which leaves it chosen.
            Toggle(
                option.label,
                isOn: Binding {
                    choice == option
                } set: { _ in
                    choice = option
                })
        }
    }
}

/// The places of `views`, by the rule every client shares, for a screen that holds the rows it
/// lists rather than the store's own.
func placesOfRecordings(_ views: [RecordingView], saved: [SavedPlace]) -> [PlaceOfRecordings] {
    placesOfRecordings(views.map(PlacedRecording.init), saved: saved.map(SavedPlaceRow.init))
}

/// What the places read of `views`, by ID, so two sorts of the same recordings compare as equal.
func placedRecordingsByID(_ views: [RecordingView]) -> [PlacedRecording] {
    views.map(PlacedRecording.init).sorted { $0.id < $1.id }
}

/// Whether any of `views` has a place, by the same rule, at far less cost than the places.
func hasPlacesOfRecordings(_ views: [RecordingView], saved: [SavedPlace]) -> Bool {
    hasPlacesOfRecordings(views.lazy.map(PlacedRecording.init), saved: saved.map(SavedPlaceRow.init))
}

extension PlacedRecording {
    fileprivate init(_ view: RecordingView) {
        let recording = view.recording
        self.init(
            id: recording.id, placeID: recording.placeID, placeName: recording.placeName,
            placeLat: recording.placeLat, placeLon: recording.placeLon,
            placeAccuracyM: recording.placeAccuracyM)
    }
}

extension SavedPlaceRow {
    fileprivate init(_ place: SavedPlace) {
        self.init(
            id: place.id, name: place.name, address: place.address, lat: place.lat, lon: place.lon,
            isDeleted: place.deletedAt != nil)
    }
}

/// One window's map of recordings: its places, the one that is open, and where the map is. The
/// window's ``ShellPlace`` holds it, so the map stays as the musician left it while other screens
/// show or the window changes size. Nothing here is saved, so each launch opens on the list.
@MainActor @Observable
final class RecordingsMapModel {
    var view: RecordingsViewChoice = .list
    /// The area the map shows, clear of anything that covers it, which the map writes as it moves.
    /// Set it to move the map. Nil until the map first fits its places.
    var region: MKCoordinateRegion?
    /// The size in points of the part of the map that `region` fills, which the map writes as it
    /// changes. A region alone does not give the zoom.
    @ObservationIgnored var regionSize = CGSize.zero
    /// The space to leave around the pins when the map fits its places, which the map writes with
    /// its size.
    @ObservationIgnored var fitMargins = EdgeInsets()
    /// Where the map is, or is on its way to. It differs from `region` only while a new region
    /// waits for the map to take it.
    @ObservationIgnored private var mapRegion: MKCoordinateRegion?
    /// Whether the map took a region and has not come to rest since.
    @ObservationIgnored private var isOnItsWay = false
    /// The area the map last reported, which `mapRegion` runs ahead of during a move.
    @ObservationIgnored private var reportedRegion: MKCoordinateRegion?
    /// The region that fits every place, until the map reaches it or goes elsewhere.
    @ObservationIgnored private var pendingFit: MKCoordinateRegion?
    /// The last move that brought the open place's pin into view after something covered it.
    @ObservationIgnored private var uncovering: Uncovering?
    /// Set by a selection's bar, until the map moves or the bar goes.
    @ObservationIgnored private var selectingView: SelectingView?
    /// The search and filters the places were last worked out for.
    @ObservationIgnored private var narrowing: Narrowing?
    /// The places of the listed recordings, the one with the most recordings first.
    private(set) var places: [PlaceOfRecordings] = []
    /// How many listed recordings the Location filter's Not Set would show.
    private(set) var withoutLocation = 0
    /// The place whose recordings show.
    private(set) var openPlace: PlaceOfRecordings?
    /// How many times a person has opened a place. It stays the same when the open place takes a
    /// new key, so watch it to act once for each opening.
    private(set) var openings = 0

    /// The recordings selected in the list, which the Recordings screen writes as it selects them.
    @ObservationIgnored var selection = TuneSelection()
    /// The end of an export of the selected recordings, until the Recordings screen takes it. A turn
    /// during the export makes that screen again.
    var deliveredSelectionExport: DeliveredSelectionExport?

    /// Where the musician is, until the map takes it to move there. Nothing keeps it after.
    private(set) var positionToShow: Coordinate?
    /// Whether the musician asked for the system's dot at their position. The map draws it only
    /// while it is on show, so it comes back with the map.
    private(set) var showsPosition = false

    /// Moves the map to where the musician is, and asks for the system's dot there from then on.
    func show(position: Coordinate) {
        positionToShow = position
        showsPosition = true
    }

    /// The position the map must move to, once. The map asks, since it knows its own size.
    func takePositionToShow() -> Coordinate? {
        defer { positionToShow = nil }
        return positionToShow
    }

    /// Opens the place `key` names. Nil, or a key no place has, closes the open one.
    func open(_ key: String?) {
        let formerKey = openPlace?.key
        openPlace = places.first { $0.key == key }
        if let openPlace, openPlace.key != formerKey { openings += 1 }
    }

    /// The zoom steps asked for that the map has not taken.
    private(set) var zoomSteps = 0.0

    /// Moves the map one step closer, or one step wider for -1. Steps add up while the map is still
    /// moving.
    func zoom(by step: Double) {
        zoomSteps += step
    }

    /// Sets the region the zoom steps asked for lead to: from the region the map is on its way to,
    /// else from `shown`, the one it shows now. The map calls it, since `region` is behind the map
    /// while a person moves it. `byPerson` is whether a person last moved the map.
    func takeZoom(from shown: MKCoordinateRegion?, byPerson: Bool) {
        let steps = zoomSteps
        zoomSteps = 0
        guard steps != 0, let start = regionOnItsWay(byPerson: byPerson) ?? shown,
            let zoomed = MapFraming.region(start, zoomedBy: steps, in: regionSize)
        else { return }
        region = zoomed
    }

    /// Fits the map to its places the first time there are any to show. Call it only while the map
    /// shows, so its first view holds the places of that moment.
    func fitPlacesIfNew() {
        if region == nil, !places.isEmpty { fitPlaces() }
    }

    /// The region the map must move to, or nil when it is there. The map asks each time `region`
    /// changes, which it also does when the map itself moves.
    func nextMove() -> MKCoordinateRegion? {
        guard hasMove else { return nil }
        mapRegion = region
        isOnItsWay = true
        selectingView = nil
        if region.map(MapArea.init) != pendingFit.map(MapArea.init) { pendingFit = nil }
        return region
    }

    /// The set region the map has not reached, or nil when it is at rest or a person moves it. Ask
    /// before a change to the map that would stop its move, to send it there again. `byPerson` is
    /// whether a person last moved the map, whose hold ends only with a region set after it.
    func regionOnItsWay(byPerson: Bool) -> MKCoordinateRegion? {
        hasMove || (isOnItsWay && !byPerson) ? region : nil
    }

    /// Fits `region` to a map that is made again at another size, as when a window goes from full
    /// size to compact, so it opens at the zoom the last one had. Returns the region to show first,
    /// or nil when it stays as it is.
    func resizeRegion(to size: CGSize) -> MKCoordinateRegion? {
        guard size.width > 0, size.height > 0 else { return nil }
        let former = regionSize
        regionSize = size
        // The region that fits every place keeps them all in view at another size, though its margins
        // are for the size it was made at.
        guard var region, !isFittingPlaces, former.width > 0, former != size else { return nil }
        region.center = middleAroundSelection(in: size) ?? middleBeforeUncovering(region) ?? region.center
        let resized = MapFraming.region(region, resizedFrom: former, to: size)
        if !hasMove { mapRegion = resized }
        self.region = resized
        return resized
    }

    /// Moves the map to `uncovered`, where nothing covers the open place's pin, and keeps the middle
    /// it had in `shown` for a turn back. Set `region` instead when a person has just opened the
    /// place, since that move is part of what they asked for.
    func uncover(with uncovered: MKCoordinateRegion, from shown: MKCoordinateRegion) {
        uncovering = Uncovering(middle: middleBeforeUncovering(shown) ?? shown.center, region: uncovered)
        region = uncovered
    }

    /// Records that new edges left the ground where it was in `former`, which gives the clear part
    /// the region `kept`. A selection's bar covers more than the tab bar it replaces, so this keeps
    /// both middles for as long as the map is not moved.
    func edgesChanged(from former: MKCoordinateRegion, to kept: MKCoordinateRegion) {
        mapMoved(to: kept, byPerson: false)
        guard selection.isActive else {
            selectingView = nil
            return
        }
        let middle = selectingView?.middle ?? middleBeforeUncovering(former) ?? former.center
        selectingView = SelectingView(middle: middle, size: regionSize, selectingMiddle: kept.center)
    }

    /// The middle to show as the map's size changes to `size`, during a selection or the first time
    /// after one, so that ending it gives the map from before it however often the phone turned. Nil
    /// for the middle the map has.
    func middleAroundSelection(in size: CGSize) -> CLLocationCoordinate2D? {
        guard let selectingView else { return nil }
        return selection.isActive && selectingView.size == size ? selectingView.selectingMiddle : selectingView.middle
    }

    /// The map as a selection's bar left it.
    private struct SelectingView {
        /// The middle of the map without the bar.
        let middle: CLLocationCoordinate2D
        /// The clear part beside the bar, and its middle.
        let size: CGSize
        let selectingMiddle: CLLocationCoordinate2D
    }

    /// The middle to show as the map's size changes, when the map has not moved from where it went
    /// to uncover a pin. Nil when it has, or never went.
    func middleBeforeUncovering(_ shown: MKCoordinateRegion) -> CLLocationCoordinate2D? {
        guard let uncovering, MapFraming.isAt(uncovering.region, shown: shown) else { return nil }
        return uncovering.middle
    }

    private struct Uncovering {
        /// The middle of the map before it moved.
        let middle: CLLocationCoordinate2D
        let region: MKCoordinateRegion
    }

    /// Whether the map is on its way to the region that fits every place.
    var isFittingPlaces: Bool { pendingFit != nil }

    /// Records where the map came to rest. `byPerson` is whether a person moved it. A region that
    /// was set and that the map has not taken yet stays.
    func mapMoved(to moved: MKCoordinateRegion, byPerson: Bool) {
        let formerReport = reportedRegion
        reportedRegion = moved
        // Before the places are known, a map at rest shows no area anyone chose.
        guard region != nil || byPerson, !hasMove else { return }
        mapRegion = moved
        region = moved
        isOnItsWay = false
        if byPerson {
            pendingFit = nil
            selectingView = nil
        }
        // A map whose edges change as it sets off first reports the area it leaves.
        guard let fit = pendingFit, MapFraming.hasArrived(moved, at: fit, from: formerReport ?? fit) else { return }
        pendingFit = nil
        // A map zooms out only so far, so places far apart can leave none of them in view.
        if showsNoPlace(moved), let largest = places.first { region?.center = largest.coordinate }
    }

    private var hasMove: Bool { region.map(MapArea.init) != mapRegion.map(MapArea.init) }

    private func fitPlaces() {
        region = MapFraming.region(around: places.map(\.coordinate), in: regionSize, margins: fitMargins)
        pendingFit = region
    }

    private func showsNoPlace(_ region: MKCoordinateRegion) -> Bool {
        MapFraming.needsReframe(places: places.map(\.coordinate), in: region)
    }

    /// Works out the places again. Call it when the recordings, the saved locations, the search, or
    /// the filters change, and only once the store is read, since an empty list closes the open
    /// place. The map stays where it is, unless the search or filters differ from the last call's
    /// and leave no place in view.
    ///
    /// `listed` is the list's ``RecordingArrangement/views``, the recordings its count holds, so
    /// the list and the map agree. Captures never saved as recordings are not among them. `search`
    /// and `filters` are the ones `listed` was narrowed by.
    func update(listed: [RecordingView], saved: [SavedPlace], search: String, filters: RecordingsFilters) {
        let formerNarrowing = narrowing
        narrowing = Narrowing(search: search, filters: filters)
        places = placesOfRecordings(listed, saved: saved)
        let hasNoLocation = RecordingsFilterField.location.matcher(.notSet)
        withoutLocation = listed.count(where: hasNoLocation)
        openPlace = openPlace.flatMap(currentPlace)
        // A synced or edited recording must not pull the map from where a person moved it.
        if let formerNarrowing, formerNarrowing != narrowing, let region, showsNoPlace(region) { fitPlaces() }
    }

    private struct Narrowing: Equatable {
        let search: String
        let filters: RecordingsFilters
    }

    /// The place that `former` is now. A place's key changes when its location is saved, renamed,
    /// or deleted, so without its key it is the place with the most of its recordings, ties to
    /// the first. Nil when no place has any.
    private func currentPlace(of former: PlaceOfRecordings) -> PlaceOfRecordings? {
        if let same = places.first(where: { $0.key == former.key }) { return same }
        let formerIDs = Set(former.recordingIDs)
        var best: (place: PlaceOfRecordings, shared: Int)?
        for place in places {
            let shared = place.recordingIDs.count(where: formerIDs.contains)
            if shared > best?.shared ?? 0 { best = (place, shared) }
        }
        return best?.place
    }
}

/// The selected recordings that were handed off, and the line that says how many were left out, if any.
struct DeliveredSelectionExport: Equatable {
    let leftOut: String?
    /// Tells two exports apart.
    let id = UUID()
}
