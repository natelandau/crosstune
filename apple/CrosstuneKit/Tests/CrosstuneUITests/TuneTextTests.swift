import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

struct KeyModeTextTests {
    @Test(arguments: [
        ("D", "major", "D", "D major"),
        ("D", "minor", "Dm", "D minor"),
        ("E", "dorian", "E dor", "E dorian"),
        ("A", "mixolydian", "A mix", "A mixolydian"),
        ("G", "modal", "G modal", "G modal"),
        ("G", "other", "G", "G"),
        ("G", "phrygian", "G", "G"),
        ("Bb", "major", "Bb", "B flat major"),
        ("F#", "minor", "F#m", "F sharp minor"),
    ])
    func abbreviatesTheModeForRowsAndSpellsItOutForScreenReaders(
        key: String, mode: String, shown: String, spoken: String
    ) throws {
        let text = try #require(KeyModeText(key: key, modes: [mode]))
        #expect(text.shown == shown)
        #expect(text.spoken == spoken)
    }

    /// A flat or sharp reads in words, with or without a mode, while the written name keeps the
    /// key as stored.
    @Test(arguments: [
        ("Bb", [String](), "Bb", "B flat"),
        ("F#", [], "F#", "F sharp"),
        ("Bb", ["dorian"], "Bb dorian", "B flat dorian"),
        ("D", ["major"], "D major", "D major"),
    ])
    func speaksAFlatOrSharpInWords(key: String, modes: [String], name: String, spoken: String) throws {
        let text = try #require(KeyModeText(key: key, modes: modes))
        #expect(text.name == name)
        #expect(text.spoken == spoken)
    }

    @Test func showsTheFirstModeOnly() throws {
        let text = try #require(KeyModeText(key: "A", modes: ["mixolydian", "dorian"]))
        #expect(text.shown == "A mix")
    }

    @Test func showsTheKeyAloneWithNoMode() throws {
        let text = try #require(KeyModeText(key: "A", modes: []))
        #expect(text.shown == "A")
        #expect(text.spoken == "A")
    }

    @Test func showsNoModeWithoutAKey() {
        #expect(KeyModeText(key: nil, modes: ["minor"]) == nil)
        #expect(KeyModeText(key: "  ", modes: ["minor"]) == nil)
    }
}

struct TuningTextTests {
    let tunings: JSONObject = [
        "violin": .object(["tuning": .string("Standard (GDAE)")]),
        "five_string_banjo": .object(["tuning": .string("Open G (gDGBD)"), "capo": .integer(2)]),
        "guitar": .object(["capo": .integer(3)]),
        "mandolin": .object(["tuning": .string("Cross A (AEAE)")]),
        "bouzouki": .string("a shape from a newer server"),
    ]

    @Test func leavesAStandardTuningUnsaidUnlessACapoIsSet() {
        #expect(TuningText.summary(tunings, instrument: "violin") == nil)
        #expect(TuningText.summary(tunings, instrument: "five_string_banjo") == "Open G (gDGBD), capo 2")
        #expect(TuningText.summary(tunings, instrument: "mandolin") == "Cross A (AEAE)")
    }

    @Test func rowShowsOnlyPlayedInstrumentsInVocabularyOrder() {
        #expect(TuningText.row(tunings, instruments: ["mandolin"]) == "Cross A (AEAE)")
        #expect(
            TuningText.row(tunings, instruments: ["mandolin", "five_string_banjo", "violin"])
                == "5\u{2011}String Banjo: Open G (gDGBD), capo 2 · Mandolin: Cross A (AEAE)")
        #expect(TuningText.row(tunings, instruments: ["violin"]) == nil)
        #expect(
            TuningText.rowParts(tunings, instruments: ["mandolin", "five_string_banjo", "violin"]).map(\.shown)
                == ["5\u{2011}String Banjo: Open G (gDGBD), capo 2", "Mandolin: Cross A (AEAE)"])
        #expect(TuningText.rowParts(tunings, instruments: []).isEmpty)
        #expect(TuningText.row(tunings, instruments: []) == nil)
    }

    @Test(
        arguments: [
            (["violin": "GDAD"], [:], ["violin"], ["GDAD"]),
            (
                ["violin": "Cross A (AEAE)", "five_string_banjo": "Open G (gDGBD)"], ["five_string_banjo": 2],
                ["violin", "five_string_banjo"],
                ["Violin: Cross A (AEAE)", "5\u{2011}String Banjo: Open G (gDGBD), capo 2"]
            ),
            (["violin": "Cross A (AEAE)"], [:], ["five_string_banjo"], []),
            (["violin": "Standard (GDAE)"], [:], ["violin"], ["Standard (GDAE)"]),
        ] as [([String: String], [String: Int64], Set<String>, [String])])
    func rowPartsCanKeepAStandardTuning(
        stored: [String: String], capos: [String: Int64], instruments: Set<String>, parts: [String]
    ) {
        let tunings = stored.reduce(into: JSONObject()) { map, entry in
            map = setTuning(map, instrument: entry.key, tuning: entry.value, capo: capos[entry.key])
        }
        #expect(TuningText.rowParts(tunings, instruments: instruments, withStandard: true).map(\.shown) == parts)
    }
}

