import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneUI

private func tune(
    _ id: String, _ title: String, alternateTitles: [String] = [], composers: [String] = [], genre: String? = nil,
    type: String? = nil, key: String? = nil, modes: [String] = [], timeSignature: String? = nil,
    tunings: JSONObject = [:], deleted: Bool = false
) -> Tune {
    var tune = Tune(
        id: id, createdAt: noon, deletedAt: deleted ? noon : nil, title: title, alternateTitles: alternateTitles,
        genre: genre, tuneType: type, key: key, modes: modes, timeSignature: timeSignature, tunings: tunings)
    tune.setComposerNames(composers)
    return tune
}

private func userTune(
    _ id: String, _ tuneID: String, status: String = "known", archived: Bool = false, learnedFrom: [String] = []
) -> UserTune {
    var userTune = UserTune(id: id, createdAt: noon, tuneID: tuneID, status: status, archivedAt: archived ? noon : nil)
    userTune.setLearnedFromNames(learnedFrom)
    return userTune
}

private func tunings(_ pairs: [String: String]) -> JSONObject {
    pairs.mapValues { .object(["tuning": .string($0)]) }
}

private let catalog = CatalogSearch.entries(
    tunes: [
        tune(
            "s1", "soldier's joy", genre: "Old-time", key: "D", modes: ["major"],
            tunings: tunings(["violin": "ADAE", "five_string_banjo": "gDGBD"])),
        tune("s2", "Cluck Old Hen", alternateTitles: ["Cluck"], key: "A", modes: ["mixolydian"]),
        tune("s3", "Deleted", deleted: true),
        tune("s4", "Angeline the Baker", key: "D"),
        tune("s5", "Orphan", key: "G"),
    ],
    userTunes: [
        userTune("u1", "s1"),
        userTune("u2", "s2", status: "learning"),
        userTune("u3", "s3"),
        userTune("u4", "s4", status: "want_to_learn", archived: true),
    ])

private func ids(_ entries: [CatalogEntry]) -> [String] { entries.map(\.tune.id) }

private let blankAndSentinel = CatalogSearch.entries(
    tunes: [
        tune("b1", "A", genre: "\u{300}", key: "None"), tune("b2", "B", genre: "  ", key: "D"),
        tune("b3", "C", genre: "All", key: "G"),
    ],
    userTunes: [userTune("ub1", "b1"), userTune("ub2", "b2"), userTune("ub3", "b3")])

struct CatalogFilteringTests {
    @Test func joinsActivePairsAndSortsByTitleIgnoringCase() {
        #expect(ids(catalog) == ["s4", "s2", "s1"])
    }

    @Test func hidesArchivedTunesUnlessAsked() {
        #expect(ids(CatalogSearch.filter(catalog, by: .default)) == ["s2", "s1"])
        #expect(ids(CatalogSearch.filter(catalog, by: CatalogFilters(archived: true))) == ["s4", "s2", "s1"])
    }

    @Test func matchesTheQueryAgainstTitlesAlternateTitlesAndComposers() {
        #expect(ids(CatalogSearch.filter(catalog, by: .default, query: "SOLD")) == ["s1"])
        #expect(ids(CatalogSearch.filter(catalog, by: .default, query: " cluck ")) == ["s2"])
        let reavy = CatalogSearch.entries(
            tunes: [tune("r1", "Lucy Farr", composers: ["Ed Reavy"])], userTunes: [userTune("ru1", "r1")])
        #expect(ids(CatalogSearch.filter(reavy, by: .default, query: "reavy")) == ["r1"])
    }

    @Test func ignoresAccentsWhenMatching() {
        let accented = CatalogSearch.entries(
            tunes: [tune("e1", "Été Waltz")], userTunes: [userTune("eu1", "e1")])
        #expect(ids(CatalogSearch.filter(accented, by: .default, query: "ete waltz")) == ["e1"])
        #expect(ids(CatalogSearch.filter(accented, by: .default, query: "ETE")) == ["e1"])
    }

    @Test func matchesAFacetValueTheSharedFoldCallsTheSame() {
        let spelled = CatalogSearch.entries(
            tunes: [tune("f1", "A", genre: " Fe\u{302}te "), tune("f2", "B", genre: "Fete Noire")],
            userTunes: [userTune("fu1", "f1"), userTune("fu2", "f2")])
        #expect(ids(CatalogSearch.filter(spelled, by: CatalogFilters(facets: [.genre: "F\u{EA}TE"]))) == ["f1"])
    }

    @Test func offersNoOptionAStoredFilterWouldReadAsAnyOrNoKeyOrTheFoldCallsBlank() {
        let values = CatalogSearch.facetValues(blankAndSentinel)
        #expect(values[.key] == ["D", "G"])
        #expect(values[.genre] == [])
    }

