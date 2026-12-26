import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import MapKit
import Testing

@testable import CrosstuneUI

extension RecordingsMapModel {
    /// Updates the places with no search and no filter unless a test gives one.
    fileprivate func update(
        listed: [RecordingView], saved: [SavedPlace], search: String = "", filters: RecordingsFilters? = nil
    ) {
        update(listed: listed, saved: saved, search: search, filters: filters ?? .none)
    }
}

@MainActor
struct RecordingsMapModelTests {
    private let hall = (lat: 40.6855, lon: -74.0046)
    private let barn = (lat: 36.6612, lon: -80.9215)

    private func view(
        _ id: String, place: String? = nil, savedPlace: String? = nil, at point: (lat: Double, lon: Double)? = nil
    ) -> RecordingView {
        var recording = Recording(id: id, tuneID: nil, source: "microphone", addedAt: noon, state: "ready")
        recording.placeName = place
        recording.placeID = savedPlace
        recording.placeLat = point?.lat
        recording.placeLon = point?.lon
        return RecordingView(recording: recording, file: nil, tuneID: nil, tuneTitle: nil)
    }

    private func saved(_ id: String, _ name: String, address: String? = nil) -> SavedPlace {
        SavedPlace(id: id, createdAt: noon, name: name, lat: hall.lat, lon: hall.lon, address: address)
    }

