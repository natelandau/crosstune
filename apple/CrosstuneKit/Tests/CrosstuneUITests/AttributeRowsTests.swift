import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

struct AttributeRowsTests {
    private func detail(
        _ tune: Tune = Tune(createdAt: noon, title: "Test"), status: String = "learning",
        learnedFrom: String? = nil, learnedOn: String? = nil, instruments: Set<String> = ["violin"]
    ) -> TuneDetail {
        TuneDetail(
            tune: tune,
            userTune: UserTune(
                createdAt: noon, tuneID: tune.id, status: status, learnedFrom: learnedFrom, learnedOn: learnedOn),
            instruments: instruments)
    }

    private func row(_ id: AttributeID, in detail: TuneDetail) -> AttributeRow? {
        AttributeRows.rows(detail, locale: Locale(identifier: "en_US")).first { $0.id == id }
    }

    @Test func ordersEveryFacet() {
        let rows = AttributeRows.rows(detail(Tune(createdAt: noon, title: "T", key: "D", modes: ["major"])))
        #expect(
            rows.map(\.id) == [
                .status, .tuneType, .partStructure, .isCrooked, .key, .alternateTitles, .tuning("violin"),
                .timeSignature, .partMode(1), .genre, .composer, .learnedFrom, .learnedOn,
            ])
        #expect(rows.first { $0.id == .status }?.text == "Learning")
    }

    @Test func offersNoNextPartOnceUnknownModesFillThePlaces() {
        let ids = { (modes: [String]) in
            AttributeRows.rows(detail(Tune(createdAt: noon, title: "T", modes: modes))).map(\.id)
        }
        #expect(ids(["major", "lydian", "lydian"]).contains(.partMode(1)))
        #expect(ids(["major", "lydian", "lydian", "lydian"]).contains(.partMode(1)) == false)
    }

    @Test func readsAnUnrecognizedStatusAsWantToLearn() {
        #expect(row(.status, in: detail(status: "mastered"))?.text == "Unknown")
    }

    /// Crooked and the key are empty until set; the key reads with its first mode's full name, and
    /// a first mode with no key still shows.
    @Test(
        arguments: [
            (Tune(createdAt: noon, title: "T", isCrooked: true), AttributeID.isCrooked, "Crooked"),
            (Tune(createdAt: noon, title: "T"), .isCrooked, nil),
            (Tune(createdAt: noon, title: "T", key: "E", modes: ["dorian", "minor"]), .key, "E dorian"),
            (Tune(createdAt: noon, title: "T", key: "G"), .key, "G"),
            (Tune(createdAt: noon, title: "T"), .key, nil),
            (Tune(createdAt: noon, title: "T", modes: ["dorian", "minor"]), .key, "dorian"),
        ] as [(Tune, AttributeID, String?)])
    func writesCrookedAndTheKey(_ tune: Tune, _ id: AttributeID, _ text: String?) {
        #expect(row(id, in: detail(tune))?.text == text)
    }

    /// The key row shows the key as stored and reads a flat in words.
    @Test func readsAFlatKeyInWords() throws {
        let key = try #require(row(.key, in: detail(Tune(createdAt: noon, title: "T", key: "Bb", modes: ["major"]))))
        #expect(key.text == "Bb major")
        #expect(key.columnRow.accessibilityLabel(emptyText: "") == "Key, B flat major")
    }

    /// A tuning and its capo are rows of their own: the capo row only on an instrument that takes
    /// a capo or holds one, its value the fret.
    @Test(
        arguments: [
            ("violin", ["tuning": JSONValue.string("Cross A (AEAE)")], "Cross A (AEAE)", nil, false),
            ("violin", ["capo": .integer(2)], nil, "2", true),
            (
                "five_string_banjo", ["tuning": .string("Open G (gDGBD)"), "capo": .integer(2)], "Open G (gDGBD)", "2",
                true
            ),
            ("five_string_banjo", ["tuning": .string("Open G (gDGBD)")], "Open G (gDGBD)", nil, true),
        ] as [(String, JSONObject, String?, String?, Bool)])
    func writesTheTuningAndCapoAsTheirOwnRows(
        _ instrument: String, _ entry: JSONObject, _ tuning: String?, _ capo: String?, _ hasCapoRow: Bool
    ) {
        let tuned = detail(
            Tune(createdAt: noon, title: "T", tunings: [instrument: .object(entry)]), instruments: [instrument])
        #expect(row(.tuning(instrument), in: tuned)?.text == tuning)
        #expect(row(.capo(instrument), in: tuned)?.text == capo)
        #expect((row(.capo(instrument), in: tuned) != nil) == hasCapoRow)
    }

    @Test func hasNoRowForAnUnplayedInstrumentWithNoValue() {
        #expect(AttributeRows.rows(detail()).map(\.id).contains(.tuning("mandolin")) == false)
    }

    @Test func addsATuningRowForAnUnplayedInstrumentThatHoldsAValue() {
        let tune = Tune(
            createdAt: noon, title: "T",
            tunings: ["five_string_banjo": .object(["tuning": .string("gDGBD")])])
        #expect(AttributeRows.rows(detail(tune)).map(\.id).contains(.tuning("five_string_banjo")))
    }

    @Test func leavesAnUnsetAttributeNil() {
        #expect(row(.genre, in: detail())?.text == nil)
        #expect(row(.alternateTitles, in: detail())?.text == nil)
        #expect(row(.learnedFrom, in: detail())?.text == nil)
        #expect(row(.learnedOn, in: detail())?.text == nil)
    }

    @Test func joinsAlternateTitles() {
        let tune = Tune(createdAt: noon, title: "T", alternateTitles: ["A", "B"])
        #expect(row(.alternateTitles, in: detail(tune))?.text == "A, B")
    }

    @Test func formatsTheLearnedOnDate() {
        #expect(row(.learnedOn, in: detail(learnedOn: "2024-03-05"))?.text == "Mar 5, 2024")
    }

    @Test func wordsTheDayAdded() {
        let locale = Locale(identifier: "en_US")
        let date = Date(timeIntervalSince1970: 1_709_640_000)
        #expect(AttributeCopy.addedOn(date, locale: locale, timeZone: .gmt) == "Date added: Mar 5, 2024")
    }

    @Test func labelsAndWritesAHeldValueForAnUnplayedInstrument() {
        let tune = Tune(
            createdAt: noon, title: "T",
            tunings: ["five_string_banjo": .object(["tuning": .string("gDGBD")])])
        let banjo = row(.tuning("five_string_banjo"), in: detail(tune))
        #expect(banjo?.label == "5\u{2011}String Banjo Tuning")
        #expect(banjo?.text == "gDGBD")
    }

    /// Both rows show, and only the banjo the musician plays takes the short name.
    @Test func namesTheTwoBanjosApart() {
        let held: JSONValue = .object(["tuning": .string("gDGBD")])
        let shown = detail(
            Tune(createdAt: noon, title: "T", tunings: ["five_string_banjo": held, "tenor_banjo": held]),
            instruments: ["five_string_banjo"])
        #expect(row(.tuning("five_string_banjo"), in: shown)?.label == "Banjo Tuning")
        #expect(row(.tuning("tenor_banjo"), in: shown)?.label == "Tenor Banjo Tuning")
    }

    @Test func showsAnUnparsableLearnedOnAsStored() {
        #expect(row(.learnedOn, in: detail(learnedOn: "last spring"))?.text == "last spring")
    }
}