    @Test func readsAValueThatFoldsToNothingAsMissingAndMatchesNoFilterWithIt() {
        #expect(
            ids(CatalogSearch.filter(blankAndSentinel, by: CatalogFilters(missing: .facet(.genre)))) == ["b1", "b2"])
        #expect(CatalogSearch.filter(blankAndSentinel, by: CatalogFilters(facets: [.genre: "\u{301}"])).isEmpty)
    }

    @Test func tellsWhichValuesCanBeAFilter() {
        #expect(CatalogSearch.isFilterValue("Irish", for: .genre))
        #expect(CatalogSearch.isFilterValue(" ALL ", for: .genre) == false)
        #expect(CatalogSearch.isFilterValue("\u{300}", for: .genre) == false)
        #expect(CatalogSearch.isFilterValue("None", for: .genre))
        #expect(CatalogSearch.isFilterValue("n\u{F3}ne", for: .key) == false)
    }

    @Test func filtersByStatusAndEachFacet() {
        #expect(ids(CatalogSearch.filter(catalog, by: CatalogFilters(status: "learning"))) == ["s2"])
        #expect(ids(CatalogSearch.filter(catalog, by: CatalogFilters(facets: [.key: "D"]))) == ["s1"])
        #expect(ids(CatalogSearch.filter(catalog, by: CatalogFilters(facets: [.mode: "mixolydian"]))) == ["s2"])
        #expect(ids(CatalogSearch.filter(catalog, by: CatalogFilters(facets: [.genre: "old-time"]))) == ["s1"])
        #expect(ids(CatalogSearch.filter(catalog, by: CatalogFilters(facets: [.tuning("violin"): "ADAE"]))) == ["s1"])
        #expect(
            CatalogSearch.filter(catalog, by: CatalogFilters(facets: [.tuning("five_string_banjo"): "gCGCD"])).isEmpty)
    }

    @Test func matchesAModeHeldByAnyPart() {
        let kesh = CatalogSearch.entries(
            tunes: [tune("k1", "The Kesh", modes: ["major", "mixolydian"]), tune("k2", "Sally Ann")],
            userTunes: [userTune("ku1", "k1"), userTune("ku2", "k2")])
        #expect(ids(CatalogSearch.filter(kesh, by: CatalogFilters(facets: [.mode: "mixolydian"]))) == ["k1"])
        #expect(CatalogSearch.filter(kesh, by: .default).count == 2)
        #expect(CatalogSearch.facetValues(kesh)[.mode] == ["major", "mixolydian"])
    }

    @Test func listsDistinctSortedFacetValuesArchivedIncluded() {
        let values = CatalogSearch.facetValues(catalog)
        #expect(values[.key] == ["A", "D"])
        #expect(values[.mode] == ["major", "mixolydian"])
        #expect(values[.tuning("violin")] == ["ADAE"])
        #expect(values[.tuning("five_string_banjo")] == ["gDGBD"])
        #expect(values[.genre] == ["Old-time"])
        #expect(values[.tuneType] == [])
    }

    @Test func foldsSpellingsThatDifferOnlyByCaseIntoOneOption() {
        let entries = CatalogSearch.entries(
            tunes: [tune("a", "A", genre: "old-time", key: "D"), tune("b", "B", genre: "Old-Time", key: "d")],
            userTunes: [userTune("ua", "a"), userTune("ub", "b")])
        let values = CatalogSearch.facetValues(entries)
        #expect(values[.key] == ["D"])
        #expect(values[.genre] == ["Old-Time"])
        #expect(CatalogSearch.filter(entries, by: CatalogFilters(facets: [.key: "D"])).count == 2)
    }

    @Test func offersAFacetOnlyWithValuesAndATuningOnlyForAPlayedInstrument() {
        let values = CatalogSearch.facetValues(catalog)
        #expect(
            CatalogSearch.visibleFacets(values, instruments: ["violin"]) == [.key, .mode, .tuning("violin"), .genre])
        #expect(
            CatalogSearch.visibleFacets(values, instruments: ["five_string_banjo"])
                == [.key, .mode, .tuning("five_string_banjo"), .genre])
    }

    @Test func clearsHiddenFacets() {
        let filters = CatalogFilters(
            status: "known", facets: [.key: "D", .tuneType: "Reel", .tuning("guitar"): "DADGAD"], archived: true)
        let cleared = filters.clearingHidden(visible: [.key, .mode, .genre])
        #expect(cleared == CatalogFilters(status: "known", facets: [.key: "D"], archived: true))
    }

    @Test func labelsTheCountsTheSameWayEverywhere() {
        #expect(CatalogSearch.countLabel(visible: 84, total: 84) == "84 tunes")
        #expect(CatalogSearch.countLabel(visible: 11, total: 84) == "11 of 84 tunes")
        #expect(CatalogSearch.countLabel(visible: 1, total: 84) == "1 of 84 tunes")
        #expect(CatalogSearch.countLabel(visible: 1, total: 1) == "1 tune")
        #expect(CatalogSearch.countLabel(visible: 0, total: 0) == "0 tunes")
    }

    @Test func countsEveryFilterAndResetsThemAll() {
        let filters = CatalogFilters(
            status: "learning", facets: [.key: "D", .tuneType: "Reel", .genre: "Irish", .mode: "dorian"],
            archived: true)
        #expect(filters.setCount == 6)
        #expect(filters.cleared == CatalogFilters())
        #expect(filters.cleared.setCount == 0)
        #expect(filters.cleared.status == nil)
        #expect(FiltersButton.name(setCount: 0) == "Filters")
        #expect(FiltersButton.name(setCount: filters.setCount) == "Filters, 6 set")
    }

    @Test func keepsKeyOffTheTokensAndEveryFacetInTheSheet() {
        #expect(CatalogFacet.all.filter { !$0.isToken } == [.key])
        #expect(CatalogFacet.tuneType.isToken && CatalogFacet.tuning("violin").isToken)
        #expect(CatalogFacet.mode.isToken && CatalogFacet.genre.isToken)
    }

    @Test func showsASetKeyOnItsControlAndASetTypeAsAToken() {
        let filters = CatalogFilters(status: "learning", facets: [.key: "D", .tuneType: "Reel", .genre: "Irish"])
        #expect(CatalogFilterRow.setFilters(filters, played: ["violin"]).map(\.label) == ["Reel", "Irish"])
    }

    @Test func keepsAStaleSetValueAsAChoiceWithoutDuplicatingAHeldOne() {
        #expect(CatalogSearch.choices(["A", "D"], set: "Bb") == ["A", "D", "Bb"])
        #expect(CatalogSearch.choices(["A", "D"], set: "D") == ["A", "D"])
        #expect(CatalogSearch.choices(["A", "D"], set: nil) == ["A", "D"])
        #expect(CatalogSearch.selected(["A", "D"], set: "Bb") == "Bb")
        #expect(CatalogSearch.selected(["A", "D"], set: nil) == nil)
    }

    @Test func offersOneOptionForASetValueTheFoldCallsTheSameAsAFacetValue() {
        // The stats row for these shows "Bruce Molsky", the spelling most of them hold, and a tap
        // on it stores that spelling, though the tune that sorts first holds another.
        let entries = CatalogSearch.entries(
            tunes: [tune("m1", "A Tune"), tune("m2", "B Tune"), tune("m3", "C Tune")],
            userTunes: [
                userTune("mu1", "m1", learnedFrom: ["bruce molsky"]),
                userTune("mu2", "m2", learnedFrom: ["Bruce Molsky"]),
                userTune("mu3", "m3", learnedFrom: ["Bruce Molsky"]),
            ])
        let values = CatalogSearch.facetValues(entries)[.learnedFrom] ?? []
        #expect(values == ["Bruce Molsky"])
        #expect(CatalogSearch.choices(values, set: "Bruce Molsky") == ["Bruce Molsky"])
        #expect(CatalogSearch.selected(values, set: "Bruce Molsky") == "Bruce Molsky")
        #expect(CatalogSearch.choices(values, set: " bruce MOLSKY") == ["Bruce Molsky"])
        #expect(CatalogSearch.selected(values, set: " bruce MOLSKY") == "Bruce Molsky")
    }

    @Test func showsEachSetFilterAsARemovableCapsule() {
        let filters = CatalogFilters(
            status: "known", facets: [.key: "D", .genre: "Irish", .tuning("violin"): "Cross A (AEAE)"], archived: true)
        let set = CatalogFilterRow.setFilters(filters, played: ["violin"])
        #expect(set.map(\.label) == ["Violin: Cross A (AEAE)", "Irish", "Archived shown"])
        #expect(set.map(\.id) == ["tuning:violin", "genre", "archived"])
        var removed = filters
        set[0].remove(&removed)
        #expect(removed == CatalogFilters(status: "known", facets: [.key: "D", .genre: "Irish"], archived: true))
        set[2].remove(&removed)
        #expect(removed.archived == false)
    }

    @Test func namesTheFieldOnAComposerOrLearnedFromCapsuleSoOnePersonStaysApart() {
        let filters = CatalogFilters(facets: [.composer: "Ed Haley", .learnedFrom: "Ed Haley"])
        #expect(
            CatalogFilterRow.setFilters(filters, played: ["violin"]).map(\.label) == [
                "\(TuneFieldLabels.composer): Ed Haley", "\(TuneFieldLabels.learnedFrom): Ed Haley",
            ])
    }

    @Test func findsTunesWithNoKey() {
        let entries = CatalogSearch.entries(
            tunes: [tune("n1", "Keyed", key: "D"), tune("n2", "Nil key"), tune("n3", "Blank key", key: "  ")],
            userTunes: [userTune("nu1", "n1"), userTune("nu2", "n2"), userTune("nu3", "n3")])
        let filters = CatalogFilters(facets: [.key: CatalogFilters.noKey])
        #expect(ids(CatalogSearch.filter(entries, by: filters)) == ["n3", "n2"])
        // No key leads the key choices, and a blank key is never a choice of its own.
        #expect(CatalogSearch.facetValues(entries)[.key] == [CatalogFilters.noKey, "D"])
    }

    @Test func offersNoKeyOnlyBesideAKeyItWouldNarrow() {
        let keyless = CatalogSearch.entries(tunes: [tune("n2", "Nil key")], userTunes: [userTune("nu2", "n2")])
        #expect(CatalogSearch.facetValues(keyless)[.key] == [])
        let keyed = CatalogSearch.entries(tunes: [tune("n1", "Keyed", key: "D")], userTunes: [userTune("nu1", "n1")])
        #expect(CatalogSearch.facetValues(keyed)[.key] == ["D"])
    }

    @Test func keepsAStaleNoKeyFilterFirstAndNamesItInWords() {
        #expect(CatalogSearch.choices(["A", "D"], set: CatalogFilters.noKey) == [CatalogFilters.noKey, "A", "D"])
        #expect(CatalogFacet.key.valueLabel(CatalogFilters.noKey) == KeyChooser.unknownKey)
        #expect(CatalogFacet.key.valueLabel("D") == "D")
        let filters = CatalogFilters(facets: [.key: CatalogFilters.noKey])
        #expect(CatalogFacet.key.capsuleLabel(CatalogFilters.noKey, played: []) == KeyChooser.unknownKey)
        #expect(CatalogFilters(stored: filters.stored) == filters)
    }

    @Test func labelsATuningFacetAndCountsArchivedTunes() {
        let tenor = CatalogFacet.tuning("tenor_banjo")
        #expect(tenor.label(played: ["violin"]) == "Tenor Banjo Tuning")
        #expect(tenor.label(played: ["tenor_banjo"]) == "Banjo Tuning")
        #expect(tenor.capsuleLabel("Irish (GDAE)", played: ["tenor_banjo"]) == "Banjo: Irish (GDAE)")
        #expect(CatalogFilterSheet.archivedFooter(1) == "1 archived tune")
        #expect(CatalogFilterSheet.archivedFooter(3) == "3 archived tunes")
    }

    @Test func filterSheetFooterShowsTheCount() {
        #expect(
            CatalogFilterSheet.footerCount(visible: 10, total: 10) == CatalogSearch.countLabel(visible: 10, total: 10))
        #expect(CatalogFilterSheet.footerCount(visible: 10, total: 12) == "10 of 12 tunes")
    }
}

