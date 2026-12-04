import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import MapKit
import Testing

@testable import CrosstuneUI

struct LocationWordsTests {
    @Test func aPickNamesThePlaceAndAnyDetail() {
        #expect(PlaceSearchText.pick("Rex Theater", detail: "113 E Grayson St") == "Use Rex Theater, 113 E Grayson St")
        #expect(PlaceSearchText.pick("Galax, VA", detail: nil) == "Use Galax, VA")
        #expect(PlaceSearchText.pick("Galax, VA", detail: "") == "Use Galax, VA")
    }
}

@MainActor
@Suite struct MapKitPlaceSearchTests {
    @Test func theFullSearchRegionCentersOnTheHintAndSpansHalfADegree() throws {
        let hint = Coordinate(lat: 40.678, lon: -73.944, accuracyM: 12)
        let region = try #require(MapKitPlaceSearch.region(near: hint))
        #expect(region.center.latitude == 40.678)
        #expect(region.center.longitude == -73.944)
        #expect(region.span.latitudeDelta == 0.5)
        #expect(region.span.longitudeDelta == 0.5)
    }

    @Test func noHintLeavesTheSearchWorldwide() async {
        #expect(MapKitPlaceSearch.region(near: nil) == nil)
        let search = MapKitPlaceSearch(completer: FakePlaceCompleter())
        #expect(await search.localResults(for: "globe bar").isEmpty)
    }

    @Test func aLocalSearchListsAtMostSevenPlacesInRankOrder() {
        #expect(MapKitPlaceSearch.limited(Array(1...12)) == Array(1...7))
        #expect(MapKitPlaceSearch.limited(Array(1...3)) == [1, 2, 3])
    }

    @Test func answersAQueryOnceTheCompleterDoes() async throws {
        let completer = FakePlaceCompleter()
        let search = MapKitPlaceSearch(completer: completer)
        let found = Task { await search.completions(for: "Gal").map(\.title) }
        try await eventually { completer.fragments == ["Gal"] }
        completer.answer(["Galax"])
        #expect(await found.value == ["Galax"])

        #expect(await search.completions(for: "Gal").map(\.title) == ["Galax"])
        #expect(completer.fragments == ["Gal"])
    }

    @Test func aSearchForTheFragmentStillRunningWaitsForItsAnswer() async throws {
        let completer = FakePlaceCompleter()
        completer.completions = [FakePlaceSearch.completion("Old")]
        let search = MapKitPlaceSearch(completer: completer)
        let first = Task { await search.completions(for: "Gal").map(\.title) }
        try await eventually { completer.fragments == ["Gal"] }
        let second = Task { await search.completions(for: "Gal").map(\.title) }
        try await eventually { search.waitingSearches == 2 }
        completer.answer(["Galax"])
        #expect(await first.value == ["Galax"])
        #expect(await second.value == ["Galax"])
        #expect(completer.fragments == ["Gal"])
    }

    @Test func aNewerQueryEndsTheWaitOfAnOlderOne() async throws {
        let completer = FakePlaceCompleter()
        let search = MapKitPlaceSearch(completer: completer)
        let older = Task { await search.completions(for: "Ga").map(\.title) }
        try await eventually { completer.fragments == ["Ga"] }
        let newer = Task { await search.completions(for: "Gal").map(\.title) }
        #expect(await older.value.isEmpty)
        #expect(completer.fragments == ["Ga", "Gal"])
        completer.answer(["Galax"])
        #expect(await newer.value == ["Galax"])
    }

    @Test func dropsALateAnswerForAReplacedFragment() async throws {
        let completer = FakePlaceCompleter()
        let search = MapKitPlaceSearch(completer: completer)
        let older = Task { await search.completions(for: "Ga").map(\.title) }
        try await eventually { completer.fragments == ["Ga"] }
        let newer = Task { await search.completions(for: "Gal").map(\.title) }
        #expect(await older.value.isEmpty)
        try await eventually { search.waitingSearches == 1 }
        completer.answer(["Gainesville"], for: "Ga")
        #expect(search.waitingSearches == 1)
        completer.answer(["Galax"])
        #expect(await newer.value == ["Galax"])
        #expect(await search.completions(for: "Gal").map(\.title) == ["Galax"])
    }

    @Test func aQueryTooShortToSearchFindsNothingAtOnce() async throws {
        let completer = FakePlaceCompleter()
        let search = MapKitPlaceSearch(completer: completer)
        let running = Task { await search.completions(for: "Gal").map(\.title) }
        try await eventually { completer.fragments == ["Gal"] }
        #expect(await search.completions(for: "").isEmpty)
        #expect(await search.completions(for: " G ").isEmpty)
        #expect(completer.fragments == ["Gal"])
        #expect(search.waitingSearches == 1)
        completer.answer(["Galax"])
        #expect(await running.value == ["Galax"])
    }

    @Test func aFailedSearchFindsNothing() async throws {
        let completer = FakePlaceCompleter()
        completer.completions = [FakePlaceSearch.completion("Old")]
        let search = MapKitPlaceSearch(completer: completer)
        let found = Task { await search.completions(for: "Gal").map(\.title) }
        try await eventually { completer.fragments == ["Gal"] }
        completer.fail()
        #expect(await found.value.isEmpty)
    }

    @Test func aCancelledSearchStopsWaiting() async throws {
        let completer = FakePlaceCompleter()
        let search = MapKitPlaceSearch(completer: completer)
        let found = Task { await search.completions(for: "Gal").map(\.title) }
        try await eventually { completer.fragments == ["Gal"] }
        found.cancel()
        #expect(await found.value.isEmpty)
        completer.answer(["Galax"])
        #expect(await search.completions(for: "Gal").map(\.title) == ["Galax"])
    }
}
