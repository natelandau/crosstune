import CoreGraphics
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneUI

struct TuneAttributesTests {
    // MARK: Row arrangement

    @Test func anAccessibilityTextSizeStacksEveryRow() {
        #expect(AttributeRowArrangement.arrangement(.beside, accessibilitySize: true) == .stacked)
        #expect(AttributeRowArrangement.arrangement(.beside, accessibilitySize: false) == .beside)
        #expect(AttributeRowArrangement.arrangement(.stacked, accessibilitySize: false) == .stacked)
    }

    // MARK: Property buttons

    private static let everyFieldSet = Tune(
        createdAt: noon, title: "Every", alternateTitles: ["Love Somebody"], composer: "Traditional",
        composerNames: ["Traditional"],
        genre: "Old-Time", tuneType: "Reel", key: "D", modes: ["major", "minor", "dorian", "mixolydian"],
        timeSignature: "2/4",
        partStructure: "AABB", isCrooked: true,
        tunings: [
            "violin": .object(["tuning": .string("GDAE")]),
            "five_string_banjo": .object(["tuning": .string("Double C"), "capo": .integer(2)]),
        ])

    private func tuneDetail(
        _ tune: Tune, learnedFrom: String? = nil, learnedOn: String? = nil,
        instruments: Set<String> = ["violin"]
    ) -> TuneDetail {
        TuneDetail(
            tune: tune,
            userTune: UserTune(
                createdAt: noon, tuneID: tune.id, status: "known", learnedFrom: learnedFrom,
                learnedFromNames: learnedFrom.map { [$0] } ?? [], learnedOn: learnedOn),
            instruments: instruments)
    }

    /// On a new tune: status, then type, time signature, and genre only where set, then one tuning
    /// per instrument played, dashed while empty, and per other instrument holding a tuning. Parts
    /// and crooked never show. Once the tune is no longer new, the empty ones are gone.
    @Test(
        arguments: [
            (
                "violin and banjo player, new tune", Tune(createdAt: noon, title: "New"),
                ["violin", "five_string_banjo"],
                [PropertyMenuKind.field(.status), .tuning("violin"), .tuning("five_string_banjo")],
                [PropertyMenuKind.tuning("violin"), .tuning("five_string_banjo")]
            ),
            (
                "violin and banjo player, every value set", everyFieldSet, ["violin", "five_string_banjo"],
                [
                    .field(.status), .field(.tuneType), .field(.timeSignature), .field(.genre), .tuning("violin"),
                    .tuning("five_string_banjo"),
                ], []
            ),
            (
                "no instrument played, type and parts set",
                Tune(createdAt: noon, title: "T", tuneType: "Reel", partStructure: "AABB", isCrooked: true), [],
                [.field(.status), .field(.tuneType)], []
            ),
            (
                "genre alone", Tune(createdAt: noon, title: "T", genre: "Irish"), [],
                [.field(.status), .field(.genre)], []
            ),
            (
                "a held tuning for an unplayed instrument",
                Tune(createdAt: noon, title: "T", tunings: ["mandolin": .object(["tuning": .string("GDAE")])]),
                ["violin"], [.field(.status), .tuning("violin"), .tuning("mandolin")], [.tuning("violin")]
            ),
        ] as [(String, Tune, Set<String>, [PropertyMenuKind], [PropertyMenuKind])])
    func thePropertyButtonsAreStatusTheSetFieldsAndATuningPerInstrument(
        _ name: String, _ tune: Tune, _ instruments: Set<String>, _ ids: [PropertyMenuKind], _ empty: [PropertyMenuKind]
    ) {
        let detail = tuneDetail(tune, instruments: instruments)
        let buttons = TunePropertyButtons.buttons(for: detail, offersEmptyTunings: true)
        #expect(buttons.map(\.id) == ids, "\(name)")
        #expect(buttons.filter(\.isEmpty).map(\.id) == empty, "\(name)")
        let later = TunePropertyButtons.buttons(for: detail, offersEmptyTunings: false)
        #expect(later.map(\.id) == ids.filter { !empty.contains($0) }, "\(name)")
    }

    private static let violin = Vocabulary.instrumentName("violin", played: ["violin", "five_string_banjo"])
    private static let banjo = Vocabulary.instrumentName(
        "five_string_banjo", played: ["violin", "five_string_banjo"])