struct ComposerAndLearnedFromTests {
    private let entries = CatalogSearch.entries(
        tunes: [
            tune("c1", "Sally Ann", composers: ["Ed Haley"]), tune("c2", "Lucy Farr", composers: ["ed haley"]),
            tune("c3", "Plain Title"), tune("c4", "Blank", composers: ["  "]),
        ],
        userTunes: [
            userTune("cu1", "c1", learnedFrom: ["Bruce Molsky"]),
            userTune("cu2", "c2", learnedFrom: [" bruce molsky "]),
            userTune("cu3", "c3", archived: true, learnedFrom: ["   "]), userTune("cu4", "c4"),
        ])

    private func shown(_ filters: CatalogFilters, query: String = "") -> [String] {
        ids(CatalogSearch.filter(entries, by: filters, query: query))
    }

    @Test func filtersByTheUsersLearnedFromIgnoringCaseAndPadding() {
        #expect(shown(CatalogFilters(facets: [.learnedFrom: "bruce molsky"])) == ["c2", "c1"])
    }

    @Test func filtersByTheTunesComposer() {
        #expect(shown(CatalogFilters(facets: [.composer: "ED HALEY"])) == ["c2", "c1"])
    }

    @Test func offersOneValuePerSpellingAndNoneForBlanksArchivedIncluded() {
        let values = CatalogSearch.facetValues(entries)
        #expect(values[.learnedFrom]?.count == 1)
        #expect(values[.composer]?.count == 1)
        let archived = CatalogSearch.entries(
            tunes: [tune("a1", "A")], userTunes: [userTune("au1", "a1", archived: true, learnedFrom: ["Kevin"])])
        #expect(CatalogSearch.facetValues(archived)[.learnedFrom] == ["Kevin"])
    }

    @Test func neverOffersAllAsALearnedFrom() {
        #expect(CatalogSearch.isFilterValue("All", for: .learnedFrom) == false)
        let all = CatalogSearch.entries(tunes: [tune("x", "X")], userTunes: [userTune("xu", "x", learnedFrom: ["All"])])
        #expect(CatalogSearch.facetValues(all)[.learnedFrom] == [])
    }

    @Test func offersGenreTimeSignatureComposerAndLearnedFromLastAndKeepsThemOffTheScreen() {
        #expect(CatalogFacet.all.suffix(4) == [.genre, .timeSignature, .composer, .learnedFrom])
        let values = CatalogSearch.facetValues(entries)
        #expect(CatalogSearch.visibleFacets(values, instruments: []) == [.composer, .learnedFrom])
        #expect(CatalogFacet.onScreen.contains(.composer) == false)
        #expect(CatalogFacet.onScreen.contains(.learnedFrom) == false)
        #expect(CatalogFacet.composer.label(played: []) == TuneFieldLabels.composer)
        #expect(CatalogFacet.learnedFrom.label(played: []) == TuneFieldLabels.learnedFrom)
    }

    @Test func storesBothUnderTheWebsKeysAndReadsAbsentOnesAsAny() {
        let filters = CatalogFilters(facets: [.composer: "Ed Haley", .learnedFrom: "Bruce Molsky"])
        guard case .object(let object) = filters.stored else {
            Issue.record("not an object")
            return
        }
        #expect(object["composer"] == .string("Ed Haley") && object["learned_from"] == .string("Bruce Molsky"))
        #expect(CatalogFilters(stored: filters.stored) == filters)
        let old = CatalogFilters(stored: .object(["status": .string("known"), "genre": .string("Irish")]))
        #expect(old[.composer] == nil && old[.learnedFrom] == nil)
    }

    @Test func matchesATuneByAnyOfItsNames() {
        let twoNames = CatalogSearch.entries(
            tunes: [tune("t", "Sally Ann", composers: ["Ed Haley", "Ray Alden"]), tune("o", "Other")],
            userTunes: [userTune("tu", "t", learnedFrom: ["Bruce Molsky", "Kevin Wimmer"]), userTune("ou", "o")])
        #expect(ids(CatalogSearch.filter(twoNames, by: CatalogFilters(facets: [.composer: "ray alden"]))) == ["t"])
        #expect(
            ids(CatalogSearch.filter(twoNames, by: CatalogFilters(facets: [.learnedFrom: "Kevin Wimmer"]))) == ["t"])
        let values = CatalogSearch.facetValues(twoNames)
        #expect(Set(values[.composer] ?? []) == ["Ed Haley", "Ray Alden"])
        #expect(Set(values[.learnedFrom] ?? []) == ["Bruce Molsky", "Kevin Wimmer"])
        #expect(ids(CatalogSearch.filter(twoNames, by: .default, query: "alden")) == ["t"])
        #expect(ids(CatalogSearch.filter(twoNames, by: .default, query: "wimmer")) == ["t"])
    }

    @Test func searchesTheLearnedFrom() {
        let kevin = CatalogSearch.entries(
            tunes: [tune("k", "Plain Title")], userTunes: [userTune("ku", "k", learnedFrom: ["Kevin Wimmer"])])
        #expect(ids(CatalogSearch.filter(kevin, by: .default, query: "kev")) == ["k"])
    }

    @Test func missingLearnedFromReadsTheUsersRow() {
        let held = CatalogSearch.entries(
            tunes: [tune("m", "M")], userTunes: [userTune("mu", "m", learnedFrom: ["Sam"])])
        #expect(MissingAttribute.facet(.learnedFrom).isMissing(in: held[0]) == false)
        #expect(MissingAttribute.facet(.learnedFrom).isMissing(in: catalog[0]))
    }
}

