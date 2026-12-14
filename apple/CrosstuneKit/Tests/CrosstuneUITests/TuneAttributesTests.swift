import CoreGraphics
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneUI

struct TuneAttributesTests {
    // MARK: Row arrangement

    @Test func aWideColumnSetsEachValueBesideItsLabel() {
        let beside = PageStyle.attributesColumnBesideWidth
        #expect(AttributeRowArrangement.arrangement(forColumnWidth: PageStyle.attributesColumnWidth) == .stacked)
        #expect(AttributeRowArrangement.arrangement(forColumnWidth: beside - 1) == .stacked)
        #expect(AttributeRowArrangement.arrangement(forColumnWidth: beside) == .beside)
    }

    @Test func anAccessibilityTextSizeStacksEveryRow() {
        #expect(AttributeRowArrangement.arrangement(.beside, accessibilitySize: true) == .stacked)
        #expect(AttributeRowArrangement.arrangement(.beside, accessibilitySize: false) == .beside)
        #expect(AttributeRowArrangement.arrangement(.stacked, accessibilitySize: false) == .stacked)
    }

    // MARK: Pinning

    @Test func theColumnStaysPutUntilItsTopReachesThePin() {
        #expect(PinsWhileScrolling.offset(top: 50, minY: 120, containerHeight: 1000, attributesHeight: 400) == 0)
        #expect(PinsWhileScrolling.offset(top: 50, minY: 50, containerHeight: 1000, attributesHeight: 400) == 0)
    }

    @Test func thePinnedColumnFollowsTheScroll() {
        #expect(PinsWhileScrolling.offset(top: 50, minY: -100, containerHeight: 1000, attributesHeight: 400) == 150)
    }

    @Test func thePinnedColumnStopsAtTheColumnsEnd() {
        #expect(PinsWhileScrolling.offset(top: 50, minY: -900, containerHeight: 1000, attributesHeight: 400) == 600)
        #expect(PinsWhileScrolling.offset(top: 50, minY: -900, containerHeight: 300, attributesHeight: 400) == 0)
    }

    // MARK: Open editor

    private typealias Key = AttributesOpenState.Key

    @Test func onlyTheOpenedRowShowsItsEditor() {
        var state = AttributesOpenState()
        let status = Key(owner: "a", layout: .column, id: AttributeID.status)
        state.set(status, shown: true)
        #expect(state.isPresented(status))
        #expect(state.isPresented(Key(owner: "a", layout: .column, id: AttributeID.key)) == false)
        #expect(state.isPresented(Key(owner: "b", layout: .column, id: AttributeID.status)) == false)
        #expect(state.isPresented(Key(owner: "a", layout: .card, id: AttributeID.status)) == false)
    }

    @Test func anotherRowClosingLeavesTheOpenOneAlone() {
        var state = AttributesOpenState()
        let status = Key(owner: "a", layout: .column, id: AttributeID.status)
        state.set(status, shown: true)
        state.set(Key(owner: "a", layout: .column, id: AttributeID.key), shown: false)
        #expect(state.isPresented(status))
        state.set(status, shown: false)
        #expect(state.isPresented(status) == false)
    }

    @Test func anotherTuneOrLayoutClosesTheEditor() {
        let status = Key(owner: "a", layout: .column, id: AttributeID.status)
        var swapped = AttributesOpenState()
        swapped.set(status, shown: true)
        swapped.keep(owner: "b", layout: .column)
        swapped.keep(owner: "a", layout: .column)
        #expect(swapped.isPresented(status) == false, "a return to the tune never reopens it")

        var flipped = AttributesOpenState()
        flipped.set(status, shown: true)
        flipped.keep(owner: "a", layout: .card)
        flipped.keep(owner: "a", layout: .column)
        #expect(flipped.isPresented(status) == false)

        var same = AttributesOpenState()
        same.set(status, shown: true)
        same.keep(owner: "a", layout: .column)
        #expect(same.isPresented(status))
    }

    // MARK: Property buttons