    /// A set tuning button names its instrument unless it stands alone for the one instrument played.
    @Test(
        arguments: [
            ("one set tuning", ["violin"], ["violin": "GDAE"], [PropertyMenuKind.tuning("violin"): String?.none]),
            (
                "two set tunings", ["violin", "five_string_banjo"],
                ["violin": "GDAE", "five_string_banjo": "Double C"],
                [.tuning("violin"): violin, .tuning("five_string_banjo"): banjo]
            ),
            (
                "one set of two played", ["violin", "five_string_banjo"], ["violin": "GDAE"],
                [.tuning("violin"): violin]
            ),
            ("one set, not played", ["guitar"], ["violin": "GDAE"], [.tuning("violin"): violin]),
        ] as [(String, Set<String>, [String: String], [PropertyMenuKind: String?])])
    func aSetTuningNamesItsInstrumentUnlessItIsTheOnlyOnePlayed(
        _ name: String, _ instruments: Set<String>, _ tunings: [String: String], _ named: [PropertyMenuKind: String?]
    ) {
        let tune = Tune(
            createdAt: noon, title: "T", tunings: tunings.mapValues { .object(["tuning": .string($0)]) })
        let buttons = TunePropertyButtons.buttons(
            for: tuneDetail(tune, instruments: instruments), offersEmptyTunings: false)
        let shown = Dictionary(
            uniqueKeysWithValues: buttons.filter { named.keys.contains($0.id) }.map { ($0.id, $0.instrument) })
        #expect(shown == named, "\(name)")
    }

    /// A tuning button carries its capo after the tuning, as "Double C, capo 2".
    @Test(
        arguments: [
            (TuningValues(tuning: "Double C", capo: 2), "Double C, capo 2"),
            (TuningValues(tuning: "Double C"), "Double C"),
            (TuningValues(capo: 2), "Capo 2"),
            (TuningValues(), nil),
        ] as [(TuningValues, String?)])
    func aTuningButtonFoldsInTheCapo(_ entry: TuningValues, _ shown: String?) {
        var values = TuneFormValues()
        values.tunings["five_string_banjo"] = entry
        let tune = Tune(createdAt: noon, title: "T", tunings: values.tuningsMap(stored: [:]))
        let buttons = TunePropertyButtons.buttons(
            for: tuneDetail(tune, instruments: ["five_string_banjo"]), offersEmptyTunings: true)
        #expect(buttons.first { $0.id == .tuning("five_string_banjo") }?.value == shown)
    }

    // MARK: Details

    /// Details shows every field set and the violin's tuning, set or not, since the musician plays
    /// it, in the usual order.
    @Test(
        arguments: [
            (
                "key, type, composer, and learned from",
                Tune(
                    createdAt: noon, title: "T", composer: "Traditional", composerNames: ["Traditional"],
                    tuneType: "Reel", key: "D"),
                "Tommy Jarrell", false,
                [AttributeID.status, .tuneType, .key, .tuning("violin"), .composer, .learnedFrom]
            ),
            ("nothing", Tune(createdAt: noon, title: "T"), nil, false, [.status, .tuning("violin")]),
            (
                "alternate titles alone", Tune(createdAt: noon, title: "T", alternateTitles: ["Other"]), nil, false,
                [.status, .alternateTitles, .tuning("violin")]
            ),
            (
                "a B part mode", Tune(createdAt: noon, title: "T", key: "A", modes: ["major", "minor"]), nil, false,
                [.status, .key, .tuning("violin"), .partMode(1)]
            ),
            (
                "every field", everyFieldSet, "Tommy Jarrell", true,
                [
                    .status, .tuneType, .partStructure, .isCrooked, .key, .alternateTitles, .tuning("violin"),
                    .tuning("five_string_banjo"), .capo("five_string_banjo"), .timeSignature, .partMode(1),
                    .partMode(2), .partMode(3), .genre, .composer, .learnedFrom, .learnedOn,
                ]
            ),
        ] as [(String, Tune, String?, Bool, [AttributeID])])
    func detailsShowEveryFieldSetAndThePlayedTunings(
        _ name: String, _ tune: Tune, _ learnedFrom: String?, _ learned: Bool, _ ids: [AttributeID]
    ) {
        let detail = tuneDetail(tune, learnedFrom: learnedFrom, learnedOn: learned ? "2025-03-03" : nil)
        #expect(TuneDetails.rows(for: detail).map(\.id) == ids, "\(name)")
    }

    /// Composer and Learned From show their names as capsules and read as the names in order.
    @Test func nameListsShowTheirNames() throws {
        let tune = Tune(
            createdAt: noon, title: "T", composer: "Ed Reavy, Paddy Fahey", composerNames: ["Ed Reavy", "Paddy Fahey"])
        let rows = TuneDetails.rows(for: tuneDetail(tune, learnedFrom: "Kevin Burke"))
        let composer = try #require(rows.first { $0.id == .composer }).columnRow
        #expect(composer.names == ["Ed Reavy", "Paddy Fahey"])
        #expect(composer.accessibilityLabel(emptyText: "") == "Composer, Ed Reavy, Paddy Fahey")
        #expect(try #require(rows.first { $0.id == .learnedFrom }).columnRow.names == ["Kevin Burke"])
    }

    /// A stored text with no names, as from a build before the lists, shows no row.
    @Test func aNameListWithNoNamesIsEmpty() {
        let detail = tuneDetail(Tune(createdAt: noon, title: "T", composer: "Ed Reavy"))
        #expect(TuneDetails.rows(for: detail).map(\.id).contains(.composer) == false)
        #expect(TuneDetails.addableFields(for: detail).map(\.id).contains(.composer))
    }