struct MissingFilterTests {
    private let entries = CatalogSearch.entries(
        tunes: [
            tune(
                "a", "Alpha", composers: ["Ed Reavy"], genre: "Irish", key: "D", modes: ["major"],
                tunings: tunings(["violin": "ADAE"])),
            tune("b", "Bravo", composers: ["  "], key: " "),
            tune("c", "Charlie", modes: [""]),
        ],
        userTunes: [userTune("ua", "a"), userTune("ub", "b"), userTune("uc", "c")],
        withAudio: ["a"])

    private func shown(_ filters: CatalogFilters) -> [String] { ids(CatalogSearch.filter(entries, by: filters)) }

    @Test func hidesTunesWithAudioWhenMissingAudio() {
        #expect(shown(CatalogFilters(missing: .audio)) == ["b", "c"])
        #expect(shown(.default) == ["a", "b", "c"])
    }

    @Test func findsTunesMissingAnAttribute() {
        #expect(shown(CatalogFilters(missing: .facet(.composer))) == ["b", "c"])
        #expect(shown(CatalogFilters(missing: .facet(.key))) == ["b", "c"])
        #expect(shown(CatalogFilters(missing: .facet(.mode))) == ["b", "c"])
        #expect(shown(CatalogFilters(missing: .facet(.tuning("violin")))) == ["b", "c"])
        #expect(shown(CatalogFilters(missing: .facet(.genre))) == ["b", "c"])
        #expect(shown(CatalogFilters(missing: .facet(.learnedFrom))) == ["a", "b", "c"])
    }

    @Test func offersOnlyAttributesSomeTuneHolds() {
        #expect(
            CatalogSearch.missingChoices(entries)
                == [
                    .facet(.key), .facet(.mode), .facet(.genre), .facet(.composer), .facet(.tuning("violin")), .audio,
                ])
        let silent = CatalogSearch.entries(tunes: [tune("a", "A")], userTunes: [userTune("ua", "a")], withAudio: [])
        #expect(CatalogSearch.missingChoices(silent).contains(.audio) == false)
    }

    @Test func offersAMissingTuningOnlyForAPlayedInstrument() {
        let violin = CatalogOverview(entries: catalog, instruments: ["violin"]).missingChoices
        #expect(violin.contains(.facet(.tuning("violin"))))
        #expect(violin.contains(.facet(.tuning("five_string_banjo"))) == false)
        #expect(CatalogOverview(entries: catalog, instruments: []).missingChoices.allSatisfy { $0.tuningFacet == nil })
    }

    @Test func filtersByTimeSignatureAndOffersEachOneTheCatalogHolds() {
        let catalog = CatalogSearch.entries(
            tunes: [
                tune("w1", "Midnight on the Water", timeSignature: "3/4"),
                tune("w2", "Blackberry Blossom", timeSignature: "4/4"), tune("w3", "Unknown Meter"),
            ],
            userTunes: [userTune("wu1", "w1"), userTune("wu2", "w2"), userTune("wu3", "w3")])
        let found = CatalogSearch.filter(catalog, by: CatalogFilters(facets: [.timeSignature: "3/4"]))
        #expect(found.map(\.tune.id) == ["w1"])
        #expect(CatalogSearch.facetValues(catalog)[.timeSignature] == ["3/4", "4/4"])
        #expect(CatalogFacet.timeSignature.storageKey == "time_signature")
        #expect(CatalogFacet.timeSignature.label(played: []) == TuneFieldLabels.timeSignature)
        #expect(
            CatalogFacet.timeSignature.capsuleLabel("other", played: [])
                == "\(CatalogFacet.timeSignatureCapsule): other")
    }

    @Test func neverOffersOrMatchesAudioOnEntriesReadWithoutIt() {
        let unread = CatalogSearch.entries(tunes: [tune("a", "A")], userTunes: [userTune("ua", "a")])
        #expect(CatalogSearch.missingChoices(unread).contains(.audio) == false)
        #expect(CatalogSearch.filter(unread, by: CatalogFilters(missing: .audio)).isEmpty)
    }

    @Test func marksTunesWithAudioOnTheEntry() {
        #expect(entries.map(\.hasAudio) == [true, false, false])
        let unread = CatalogSearch.entries(tunes: [tune("a", "A")], userTunes: [userTune("ua", "a")])
        #expect(unread.map(\.hasAudio) == [nil])
    }

    @Test func keepsAStaleMissingAttributeAsAnOption() {
        let overview = CatalogOverview(entries: entries, instruments: ["violin"])
        let filters = CatalogFilters(missing: .facet(.timeSignature))
        let results = CatalogResults(
            entries: entries, instruments: [], filters: filters, facetValues: [:], facets: [], visible: [],
            outcome: .none, total: 0, archivedCount: 0, missingChoices: overview.missingChoices)
        #expect(results.missingOptions.last == .facet(.timeSignature))
    }

    @Test func clearsAMissingTuningForAnInstrumentNotPlayed() {
        let filters = CatalogFilters(missing: .facet(.tuning("guitar")))
        #expect(filters.clearingHidden(visible: [.tuning("violin")]).missing == nil)
        #expect(filters.clearingHidden(visible: [.tuning("guitar")]).missing == .facet(.tuning("guitar")))
        #expect(CatalogFilters(missing: .facet(.composer)).clearingHidden(visible: []).missing == .facet(.composer))
    }

    @Test func countsAndClearsStatusAndMissing() {
        let filters = CatalogFilters(status: "known", missing: .audio)
        #expect(filters.setCount == 2)
        #expect(filters.cleared == CatalogFilters())
    }

    @Test func showsACapsuleForMissing() {
        let set = CatalogFilterRow.setFilters(CatalogFilters(missing: .audio), played: ["violin"])
        #expect(set.map(\.label) == ["\(CatalogFilterSheet.missing) \(MissingAttribute.audio.label(played: []))"])
        var removed = CatalogFilters(status: "known", missing: .audio)
        set[0].remove(&removed)
        #expect(removed == CatalogFilters(status: "known"))
    }

    @Test func storedWebShapeRoundTrips() {
        let filters = CatalogFilters(missing: .audio)
        guard case .object(let object) = filters.stored else {
            Issue.record("not an object")
            return
        }
        #expect(object["missing"] == .string("audio") && object["unheard"] == nil)
        #expect(CatalogFilters(stored: filters.stored) == filters)
        let tuning = CatalogFilters(missing: .facet(.tuning("violin")))
        #expect(tuning.stored == CatalogFilters(stored: tuning.stored).stored)
        guard case .object(let t) = tuning.stored else {
            Issue.record("not an object")
            return
        }
        #expect(t["missing"] == .string("tuning:violin"))
    }

    @Test func readsAWebWrittenFilter() throws {
        let literal = """
            {"status":"known","key":"all","tune_type":"Reel","mode":"all","genre":"all",
             "tuning:violin":"ADAE","tuning:five_string_banjo":"all","tuning:tenor_banjo":"all",
             "tuning:guitar":"all","tuning:mandolin":"all","tuning:bouzouki":"all",
             "tuning:mountain_dulcimer":"all","archived":false,"unheard":true,"missing":"tuning:violin"}
            """
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(literal.utf8))
        #expect(
            CatalogFilters(stored: value)
                == CatalogFilters(
                    status: "known", facets: [.tuneType: "Reel", .tuning("violin"): "ADAE"],
                    missing: .facet(.tuning("violin"))))
    }

    @Test func readsTheRetiredUnheardFlagAsMissingAudio() {
        #expect(CatalogFilters(stored: .object(["unheard": .bool(true)])).missing == .audio)
        #expect(
            CatalogFilters(stored: .object(["unheard": .bool(true), "missing": .string("composer")])).missing
                == .facet(.composer))
        #expect(CatalogFilters(stored: .object(["unheard": .bool(false)])).missing == nil)
    }

    @Test func readsInvalidValuesAsDefaults() {
        let read = CatalogFilters(stored: .object(["unheard": .string("yes"), "missing": .string("bogus")]))
        #expect(read == .default)
        #expect(CatalogFilters(stored: .object(["missing": .string("all")])).missing == nil)
    }
}