    /// A map with the unsaved place "Hall" open over recordings a, b, and c.
    private func mapWithHallOpen() throws -> RecordingsMapModel {
        let map = RecordingsMapModel()
        map.update(listed: ["a", "b", "c"].map { view($0, place: "Hall", at: hall) }, saved: [])
        map.open(try #require(map.places.first).key)
        #expect(map.openPlace?.recordingIDs == ["a", "b", "c"])
        return map
    }

    @Test func savingTheOpenPlaceKeepsItOpen() throws {
        let map = try mapWithHallOpen()
        let formerKey = map.openPlace?.key
        map.update(
            listed: ["a", "b", "c"].map { view($0, place: "Hall", savedPlace: "p1", at: hall) },
            saved: [saved("p1", "Town Hall", address: "1 Main St")])
        #expect(map.openPlace?.key != formerKey)
        #expect(map.openPlace?.name == "Town Hall")
        #expect(map.openPlace?.address == "1 Main St")
        #expect(map.openPlace?.recordingIDs == ["a", "b", "c"])
    }

    @Test func theOpenPlaceFollowsMostOfItsRecordingsWhenTheyPart() throws {
        let map = try mapWithHallOpen()
        // The barn holds the most recordings, but only one that was at the open place.
        let others = ["x", "y", "z"].map { view($0, place: "Barn", at: barn) }
        map.update(
            listed: others + [
                view("a", place: "Barn", at: barn), view("b", place: "Porch", at: hall),
                view("c", place: "Porch", at: hall),
            ], saved: [])
        #expect(map.places.first?.name == "Barn")
        #expect(map.openPlace?.name == "Porch")
    }

    /// The recordings come in the list's order, so another sort gives them in another one.
    @Test func aSortChangeKeepsTheOpenPlaceAndOrdersItsRecordings() throws {
        let map = try mapWithHallOpen()
        let openings = map.openings
        map.update(listed: ["c", "a", "b"].map { view($0, place: "Hall", at: hall) }, saved: [])
        #expect(map.openPlace?.name == "Hall")
        #expect(map.openPlace?.recordingIDs == ["c", "a", "b"])
        #expect(map.openings == openings)
    }

    /// What decides whether the map groups the recordings again.
    @Test func onlyAChangeOfWhereARecordingWasMadeChangesWhatThePlacesRead() {
        let listed = [view("a", place: "Hall", at: hall), view("b", place: "Barn", at: barn)]
        #expect(placedRecordingsByID(listed.reversed()) == placedRecordingsByID(listed))
        let moved = [view("a", place: "Hall", at: barn), listed[1]]
        #expect(placedRecordingsByID(moved) != placedRecordingsByID(listed))
    }

    @Test func theOpenPlaceFollowsTheFirstPlaceWhenItsRecordingsPartEvenly() throws {
        let map = try mapWithHallOpen()
        map.update(
            listed: [view("a", place: "Porch", at: hall), view("b", place: "Barn", at: barn)], saved: [])
        #expect(map.places.map(\.name) == ["Barn", "Porch"])
        #expect(map.openPlace?.name == "Barn")
    }

    @Test func theOpenPlaceShowsOnlyTheRecordingsStillListed() throws {
        let map = try mapWithHallOpen()
        map.update(listed: [view("b", place: "Hall", at: hall)], saved: [])
        #expect(map.openPlace?.recordingIDs == ["b"])
    }

    @Test func aPlaceLeftWithNoRecordingsClosesAndStaysClosed() throws {
        let map = try mapWithHallOpen()
        let elsewhere = view("x", place: "Barn", at: barn)
        map.update(listed: [elsewhere], saved: [])
        #expect(map.openPlace == nil)
        map.update(listed: [elsewhere, view("a", place: "Hall", at: hall)], saved: [])
        #expect(map.places.count == 2)
        #expect(map.openPlace == nil)
    }

    @Test func openingNothingClosesThePlace() throws {
        let map = try mapWithHallOpen()
        map.open(nil)
        #expect(map.openPlace == nil)
        #expect(map.places.count == 1)
    }

    @Test func onlyAPersonOpeningAnotherPlaceCountsAsAnOpening() throws {
        let map = RecordingsMapModel()
        let listed = [view("a", place: "Hall", at: hall), view("x", place: "Barn", at: barn)]
        map.update(listed: listed, saved: [])
        let (first, second) = (map.places[0].key, map.places[1].key)
        map.open(first)
        #expect(map.openings == 1)
        map.open(first)
        #expect(map.openings == 1)
        map.open(second)
        #expect(map.openings == 2)
        // The open place takes a new key.
        let renamed = listed.map { view($0.id, place: "New \($0.id)", at: $0.id == "a" ? hall : barn) }
        map.update(listed: renamed, saved: [])
        #expect(map.openPlace.map { $0.key != second } == true)
        map.open(nil)
        #expect(map.openings == 2)
    }

    private func region(around point: (lat: Double, lon: Double)) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon),
            span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5))
    }

    private func isInView(_ point: (lat: Double, lon: Double), of region: MKCoordinateRegion) -> Bool {
        MapFraming.contains(region, CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon))
    }

    /// A shown map of the hall and the barn, at the hall.
    private func mapShowingTheHall() -> RecordingsMapModel {
        let map = RecordingsMapModel()
        map.update(listed: [view("a", place: "Hall", at: hall), view("x", place: "Barn", at: barn)], saved: [])
        map.region = region(around: hall)
        _ = map.nextMove()
        return map
    }

    @Test func theMapFitsItsPlacesWhenItFirstShows() throws {
        let map = RecordingsMapModel()
        map.fitPlacesIfNew()
        #expect(map.region == nil)
        map.mapMoved(to: MKCoordinateRegion(.world), byPerson: false)
        #expect(map.region == nil)

        map.update(listed: [view("a", place: "Hall", at: hall), view("x", place: "Barn", at: barn)], saved: [])
        #expect(map.region == nil)
        map.fitPlacesIfNew()
        let move = try #require(map.nextMove())
        #expect(MapFraming.needsReframe(places: [map.places[0].coordinate], in: move) == false)
        #expect(MapFraming.needsReframe(places: [map.places[1].coordinate], in: move) == false)
    }

    /// What a phone's map reports when it is told to show `asked` and cannot zoom out that far. It
    /// keeps the longitude, and moves toward the equator so it does not show past a pole.
    private func leastZoom(toward asked: MKCoordinateRegion) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25.2, longitude: asked.center.longitude),
            span: MKCoordinateSpan(latitudeDelta: 88.7, longitudeDelta: 133.9))
    }

    /// Places so far apart that the middle a phone's map shows holds neither: New York and Tokyo,
    /// two at latitude 40, and Oslo and Anchorage.
    nonisolated private static let farApart = [
        ((lat: 40.7, lon: -74.0), (lat: 35.68, lon: 139.69)), ((lat: 40.0, lon: -87.0), (lat: 40.0, lon: 87.0)),
        ((lat: 59.9, lon: 10.8), (lat: 61.2, lon: -149.9)),
    ]

    @Test(arguments: farApart)
    func placesTooFarApartToFitShowTheOneWithTheMostRecordings(
        few: (lat: Double, lon: Double), most: (lat: Double, lon: Double)
    ) throws {
        let map = RecordingsMapModel()
        map.update(listed: [view("a", at: most), view("b", at: most), view("c", at: few)], saved: [])
        map.fitPlacesIfNew()
        map.mapMoved(to: leastZoom(toward: try #require(map.nextMove())), byPerson: false)
        let move = try #require(map.nextMove())
        #expect(isInView(most, of: move))
        #expect(isInView(few, of: move) == false)
    }

    /// The map leaves the barn, or the middle of the two places, which the fit goes back to.
    @Test(arguments: farApart, [false, true])
    func aFilterThatLeavesPlacesTooFarApartShowsTheOneWithTheMostRecordings(
        places: ((lat: Double, lon: Double), (lat: Double, lon: Double)), leavesTheMiddle: Bool
    ) throws {
        let (few, most) = places
        let middle = MapFraming.region(
            around: [few, most].map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
        let map = RecordingsMapModel()
        map.update(listed: [view("x", at: barn)], saved: [])
        map.mapMoved(to: leavesTheMiddle ? leastZoom(toward: middle) : region(around: barn), byPerson: true)
        map.update(listed: [view("a", at: most), view("b", at: most), view("c", at: few)], saved: [], search: "a")
        map.mapMoved(to: leastZoom(toward: try #require(map.nextMove())), byPerson: false)
        let move = try #require(map.nextMove())
        #expect(isInView(most, of: move))
        #expect(isInView(few, of: move) == false)
    }

    /// A map told to fit a place in Tokyo and one at the hall, which it has not reached yet.
    private func mapOnItsWayToFitItsPlaces() -> RecordingsMapModel {
        let map = RecordingsMapModel()
        map.update(listed: [view("a", at: (lat: 35.68, lon: 139.69)), view("c", at: hall)], saved: [])
        map.fitPlacesIfNew()
        _ = map.nextMove()
        return map
    }

    /// A zoom in on the middle of the fit, where there is no place.
    @Test func aRegionSetBeforeTheMapFitsItsPlacesIsKept() throws {
        let map = mapOnItsWayToFitItsPlaces()
        let middle = try #require(map.region).center
        let empty = region(around: (lat: middle.latitude, lon: middle.longitude))
        map.region = empty
        #expect(map.nextMove()?.span.latitudeDelta == empty.span.latitudeDelta)
        map.mapMoved(to: empty, byPerson: false)
        #expect(map.nextMove() == nil)
        #expect(map.region?.center.longitude == middle.longitude)
    }

    /// A map whose edges change as it sets off reports the area it leaves before the one it reaches.
    @Test func aReportOfTheAreaTheMapLeavesDoesNotEndTheFit() throws {
        let map = RecordingsMapModel()
        map.update(listed: [view("x", at: barn)], saved: [])
        map.mapMoved(to: region(around: (lat: 10, lon: 10)), byPerson: true)
        map.update(listed: [view("a", at: (lat: 35.68, lon: 139.69)), view("c", at: hall)], saved: [], search: "a")
        let fit = try #require(map.nextMove())
        map.mapMoved(to: region(around: (lat: 10.2, lon: 9.7)), byPerson: false)
        #expect(map.nextMove() == nil)
        map.mapMoved(to: leastZoom(toward: fit), byPerson: false)
        let move = try #require(map.nextMove())
        #expect(MapFraming.contains(move, map.places[0].coordinate))
        #expect(MapFraming.contains(move, map.places[1].coordinate) == false)
    }

    @Test func aPersonWhoStopsTheMapFittingItsPlacesKeepsTheirArea() {
        let map = mapOnItsWayToFitItsPlaces()
        map.mapMoved(to: region(around: (lat: 10, lon: 10)), byPerson: true)
        #expect(map.nextMove() == nil)
        #expect(map.region?.center.latitude == 10)
    }

    @Test func aFilterMovesTheMapOnlyWhenItLeavesNoPinInView() {
        let map = mapShowingTheHall()
        map.update(listed: [view("a", place: "Hall", at: hall)], saved: [], search: "h")
        #expect(map.nextMove() == nil)
        map.update(listed: [], saved: [], search: "hb")
        #expect(map.nextMove() == nil)
        map.update(listed: [view("x", place: "Barn", at: barn)], saved: [], search: "b")
        #expect(map.nextMove().map { MapFraming.needsReframe(places: [map.places[0].coordinate], in: $0) } == false)
    }

    /// The search and the filter each leave one of two recordings at the only place.
    @Test(arguments: [
        ("hall", RecordingsFilters.none),
        ("", RecordingsFilters(source: .any, players: .any, key: .any, location: .notSet)),
    ])
    func aSearchOrFilterThatKeepsEveryPlaceStillBringsOneIntoView(search: String, filters: RecordingsFilters) {
        let map = RecordingsMapModel()
        map.update(listed: ["a", "b"].map { view($0, place: "Hall", at: hall) }, saved: [])
        map.mapMoved(to: region(around: (lat: 10, lon: 10)), byPerson: true)
        map.update(listed: [view("a", place: "Hall", at: hall)], saved: [], search: search, filters: filters)
        #expect(map.nextMove().map { MapFraming.needsReframe(places: [map.places[0].coordinate], in: $0) } == false)
    }

    /// Another recording at a place, a place's location saved under a new name, and a recording at
    /// a new place.
    @Test(arguments: ["added", "saved", "synced"])
    func aChangeToTheRecordingsLeavesTheMapStill(change: String) {
        let map = mapShowingTheHall()
        map.mapMoved(to: region(around: (lat: 10, lon: 10)), byPerson: true)
        let placed = [view("a", place: "Hall", at: hall), view("x", place: "Barn", at: barn)]
        switch change {
        case "added": map.update(listed: placed + [view("y", place: "Barn", at: barn)], saved: [])
        case "saved":
            map.update(
                listed: [view("a", place: "Hall", savedPlace: "p1", at: hall), placed[1]],
                saved: [saved("p1", "Town Hall")])
        default: map.update(listed: placed + [view("z", place: "Porch", at: (lat: 45, lon: -90))], saved: [])
        }
        #expect(map.nextMove() == nil)
    }

    /// What covers the map can change at any point of a move, which must still end where it was going.
    @Test func aRegionIsOnItsWayUntilTheMapRestsOrAPersonTakesOver() {
        let map = mapShowingTheHall()
        map.mapMoved(to: region(around: hall), byPerson: false)
        #expect(map.regionOnItsWay(byPerson: false) == nil)

        map.region = region(around: barn)
        #expect(map.regionOnItsWay(byPerson: true)?.center.latitude == barn.lat)
        _ = map.nextMove()
        #expect(map.regionOnItsWay(byPerson: false)?.center.latitude == barn.lat)
        #expect(map.regionOnItsWay(byPerson: true) == nil)

        map.mapMoved(to: region(around: barn), byPerson: false)
        #expect(map.regionOnItsWay(byPerson: false) == nil)
    }

    @Test func aZoomDuringAPersonsMoveStartsFromWhatTheMapShows() throws {
        let map = mapShowingTheHall()
        map.regionSize = CGSize(width: 500, height: 500)
        map.mapMoved(to: region(around: hall), byPerson: false)
        // The person has dragged the map to the barn, and it has not come to rest.
        map.zoom(by: 1)
        map.takeZoom(from: region(around: barn), byPerson: true)
        let zoomed = try #require(map.nextMove())
        #expect(abs(zoomed.center.latitude - barn.lat) < 0.01)
        #expect(zoomed.span.longitudeDelta < 0.5)
    }

    /// The map shows an area before it has any place to fit.
    @Test func aMapWithNoPlacesZooms() throws {
        let map = RecordingsMapModel()
        map.regionSize = CGSize(width: 500, height: 500)
        map.zoom(by: 1)
        map.takeZoom(from: region(around: barn), byPerson: false)
        let zoomed = try #require(map.nextMove())
        #expect(abs(zoomed.center.latitude - barn.lat) < 0.01)
        #expect(zoomed.span.longitudeDelta < 0.5)
    }

    /// The second step comes before the map takes the first, or while it moves there.
    @Test(arguments: [false, true])
    func zoomStepsAddUpWhileTheMapMoves(hasTakenTheFirst: Bool) throws {
        let map = mapShowingTheHall()
        map.regionSize = CGSize(width: 500, height: 500)
        map.mapMoved(to: region(around: hall), byPerson: false)
        map.zoom(by: 1)
        if hasTakenTheFirst {
            map.takeZoom(from: region(around: hall), byPerson: false)
            _ = map.nextMove()
        }
        map.zoom(by: 1)
        map.takeZoom(from: region(around: hall), byPerson: false)
        let twice = try #require(map.nextMove())
        let expected = try #require(
            MapFraming.region(region(around: hall), zoomedBy: 2, in: CGSize(width: 500, height: 500)))
        #expect(abs(twice.span.longitudeDelta - expected.span.longitudeDelta) < 0.000001)
    }

    @Test func whereTheMapMovesToIsNotSentBackToIt() {
        let map = mapShowingTheHall()
        map.mapMoved(to: region(around: barn), byPerson: true)
        #expect(map.region?.center.latitude == barn.lat)
        #expect(map.nextMove() == nil)
    }

    @Test func aRegionSetWhileTheMapMovesIsKept() {
        let map = mapShowingTheHall()
        map.region = region(around: barn)
        map.mapMoved(to: region(around: (lat: 10, lon: 10)), byPerson: true)
        #expect(map.nextMove()?.center.latitude == barn.lat)
    }

    /// The count opens the list at Location: Not Set, so it holds what that filter does.
    @Test func countsTheListedRecordingsWithNoCoordinates() {
        let map = RecordingsMapModel()
        let listed = [
            view("named", place: "Hall"), view("bare"), view("linked", savedPlace: "p1"),
            view("placed", at: hall),
        ]
        map.update(listed: listed, saved: [saved("p1", "Town Hall")])
        #expect(map.withoutLocation == 3)
        let notSet = RecordingsFilters(source: .any, players: .any, key: .any, location: .notSet)
        #expect(listed.filter(notSet.matches).count == map.withoutLocation)

        map.update(listed: [view("placed", at: hall)], saved: [])
        #expect(map.withoutLocation == 0)
    }

    @Test func aWindowThatChangesWidthKeepsTheMapAsItWas() throws {
        let place = ShellPlace()
        let map = place.recordingsMap
        map.update(listed: [view("a", place: "Hall", at: hall)], saved: [])
        map.view = .map
        map.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: hall.lat, longitude: hall.lon),
            span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5))
        map.open(try #require(map.places.first).key)

        for change in [place.narrowed, place.widened] {
            change()
            #expect(place.recordingsMap.view == .map)
            #expect(place.recordingsMap.region?.center.latitude == hall.lat)
            #expect(place.recordingsMap.region?.span.latitudeDelta == 0.5)
            #expect(place.recordingsMap.openPlace?.name == "Hall")
        }
    }

    /// A window that goes from full size to compact and back makes the map again each time.
    @Test func aMapMadeAgainAtAnotherSizeKeepsTheZoomAndTheMiddle() throws {
        let map = mapShowingTheHall()
        map.regionSize = CGSize(width: 513, height: 1094)
        map.mapMoved(to: region(around: barn), byPerson: true)
        let shown = try #require(map.region)

        for (size, span) in [
            (CGSize(width: 375, height: 760), shown.span.longitudeDelta * 375 / 513),
            (CGSize(width: 513, height: 1094), shown.span.longitudeDelta),
        ] {
            let first = try #require(map.resizeRegion(to: size))
            #expect(abs(first.span.longitudeDelta - span) < 0.000001)
            #expect(first.center.latitude == barn.lat)
            #expect(first.center.longitude == barn.lon)
            #expect(map.region.map(MapArea.init) == MapArea(first))
            #expect(map.nextMove() == nil)
            #expect(map.resizeRegion(to: size) == nil)
        }
    }

    /// A panel covers the open place's pin only while a phone is upright. The map moves there to bring
    /// the pin into view, and then a person moves it or does not.
    @Test(arguments: [false, true])
    func aTurnBackShowsTheMapAsItWasBeforeThePinCameIntoView(isMovedByPerson: Bool) throws {
        let (upright, sideways) = (CGSize(width: 402, height: 300), CGSize(width: 470, height: 340))
        let map = mapShowingTheHall()
        map.regionSize = sideways
        map.mapMoved(to: region(around: barn), byPerson: true)
        let shown = try #require(map.region)
        let turned = try #require(map.resizeRegion(to: upright))
        // In two steps, as when the panel takes its height after the map has its size.
        var last = turned
        for step in [0.05, 0.1] {
            var uncovered = turned
            uncovered.center.latitude -= step
            map.uncover(with: uncovered, from: last)
            _ = map.nextMove()
            map.mapMoved(to: uncovered, byPerson: false)
            last = uncovered
        }
        if isMovedByPerson { map.mapMoved(to: region(around: hall), byPerson: true) }

        let middle = map.middleBeforeUncovering(try #require(map.region))
        let back = try #require(map.resizeRegion(to: sideways))

        #expect(back.center.latitude == (isMovedByPerson ? hall.lat : shown.center.latitude))
        #expect(middle?.latitude == (isMovedByPerson ? nil : shown.center.latitude))
        #expect(map.middleBeforeUncovering(back) == nil)
    }

    /// A selection's bar covers more of the map than the tab bar it replaces.
    @Test(arguments: [false, true])
    func aTurnWhileSelectingShowsTheMapAsItWasBeforeTheSelection(isMovedByPerson: Bool) throws {
        let map = mapShowingTheHall()
        map.regionSize = CGSize(width: 470, height: 340)
        map.mapMoved(to: region(around: barn), byPerson: true)
        let shown = try #require(map.region)

        map.selection.enter(with: "a")
        map.regionSize = CGSize(width: 470, height: 320)
        var kept = shown
        kept.center.latitude += 0.05
        map.edgesChanged(from: shown, to: kept)
        if isMovedByPerson { map.mapMoved(to: region(around: hall), byPerson: true) }

        let turned = try #require(map.resizeRegion(to: CGSize(width: 402, height: 500)))
        #expect(turned.center.latitude == (isMovedByPerson ? hall.lat : barn.lat))
        // Back in two steps, as the bars take their height. The bar covers the same ground again.
        _ = try #require(map.resizeRegion(to: CGSize(width: 470, height: 330)))
        let back = try #require(map.resizeRegion(to: CGSize(width: 470, height: 320)))
        #expect(back.center.latitude == (isMovedByPerson ? hall.lat : kept.center.latitude))
    }

    @Test func aMapMadeAgainBeforeItShowsItsPlacesStillFitsThemAll() {
        let map = mapOnItsWayToFitItsPlaces()
        let fit = map.region.map(MapArea.init)
        map.regionSize = CGSize(width: 513, height: 1094)
        #expect(map.resizeRegion(to: CGSize(width: 375, height: 760)) == nil)
        #expect(map.region.map(MapArea.init) == fit)
    }

    /// The count over the list beside the map leads out of the map, which a selection must not leave.
    @Test func aSelectionHasNoWayToTheRecordingsWithoutALocation() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let recordings = [view("a", place: "Hall", at: hall), view("b")].map(\.recording)
        try await store.write { writer in
            for recording in recordings { try writer.put(recording, at: noon) }
        }
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default)?.count == 2 }
        let map = RecordingsMapModel()
        map.update(listed: model.arrangement(.default)?.views ?? [], saved: [])

        #expect(model.withoutLocationNote(map, isSelecting: false) != nil)
        #expect(model.withoutLocationNote(map, isSelecting: true) == nil)
    }

    @Test func placesTheStoresRecordingsAtTheirSavedLocations() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let theatre = try await Commands(store: store).createSavedPlace(
            name: "Jalopy Theatre", lat: hall.lat, lon: hall.lon, address: "315 Columbia St", applePlaceID: nil)
        let linked = view("linked", place: "Old name", savedPlace: theatre.id, at: hall).recording
        try await store.write { writer in try writer.put(linked, at: noon) }
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default)?.count == 1 }

        let map = RecordingsMapModel()
        map.update(listed: model.arrangement(.default)?.views ?? [], saved: model.savedPlaces)
        #expect(map.places.map(\.name) == ["Jalopy Theatre"])
        #expect(map.places.map(\.address) == ["315 Columbia St"])
    }
}