    /// Add Detail… offers every empty field in the usual order but no tuning, whose row
    /// always shows, and no capo, which its tuning's menu sets. It is gone once every one is set.
    @Test(
        arguments: [
            (
                "a new tune", Tune(createdAt: noon, title: "New"), nil, ["violin", "five_string_banjo"],
                [
                    AttributeID.tuneType, .partStructure, .isCrooked, .key, .alternateTitles, .timeSignature, .genre,
                    .composer, .learnedFrom, .learnedOn,
                ]
            ),
            (
                "a tune with some set",
                Tune(
                    createdAt: noon, title: "T", alternateTitles: ["Other"], genre: "Old-Time", tuneType: "Reel",
                    key: "D", timeSignature: "2/4", partStructure: "AABB", isCrooked: true,
                    tunings: ["violin": .object(["tuning": .string("GDAE")])]), nil, ["violin"],
                [.composer, .learnedFrom, .learnedOn]
            ),
            ("every field set", everyFieldSet, "Tommy Jarrell", ["violin", "five_string_banjo"], []),
        ] as [(String, Tune, String?, Set<String>, [AttributeID])])
    func addDetailOffersEveryEmptyField(
        _ name: String, _ tune: Tune, _ learnedFrom: String?, _ instruments: Set<String>, _ ids: [AttributeID]
    ) {
        let detail = tuneDetail(
            tune, learnedFrom: learnedFrom, learnedOn: learnedFrom.map { _ in "2025-03-03" }, instruments: instruments)
        #expect(TuneDetails.addableFields(for: detail).map(\.id) == ids, "\(name)")
    }

    /// Part modes are stored in part order with no gaps, so Add Detail… offers only the next
    /// part's mode, and none until the tune has its own mode.
    @Test(
        arguments: [
            ([], []),
            (["major"], [AttributeID.partMode(1)]),
            (["major", "minor"], [.partMode(2)]),
            (["major", "minor", "dorian"], [.partMode(3)]),
            (["major", "minor", "dorian", "mixolydian"], []),
            // A mode this build does not know takes no part, as in the editor's form.
            (["major", "lydian", "minor"], [.partMode(2)]),
        ] as [([String], [AttributeID])])
    func addDetailOffersOnlyTheNextPartMode(_ modes: [String], _ offered: [AttributeID]) {
        let detail = tuneDetail(Tune(createdAt: noon, title: "T", key: "D", modes: modes))
        let partModes = TuneDetails.addableFields(for: detail).map(\.id).filter {
            if case .partMode = $0 { true } else { false }
        }
        #expect(partModes == offered)
    }

    /// Add Detail… shows while it offers a field, and stays while an editor it opened is open,
    /// even once that editor's save fills the last empty field.
    @Test(
        arguments: [
            ([AttributeID.genre], nil, true),
            ([], .key, true),
            ([.genre], .key, true),
            ([], nil, false),
        ] as [([AttributeID], AttributeID?, Bool)])
    func addDetailStaysWhileItsEditorIsOpen(_ addable: [AttributeID], _ adding: AttributeID?, _ shows: Bool) {
        let row = { (id: AttributeID) in AttributeRow(id: id, label: "", text: nil) }
        #expect(TuneDetails.showsAddDetail(addable: addable.map(row), adding: adding.map(row)) == shows)
    }

    @Test func theDetailsGroupHeadingsMatchTheWebClient() throws {
        try expectMatchesWeb(
            "web/src/features/tune/attributeCopy.ts",
            [
                ("DETAILS_SECTION", AttributeCopy.detailsGroup),
                ("LISTS_GROUP", AttributeCopy.listsGroup), ("ADD_DETAIL", TuneDetails.addDetail),
            ])
    }

    @Test func thePropertyMenuWordsMatchTheWebClient() throws {
        try expectMatchesWeb(
            "web/src/features/tune/attributeCopy.ts",
            [
                ("NONE_CHOICE", PropertyMenuCopy.none), ("OTHER_TUNING", PropertyMenuCopy.otherTuning),
                ("OTHER_TYPE", PropertyMenuCopy.otherType), ("OTHER_PARTS", PropertyMenuCopy.otherParts),
                ("OTHER_GENRE", PropertyMenuCopy.otherGenre), ("CAPO_MENU", PropertyMenuCopy.capo),
            ])
    }

    // MARK: Tune identity

    /// A swap of the detail column's tune must tear the buttons and rows down, so an open editor
    /// ends as `.unmounted` and saves to the tune it opened for, through that tune's own model.
    /// Neither shows without a window, so the source is read.
    @Test(arguments: ["Tune/TuneDetails.swift", "Tune/TunePropertyButtons.swift"])
    func theEditorsBelongToTheTuneTheyWriteTo(path: String) throws {
        let text = SourceScan.withoutComments(try SourceScan.text(at: SourceScan.url(of: path)))
        #expect(text.contains(".id(model.tuneID)"), "Key the editors to the model's tune")
        #expect(text.contains("write: model.write"), "Write through the tune's own model")
    }
}