struct CatalogFilterStorageTests {
    @Test func readsDefaultsForMissingOrMalformedValues() {
        #expect(CatalogFilters(stored: nil) == .default)
        #expect(CatalogFilters(stored: .string("nonsense")) == .default)
        #expect(CatalogFilters(stored: .object(["status": .string("bogus"), "archived": .string("yes")])) == .default)
        let read = CatalogFilters(
            stored: .object(["key": .string("A"), "archived": .bool(true), "status": .string("all")]))
        #expect(read == CatalogFilters(facets: [.key: "A"], archived: true))
    }

    @Test func readsAFilterUnderARetiredKeyAsAny() {
        let read = CatalogFilters(
            stored: .object([
                "tuning": .string("AEAE"), "violin_tuning": .string("ADAE"), "query": .string("soldier"),
            ]))
        #expect(read == .default)
        guard case .object(let object) = read.stored else {
            Issue.record("not an object")
            return
        }
        #expect(object["tuning"] == nil && object["violin_tuning"] == nil && object["query"] == nil)
    }

    @Test func storesTheWebsShapeWithEveryField() throws {
        let filters = CatalogFilters(status: "learning", facets: [.tuneType: "Reel", .tuning("violin"): "ADAE"])
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(filters.stored)) as? [String: Any]
        let expected: [String: Any] = [
            "status": "learning", "key": "all", "tune_type": "Reel", "mode": "all", "genre": "all",
            "time_signature": "all",
            "composer": "all", "learned_from": "all",
            "tuning:violin": "ADAE", "tuning:five_string_banjo": "all", "tuning:tenor_banjo": "all",
            "tuning:guitar": "all", "tuning:mandolin": "all", "tuning:bouzouki": "all",
            "tuning:mountain_dulcimer": "all", "archived": false, "missing": "all",
        ]
        #expect(NSDictionary(dictionary: json ?? [:]).isEqual(to: expected))
        #expect(CatalogFilters(stored: filters.stored) == filters)
    }
}

struct SearchIntentTests {
    private let entries = CatalogSearch.entries(
        tunes: [
            tune("s1", "Soldier's Joy"),
            tune("s2", "Cluck Old Hen", alternateTitles: ["Cluckin Hen"]),
            tune("s3", "Ashokan Farewell"),
            tune("s4", "Été Waltz"),
        ],
        userTunes: [
            userTune("u1", "s1"), userTune("u2", "s2"), userTune("u3", "s3", archived: true), userTune("u4", "s4"),
        ])

    private func entry(_ id: String) -> CatalogEntry { entries.first { $0.tune.id == id }! }

    @Test func offersNothingForABlankQuery() {
        #expect(SearchOutcome(entries: entries, visible: entries, query: "", archivedShown: false) == .none)
        #expect(SearchOutcome(entries: entries, visible: [], query: "   ", archivedShown: false) == .none)
    }

    @Test func offersAnotherTuneWhenAVisibleTuneHasTheTitle() {
        let outcome = SearchOutcome(
            entries: entries, visible: [entry("s1")], query: "soldier's joy", archivedShown: false)
        #expect(outcome == .create(title: "soldier's joy", another: true, hidden: nil))
        #expect(outcome.addTypedTitleLabel == "Add Another \"soldier's joy\"")
        #expect(
            SearchOutcome(entries: entries, visible: [entry("s2")], query: "cluckin hen", archivedShown: false)
                == .create(title: "cluckin hen", another: true, hidden: nil))
        #expect(
            SearchOutcome(entries: entries, visible: [entry("s4")], query: " ete waltz ", archivedShown: false)
                == .create(title: "ete waltz", another: true, hidden: nil))
    }

    @Test func pointsToAHiddenExactMatch() {
        let archived = SearchOutcome(entries: entries, visible: [], query: "ashokan farewell", archivedShown: false)
        #expect(archived.hidden == HiddenMatch(entry: entry("s3"), reason: .archived))
        #expect(archived.hidden?.note == "\"Ashokan Farewell\" is archived.")
        #expect(archived.hidden?.openName == "Open Ashokan Farewell")
        let filtered = SearchOutcome(
            entries: entries, visible: [entry("s2")], query: "SOLDIER'S JOY", archivedShown: false)
        #expect(filtered.hidden == HiddenMatch(entry: entry("s1"), reason: .filtered))
        #expect(filtered.hidden?.note == "\"Soldier's Joy\" is hidden by your filters.")
        #expect(
            SearchOutcome(entries: entries, visible: [], query: "Ashokan Farewell", archivedShown: true).hidden?.reason
                == .filtered)
    }

    @Test func offersToCreateTheTrimmedQueryWhenNothingMatchesExactly() {
        let outcome = SearchOutcome(entries: entries, visible: [entry("s1")], query: "  Soldier ", archivedShown: false)
        #expect(outcome == .create(title: "Soldier", another: false, hidden: nil))
        #expect(outcome.addTypedTitleLabel == "Add \"Soldier\"")
    }

    @Test func returnOpensTheOnlyVisibleTuneWhateverTheOutcome() {
        let hidden = SearchOutcome.create(
            title: "Ashokan Farewell", another: true, hidden: HiddenMatch(entry: entry("s3"), reason: .archived))
        for outcome in [SearchOutcome.none, .create(title: "Soldier", another: false, hidden: nil), hidden] {
            #expect(SearchSubmit(query: "s", visible: [entry("s1")], outcome: outcome) == .open(tuneID: "s1"))
            #expect(SearchSubmit(query: "o", visible: [entry("s1"), entry("s2")], outcome: outcome) == .dismiss)
        }
        #expect(SearchSubmit(query: "s", visible: [], outcome: hidden) == .open(tuneID: "s3"))
    }

    @Test func returnCreatesOnlyWhenNothingMatches() {
        let create = SearchOutcome.create(title: "Soldier", another: false, hidden: nil)
        #expect(SearchSubmit(query: "s", visible: [], outcome: create) == .create(title: "Soldier"))
        #expect(SearchSubmit(query: "s", visible: [], outcome: .none) == .dismiss)
        #expect(SearchSubmit(query: "  ", visible: [entry("s1")], outcome: .none) == .dismiss)
    }
}