struct TuneRowTextTests {
    private func text(
        key: String? = "E", modes: [String] = ["dorian"], status: String = "learning", archived: Bool = false,
        tunings: JSONObject = [:], instruments: Set<String> = []
    ) -> TuneRowText {
        let tune = Tune(title: "Elzic's Farewell", key: key, modes: modes, tunings: tunings)
        let userTune = UserTune(tuneID: tune.id, status: status, archivedAt: archived ? noon : nil)
        return TuneRowText(tune: tune, userTune: userTune, instruments: instruments)
    }

    @Test func speaksEachPartWithACommaBetween() {
        let row = text(
            archived: true, tunings: ["violin": .object(["tuning": .string("Cross A (AEAE)")])],
            instruments: ["violin"])
        #expect(row.accessibilityLabel() == "Elzic's Farewell, Key E dorian, Learning, Cross A (AEAE), Archived")
        #expect(row.accessibilityLabel(position: 3).hasPrefix("3, Elzic's Farewell, "))
    }

    @Test func leavesOutWhatIsUnset() {
        let row = text(key: nil, status: "known")
        #expect(row.key == nil)
        #expect(row.tunings == nil)
        #expect(row.isArchived == false)
        #expect(row.accessibilityLabel() == "Elzic's Farewell, Known")
    }

    @Test func rowSecondLineOnlyForTuningsCaposOrANote() {
        let tuning: JSONObject = ["violin": .object(["tuning": .string("Cross A (AEAE)")])]
        #expect(text().secondLine == nil)
        #expect(
            text(tunings: ["violin": .object(["tuning": .string("Standard (GDAE)")])], instruments: ["violin"])
                .secondLine == nil)
        #expect(text(tunings: tuning, instruments: ["violin"]).secondLine == "Cross A (AEAE)")
        #expect(text(archived: true).secondLine == nil)
        #expect(
            text(archived: true, tunings: tuning, instruments: ["violin"]).secondLine == "Cross A (AEAE)")
    }

    @Test func showsAnUnrecognizedStatusAsWantToLearn() {
        #expect(text(status: "mastered").status == "want_to_learn")
    }
}

struct EditedTextTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()
    let locale = Locale(identifier: "en_US")
    // 2026-09-25 08:00 in New York.
    let now = Date(timeIntervalSince1970: 1_790_337_600)

    private func label(hoursAgo: Double) -> String {
        let edited = Timestamp(now.addingTimeInterval(-hoursAgo * 3600))
        return EditedText.label(edited, now: now, calendar: calendar, locale: locale)
    }

    @Test func comparesLocalCalendarDays() {
        #expect(label(hoursAgo: 7) == EditedText.today)
        #expect(label(hoursAgo: 9) == EditedText.yesterday)
        #expect(label(hoursAgo: 33) == "Edited Sep 23")
    }

    @Test func addsTheYearOnlyWhenItIsNotTheCurrentOne() {
        #expect(label(hoursAgo: 24 * 400) == "Edited Aug 21, 2025")
    }

    @Test func readsAFutureEditAsToday() {
        #expect(label(hoursAgo: -30) == EditedText.today)
    }
}