    private static let everyFieldSet = Tune(
        createdAt: noon, title: "Every", alternateTitles: ["Love Somebody"], composer: "Traditional",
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
                createdAt: noon, tuneID: tune.id, status: "known", learnedFrom: learnedFrom, learnedOn: learnedOn),
            instruments: instruments)
    }

    /// Status, then type, time signature, and genre only where set, then one tuning per instrument
    /// played, dashed while empty, and per other instrument holding a tuning. Parts and crooked
    /// never show.
    @Test(
        arguments: [
            (
                "violin and banjo player, new tune", Tune(createdAt: noon, title: "New"),
                ["violin", "five_string_banjo"],
                [PropertyMenuKind.status, .tuning("violin"), .tuning("five_string_banjo")],
                [PropertyMenuKind.tuning("violin"), .tuning("five_string_banjo")]
            ),
            (
                "violin and banjo player, every value set", everyFieldSet, ["violin", "five_string_banjo"],
                [.status, .tuneType, .timeSignature, .genre, .tuning("violin"), .tuning("five_string_banjo")], []
            ),
            (
                "no instrument played, type and parts set",
                Tune(createdAt: noon, title: "T", tuneType: "Reel", partStructure: "AABB", isCrooked: true), [],
                [.status, .tuneType], []
            ),
            (
                "genre alone", Tune(createdAt: noon, title: "T", genre: "Irish"), [], [.status, .genre], []
            ),
            (
                "a held tuning for an unplayed instrument",
                Tune(createdAt: noon, title: "T", tunings: ["mandolin": .object(["tuning": .string("GDAE")])]),
                ["violin"], [.status, .tuning("violin"), .tuning("mandolin")], [.tuning("violin")]
            ),
        ] as [(String, Tune, Set<String>, [PropertyMenuKind], [PropertyMenuKind])])
    func thePropertyButtonsAreStatusTheSetFieldsAndATuningPerInstrument(
        _ name: String, _ tune: Tune, _ instruments: Set<String>, _ ids: [PropertyMenuKind], _ empty: [PropertyMenuKind]
    ) {
        let buttons = TunePropertyButtons.buttons(for: tuneDetail(tune, instruments: instruments))
        #expect(buttons.map(\.id) == ids, "\(name)")
        #expect(buttons.filter(\.isEmpty).map(\.id) == empty, "\(name)")
    }

    private static let violin = Vocabulary.instrumentLabel("violin")
    private static let banjo = Vocabulary.instrumentLabel("five_string_banjo")

    /// A set tuning button names its instrument only beside another tuning button, set or empty.
    @Test(
        arguments: [
            ("one set tuning", ["violin"], ["violin": "GDAE"], [PropertyMenuKind.tuning("violin"): String?.none]),
            (
                "two set tunings", ["violin", "five_string_banjo"],
                ["violin": "GDAE", "five_string_banjo": "Double C"],
                [.tuning("violin"): violin, .tuning("five_string_banjo"): banjo]
            ),
            (
                "one set, one empty", ["violin", "five_string_banjo"], ["violin": "GDAE"],
                [.tuning("violin"): violin, .tuning("five_string_banjo"): nil]
            ),
        ] as [(String, Set<String>, [String: String], [PropertyMenuKind: String?])])
    func aSetTuningNamesItsInstrumentBesideAnotherTuning(
        _ name: String, _ instruments: Set<String>, _ tunings: [String: String], _ named: [PropertyMenuKind: String?]
    ) {
        let tune = Tune(
            createdAt: noon, title: "T", tunings: tunings.mapValues { .object(["tuning": .string($0)]) })
        let buttons = TunePropertyButtons.buttons(for: tuneDetail(tune, instruments: instruments))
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
        let buttons = TunePropertyButtons.buttons(for: tuneDetail(tune, instruments: ["five_string_banjo"]))
        #expect(buttons.first { $0.id == .tuning("five_string_banjo") }?.value == shown)
    }

    // MARK: Details

    /// Details shows every field set, in the usual order, the button values among them.
    @Test(
        arguments: [
            (
                "key, type, composer, and learned from",
                Tune(createdAt: noon, title: "T", composer: "Traditional", tuneType: "Reel", key: "D"),
                "Tommy Jarrell", false, [AttributeID.status, .tuneType, .key, .composer, .learnedFrom]
            ),
            ("nothing", Tune(createdAt: noon, title: "T"), nil, false, [.status]),
            (
                "alternate titles alone", Tune(createdAt: noon, title: "T", alternateTitles: ["Other"]), nil, false,
                [.status, .alternateTitles]
            ),
            (
                "a B part mode", Tune(createdAt: noon, title: "T", key: "A", modes: ["major", "minor"]), nil, false,
                [.status, .key, .partMode(1)]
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
    func detailsShowEveryFieldSet(
        _ name: String, _ tune: Tune, _ learnedFrom: String?, _ learned: Bool, _ ids: [AttributeID]
    ) {
        let detail = tuneDetail(tune, learnedFrom: learnedFrom, learnedOn: learned ? "2025-03-03" : nil)
        #expect(TuneDetails.rows(for: detail).map(\.id) == ids, "\(name)")
    }

    /// Add Detail… offers every empty field in the usual order, a tuning for each instrument
    /// played that has none but never a lone capo, and is gone once every one is set.
    @Test(
        arguments: [
            (
                "a new tune", Tune(createdAt: noon, title: "New"), nil, ["violin", "five_string_banjo"],
                [
                    AttributeID.tuneType, .partStructure, .isCrooked, .key, .alternateTitles, .tuning("violin"),
                    .tuning("five_string_banjo"), .timeSignature, .genre, .composer, .learnedFrom, .learnedOn,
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