@Suite struct TunesWithAudioTests {
    @Test func readsAudioFromLiveRecordingsAndLinksOnly() async throws {
        let root = TemporaryRoot()
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let sampleWithAudio = Set(
            SampleCatalog.recordings.filter { $0.recording.deletedAt == nil }.compactMap(\.recording.tuneID)
                + SampleCatalog.links.filter { $0.deletedAt == nil }.map(\.tuneID))
        let quiet = try #require(SampleCatalog.entries.map(\.tune.id).first { !sampleWithAudio.contains($0) })
        try await store.write { writer in
            try Recording(id: "gone", deletedAt: noon, tuneID: quiet, source: "microphone", recordedAt: noon)
                .insert(writer.db)
            try Recording(id: "unfiled", tuneID: nil, source: "microphone", recordedAt: noon).insert(writer.db)
        }
        let before = try await store.read { try CatalogModel.fetchEntries($0, withAudio: true) }
        #expect(before.filter { $0.hasAudio == true }.map(\.tune.id).sorted() == sampleWithAudio.sorted())
        #expect(try await store.read { try CatalogModel.fetchEntries($0) }.allSatisfy { $0.hasAudio == nil })

        try await store.write { writer in
            try RecordingLink(id: "live", tuneID: quiet, url: "https://example.com/a", provider: "other")
                .insert(writer.db)
        }
        let with = try await store.read { try CatalogModel.fetchEntries($0, withAudio: true) }
        #expect(with.first { $0.tune.id == quiet }?.hasAudio == true)
    }
}

@MainActor
@Suite struct CatalogModelTests {
    private func sampleStore(_ root: TemporaryRoot) async throws -> CrosstuneStore {
        try await SampleCatalog.copiedStore(root: root.url)
    }

    @Test func showsTheWholeCatalogWithItsCounts() async throws {
        let root = TemporaryRoot()
        let model = CatalogModel(store: try await sampleStore(root))
        try await eventually { model.results != nil }
        let results = try #require(model.results)
        #expect(results.entries.count == SampleCatalog.entries.count)
        #expect(results.visible.count == SampleCatalog.entries.count - 1)
        #expect(results.archivedCount == 1)
        #expect(results.countLabel == "\(SampleCatalog.entries.count - 1) tunes")

        model.query = "farewell"
        #expect(model.results?.visible.map(\.tune.title) == ["Ashokan Farewell", "Elzic's Farewell"])
        #expect(model.results?.countLabel == "2 of \(SampleCatalog.entries.count - 1) tunes")
    }

    @Test func offersTuningsOnlyForTheInstrumentsInTheSettingsRow() async throws {
        let root = TemporaryRoot()
        let model = CatalogModel(store: try await sampleStore(root))
        try await eventually { model.results != nil }
        let facets = try #require(model.results?.facets)
        #expect(facets.contains(.tuning("violin")) && facets.contains(.tuning("five_string_banjo")))
    }

    @Test func namesABanjoInFullOnceTheMusicianPlaysBothKinds() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let commands = Commands(store: store)
        try await commands.setInstruments(clerkUserID: store.userID, instruments: ["five_string_banjo"])
        let model = CatalogModel(store: store)
        func label() -> String? {
            model.results.map { CatalogFacet.tuning("five_string_banjo").label(played: $0.instruments) }
        }
        try await eventually { label() == "Banjo Tuning" }

        try await commands.setInstruments(
            clerkUserID: store.userID, instruments: ["five_string_banjo", "tenor_banjo"])
        try await eventually { label() == "5\u{2011}String Banjo Tuning" }
    }

    @Test func persistsFiltersInTheWebsShapeAndClearsHiddenFacets() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        // A filter on a guitar tuning the musician does not play, stored by another client.
        try await store.setMeta(
            .catalogFilters, to: JSONValue.object(["tuning:guitar": .string("DADGAD"), "genre": .string("Irish")]))
        let model = CatalogModel(store: store)
        try await eventually { model.results?.filters.facets[.genre] == "Irish" }
        #expect(model.results?.filters == CatalogFilters(facets: [.genre: "Irish"]))

        model.updateFilters { $0.status = "learning" }
        #expect(model.results?.filters.status == "learning")
        try await eventually { !model.isSavingFilters }
        let stored = CatalogFilters(stored: try await store.meta(.catalogFilters, as: JSONValue.self))
        #expect(stored == CatalogFilters(status: "learning", facets: [.genre: "Irish"]))
        #expect(model.filterError == nil)
        #expect(model.results?.visible.map(\.tune.title) == [])
    }

    @Test func keepsTheLastOfQuickFilterChanges() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        for _ in 0..<10 {
            model.updateFilters { $0.status = "learning" }
            model.updateFilters { $0.status = nil }
            try await eventually { !model.isSavingFilters }
            let stored = CatalogFilters(stored: try await store.meta(.catalogFilters, as: JSONValue.self))
            #expect(stored.status == nil)
            try await eventually { model.results?.filters.status == nil }
        }
    }

    @Test func resetsAMissingTuningForAnInstrumentNotPlayed() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        try await store.setMeta(
            .catalogFilters,
            to: CatalogFilters(status: "known", missing: .facet(.tuning("guitar"))).stored)
        let model = CatalogModel(store: store)
        try await eventually { model.results?.filters.status == "known" }
        #expect(model.results?.filters.missing == nil)
    }

    @Test func picksUpAFilterChangeFromElsewhere() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        try await store.setMeta(.catalogFilters, to: CatalogFilters(status: "known").stored)
        try await eventually { model.results?.filters.status == "known" }
    }

    @Test func worksOutTheCatalogWideValuesOnlyWhenTheCatalogChanges() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        let revision = model.catalogRevision
        for query in ["f", "fa", "far", "farewell", ""] {
            model.query = query
            _ = model.results
        }
        #expect(model.catalogRevision == revision)

        let entry = try #require(model.results?.visible.first)
        await model.setArchived(entry, archived: true)
        try await eventually { model.catalogRevision > revision }
        #expect(model.results?.archivedCount == 2)
    }

    @Test func worksOutTheResultsAgainWhenAnythingTheyReadChanges() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        // What the results read, filtered and sorted from scratch.
        func fresh() throws -> [String] {
            let results = try #require(model.results)
            return CatalogSearch.sorted(
                CatalogSearch.filter(results.entries, by: results.filters, query: model.query), by: model.sort,
                lastPlayed: [:]
            ).map(\.tune.id)
        }
        let all = try #require(model.results?.visible.map(\.tune.id))

        model.query = "farewell"
        #expect(model.results?.visible.map(\.tune.title) == ["Ashokan Farewell", "Elzic's Farewell"])
        model.query = " FAREW\u{C9}LL "
        #expect(model.results?.visible.map(\.tune.title) == ["Ashokan Farewell", "Elzic's Farewell"])
        #expect(model.results?.outcome == .create(title: "FAREW\u{C9}LL", another: false, hidden: nil))
        model.query = "ashokan farewell"
        #expect(model.results?.outcome.addTypedTitleLabel == "Add Another \"ashokan farewell\"")
        model.query = ""
        #expect(model.results?.visible.map(\.tune.id) == all)

        model.sort = CatalogSortChoice(sort: .title, descending: true)
        #expect(model.results?.visible.map(\.tune.id) == all.reversed())
        #expect(try model.results?.visible.map(\.tune.id) == fresh())
        model.sort = .default

        model.updateFilters { $0.status = "learning" }
        let learning = try #require(model.results?.visible)
        #expect(learning.isEmpty == false)
        #expect(learning.count < all.count)
        #expect(learning.allSatisfy { $0.userTune.status == "learning" })
        #expect(try learning.map(\.tune.id) == fresh())
        model.query = "a"
        #expect(try model.results?.visible.map(\.tune.id) == fresh())
        model.query = ""
        model.updateFilters { $0.status = nil }
        #expect(model.results?.visible.map(\.tune.id) == all)
        try await eventually { !model.isSavingFilters }

        let renamed = try {
            var tune = try #require(SampleCatalog.entries.first { $0.userTune.archivedAt == nil }).tune
            tune.title = "Zz Renamed"
            return tune
        }()
        try await store.write { writer in try writer.put(renamed, at: later(1, than: SampleCatalog.now)) }
        try await eventually { model.results?.visible.last?.tune.title == "Zz Renamed" }
        model.query = "zz ren"
        #expect(model.results?.visible.map(\.tune.id) == [renamed.id])
        model.query = ""

        model.sort = CatalogSortChoice(sort: .played, descending: true)
        try await store.write { writer in
            try writer.record(PlayEvent(context: "row", startedAt: later(60_000), listenedMs: 1, tuneID: renamed.id))
        }
        try await eventually { model.results?.visible.first?.tune.id == renamed.id }
    }

    @Test func announcesTheCountOnlyWhenItsWordingChanges() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        let shown = SampleCatalog.entries.count - 1
        // The first count is only remembered, so loading is quiet.
        #expect(model.countToAnnounce() == nil)
        #expect(model.countToAnnounce() == nil)

        // A write that changes a tune but not the count.
        let revision = model.catalogRevision
        let first = SampleCatalog.entries[0]
        try await store.write { writer in try writer.put(first.tune, at: later(1, than: SampleCatalog.now)) }
        try await eventually { model.catalogRevision > revision }
        #expect(model.countToAnnounce() == nil)

        await model.setArchived(CatalogEntry(tune: first.tune, userTune: first.userTune), archived: true)
        try await eventually { model.results?.countLabel == "\(shown - 1) tunes" }
        #expect(model.countToAnnounce() == "\(shown - 1) tunes")
        #expect(model.countToAnnounce() == nil)
    }

    @Test func choicesKeepAStaleFilterValue() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        try await store.setMeta(.catalogFilters, to: CatalogFilters(facets: [.genre: "Cajun"]).stored)
        let model = CatalogModel(store: store)
        try await eventually { model.results?.filters.facets[.genre] == "Cajun" }
        let genres = try #require(model.results?.choices(.genre))
        #expect(genres.last == "Cajun")
        #expect(genres.count(where: { $0 == "Old-time" }) == 1)
    }

    @Test func takingTheAddTypedTitleOrOpeningANewTuneClearsTheSearch() async throws {
        let root = TemporaryRoot()
        let model = CatalogModel(store: try await sampleStore(root))
        model.query = "Rove Riley"
        model.typedTitleAdded()
        #expect(model.query == "")
        model.query = "Rove"
        model.newTune()
        #expect(model.query == "")
    }

    @Test func archivesATuneAndReportsAFailure() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        let entry = try #require(model.results?.visible.first)
        await model.setArchived(entry, archived: true)
        try await eventually { model.results?.visible.contains(entry) == false }
        #expect(model.results?.archivedCount == 2)
        #expect(model.actionError == nil)

        let gone = CatalogEntry(tune: entry.tune, userTune: userTune("missing", entry.tune.id))
        await model.setArchived(gone, archived: true)
        #expect(model.actionError == CommandError.tuneNotFoundMessage)
    }

    /// Holds the store's writer, so every later write waits until `release` is signaled.
    private func holdWriter(of store: CrosstuneStore) async -> (release: DispatchSemaphore, held: Task<Void, any Error>)
    {
        let release = DispatchSemaphore(value: 0)
        let (writerIsBusy, busy) = AsyncStream.makeStream(of: Void.self)
        let held = Task {
            try await store.write { _ in
                busy.finish()
                release.wait()
            }
        }
        for await _ in writerIsBusy {}
        return (release, held)
    }

    @Test func archivingShowsBeforeTheStoreFinishesWriting() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        let entry = try #require(model.results?.visible.first)

        let writer = await holdWriter(of: store)
        let archiving = Task.immediate { await model.setArchived(entry, archived: true) }
        let shown = model.results
        writer.release.signal()
        try await writer.held.value
        await archiving.value
        #expect(shown?.visible.contains { $0.id == entry.id } == false)
        #expect(shown?.archivedCount == 2)
        #expect(model.actionError == nil)
    }

    @Test func aFailedArchivePutsTheRowBackAndSaysWhy() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        let before = try #require(model.results)
        let entry = try #require(before.visible.first)

        try await store.lockWrites()
        let archiving = Task.immediate { await model.setArchived(entry, archived: true) }
        #expect(model.results?.archivedCount == before.archivedCount + 1)
        await archiving.value
        try await eventually { model.results?.visible == before.visible }
        #expect(model.results?.archivedCount == before.archivedCount)
        #expect(model.actionError == failureMessage(CrosstuneStore.StoreError.writesLocked))
    }

    /// The last tap is what shows at every moment, and what the store holds in the end.
    @Test(arguments: [2, 9])
    func quickArchiveTapsEndOnTheLastOne(taps: Int) async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        let entry = try #require(model.results?.visible.first)
        func shown() -> CatalogEntry? { model.results?.entries.first { $0.id == entry.id } }

        let writer = await holdWriter(of: store)
        let writes = (1...taps).map { tap in
            Task.immediate { await model.setArchived(entry, archived: !tap.isMultiple(of: 2)) }
        }
        let archived = !taps.isMultiple(of: 2)
        #expect(shown()?.isArchived == archived)
        writer.release.signal()
        let finished = Task { for write in writes { await write.value } }
        var changedBack = false
        let readBack = try await poll {
            if shown()?.isArchived != archived { changedBack = true }
            let stored = try await store.read { try UserTune.fetchOne($0, key: entry.id) }
            return shown()?.userTune.updatedAt == stored?.updatedAt
                && stored?.updatedAt != entry.userTune.updatedAt && (stored?.archivedAt != nil) == archived
        }
        await finished.value
        try await writer.held.value
        let stored = try #require(try await store.read { try UserTune.fetchOne($0, key: entry.id) })
        #expect(readBack)
        #expect(!changedBack)
        #expect((stored.archivedAt != nil) == archived)
        #expect(shown()?.isArchived == archived)
    }

    /// A sync can save other rows while an archive waits its turn. The read that follows still
    /// holds the older row.
    @Test func anArchiveStillShowsWhenAnotherWriteLandsFirst() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        let entry = try #require(model.results?.visible.first)
        var other = try #require(model.results?.visible.last).tune
        other.title = "Zz Renamed"

        let (first, second) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        // Queued in this order ahead of the archive, which waits for the second.
        store.database.asyncWrite { [other] db in
            try other.update(db)
            first.wait()
        } completion: { _, _ in
        }
        store.database.asyncWrite { _ in
            second.wait()
        } completion: { _, _ in
        }
        let archiving = Task.immediate { await model.setArchived(entry, archived: true) }
        first.signal()
        let read = try await poll { model.results?.entries.contains { $0.tune.title == other.title } == true }
        let shown = model.results
        second.signal()
        await archiving.value
        #expect(read)
        #expect(shown?.visible.contains { $0.id == entry.id } == false)
        #expect(shown?.archivedCount == 2)
    }

    /// A pull can delete a tune a page before the musician's row for it. Archiving that row then
    /// saves but changes nothing the catalog reads, so no later read repairs a catalog that missed
    /// the delete.
    @Test func archivingATuneAPullDeletedStillTakesItOut() async throws {
        let root = TemporaryRoot()
        let store = try await sampleStore(root)
        // Enough tunes that working out the catalog is still under way when the row is archived.
        try await store.write { writer in
            for number in 0..<3000 {
                let tune = Tune(createdAt: noon, title: "Reel \(number)")
                try writer.put(tune)
                try writer.put(UserTune(createdAt: noon, tuneID: tune.id, status: "known"))
            }
        }
        let model = CatalogModel(store: store)
        try await eventually { model.results != nil }
        let entry = try #require(model.results?.visible.first)

        try await store.write { writer in try writer.tombstone(Tune.self, id: entry.tune.id) }
        for await entries in Observations({ @MainActor in model.entries.value })
        where entries?.contains(where: { $0.id == entry.id }) == false { break }
        // The model hears of the read at the same moment, and starts on it when this gives way.
        for _ in 0..<5 { await Task.yield() }
        await model.setArchived(entry, archived: true)
        #expect(model.actionError == nil)
        try await eventually { model.results?.entries.contains { $0.id == entry.id } == false }
    }

    @Test func aRowsDeleteAsksAboutItsTuneThenDeletesIt() async throws {
        let root = TemporaryRoot()
        let model = CatalogModel(store: try await sampleStore(root))
        try await eventually { model.results != nil }
        let entry = try #require(model.results?.visible.first)
        let question = try #require(await model.deleteQuestion(entry))
        #expect(question.id == entry.id)
        #expect(question.title == DeleteTuneMessage.title(for: entry.tune.title))

        #expect(await model.delete(question, deleteRecordings: false))
        try await eventually { model.results?.entries.contains { $0.tune.id == entry.tune.id } == false }
        #expect(model.actionError == nil)
    }
}

#if os(macOS)
    import AppKit
    import SwiftUI

    struct MacCatalogColumnTests {
        /// One chevron says both that the sort opens a menu and which way it runs, as Finder's
        /// column headers do.
        @Test func macSortShowsOneChevronForItsDirection() {
            let ascending = SortChoice<CatalogSort>(sort: .title, descending: false)
            #expect(SortText.macDirectionSymbol(ascending) != SortText.macDirectionSymbol(ascending.picking(.title)))
        }

        /// Whole tunings drop from the end, marked with an ellipsis, before the first one
        /// truncates.
        @Test func tuningsDropWholeBeforeTruncating() {
            #expect(
                MacTuneRow.tuningCandidates(["Violin: Cross A (AEAE)"]).map(\.label) == ["Violin: Cross A (AEAE)"])
            #expect(
                MacTuneRow.tuningCandidates(["A", "B", "C"]).map(\.label) == ["A · B · C", "A · B +1", "A +2"])
            #expect(MacTuneRow.tuningCandidates(["A", "B"]).last == .init(text: "A", more: 1))
            #expect(MacTuneRow.tuningCandidates([]).isEmpty)
        }

        /// The tunings and position read in secondary text at rest and on a selected row's fill.
        @Test(arguments: [ColorScheme.light, .dark])
        func rowDetailTextPassesContrast(scheme: ColorScheme) {
            let rest = Palette.hex(MacTuneRow.detailColor(emphasized: false), scheme)
            #expect(MacTuneRow.detailColor(emphasized: false) == .textSecondary)
            #expect(contrastRatio(rest, Palette.hex(.pageBackground, scheme)) >= 4.5)
            #expect(MacTuneRow.detailColor(emphasized: true) == .onAccentFill)
            #expect(MacTuneRow.detailColor(emphasized: true, rowSelected: true) == .onAccentFill)
        }

        /// The gray a selection takes in an inactive window or an unfocused list, over the
        /// column's page background.
        @MainActor private static func inactiveSelectionHex(
            _ scheme: ColorScheme, sourceLocation: SourceLocation = #_sourceLocation
        ) throws -> String {
            let name: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
            let appearance = try #require(NSAppearance(named: name), sourceLocation: sourceLocation)
            var resolved: NSColor?
            appearance.performAsCurrentDrawingAppearance {
                resolved = NSColor.unemphasizedSelectedContentBackgroundColor.usingColorSpace(.sRGB)
            }
            let fill = try #require(resolved, sourceLocation: sourceLocation)
            let rgb = KeyColor.RGB(red: fill.redComponent, green: fill.greenComponent, blue: fill.blueComponent)
            return blend(rgb.hex, over: Palette.hex(.pageBackground, scheme), opacity: fill.alphaComponent)
        }

        /// Secondary text on a selection that is not emphasized turns to the primary text color,
        /// which holds 4.5:1 on that gray where secondary text falls short.
        @MainActor @Test(arguments: [ColorScheme.light, .dark])
        func secondaryTextHoldsContrastOnAnInactiveSelection(scheme: ColorScheme) throws {
            let gray = try Self.inactiveSelectionHex(scheme)
            let token = SecondaryText.token(emphasized: false, rowSelected: true)
            #expect(token == .textPrimary)
            #expect(MacTuneRow.detailColor(emphasized: false, rowSelected: true) == token)
            #expect(contrastRatio(Palette.hex(token, scheme), gray) >= 4.5, "\(gray)")
            // A link line under the pointer on that gray keeps the selection's text color.
            #expect(MacHoverAccent.token(hovered: true, emphasized: false, rowSelected: true) == token)
            #expect(SecondaryText.token(emphasized: false, rowSelected: false) == .textSecondary)
            #expect(SecondaryText.token(emphasized: true, rowSelected: false) == .onAccentFill)
        }

        /// A media row's link lines follow the row's selection as its other secondary text does,
        /// and the pointer's accent shows only on a row that is not selected.
        @Test func linkLinesFollowTheRowsSelection() {
            #expect(MacHoverAccent.token(hovered: false, emphasized: false, rowSelected: false) == .textSecondary)
            #expect(MacHoverAccent.token(hovered: true, emphasized: false, rowSelected: false) == .accent)
            #expect(MacHoverAccent.token(hovered: false, emphasized: false, rowSelected: true) == .textPrimary)
            #expect(MacHoverAccent.token(hovered: false, emphasized: true, rowSelected: true) == .onAccentFill)
            #expect(MacHoverAccent.token(hovered: true, emphasized: true, rowSelected: true) == .onAccentFill)
        }

        /// A row draws selected for the selection while it lasts, else for the detail column's tune.
        @MainActor @Test func aRowKnowsItIsSelected() {
            var selection = TuneSelection()
            #expect(TuneSelection.rowIsSelected("a", selection: selection, detailTune: nil) == false)
            selection.enter(with: "a")
            #expect(TuneSelection.rowIsSelected("a", selection: selection, detailTune: nil))
            #expect(TuneSelection.rowIsSelected("b", selection: selection, detailTune: nil) == false)
        }
    }
#endif
