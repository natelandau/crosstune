import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

extension AttributeEdit {
    /// The write of the first save after the editor opens.
    func patch(_ value: Value) -> AttributePatch { patch(value, from: session.stored) }
}

/// What each attribute's editor opens on, what its choices do to the open editor, and what a saved
/// value writes.
extension AttributeEditorTests {
    private func detail(
        _ tune: Tune = Tune(createdAt: noon, title: "Test"), learnedOn: String? = nil, learnedFrom: [String] = []
    ) -> TuneDetail {
        TuneDetail(
            tune: tune,
            userTune: UserTune(
                createdAt: noon, tuneID: tune.id, status: "learning", learnedFromNames: learnedFrom,
                learnedOn: learnedOn))
    }

    /// The form's values for `detail` once `patch` has run, as a write applies it.
    private func applying(_ patch: AttributePatch, to detail: TuneDetail) -> TuneFormValues {
        var values = TuneFormValues(tune: detail.tune, userTune: detail.userTune)
        patch(&values)
        return values
    }

    @Test func aKeyPickSavesAndKeepsTheEditorOpenForTheModes() {
        let tune = detail(Tune(createdAt: noon, title: "T", key: "G", modes: ["dorian"]))
        let edit = AttributeEdit.key(tune)
        #expect(edit.session.stored == KeyModes(key: "G", modes: ["dorian"]))

        let choice = KeyModes.choosing(key: "D", in: edit.session.stored)
        #expect(choice == .stay(KeyModes(key: "D", modes: ["dorian"])))
        guard case .stay(let next) = choice else { return }
        let saved = applying(edit.patch(next), to: tune)
        #expect(saved.key == "D")
        #expect(saved.modes == ["dorian"])
    }

    @Test func pressingTheChosenKeyClearsIt() {
        let tune = detail(Tune(createdAt: noon, title: "T", key: "D", modes: ["major"]))
        let edit = AttributeEdit.key(tune)
        let pressed = KeyChooser.pressing("D", chosen: edit.session.stored.key)
        guard case .stay(let next) = KeyModes.choosing(key: pressed, in: edit.session.stored) else {
            Issue.record("A key press keeps the editor open")
            return
        }
        #expect(applying(edit.patch(next), to: tune).key == "")
        #expect(applying(edit.patch(next), to: tune).modes == ["major"])
    }

    @Test func aModeChangeSavesAndAnEmptyRowWaits() {
        let stored = KeyModes(key: "A", modes: ["dorian"])
        #expect(
            KeyModes.choosing(modes: ["mixolydian"], in: stored) == .stay(KeyModes(key: "A", modes: ["mixolydian"])))
        #expect(
            KeyModes.choosing(modes: ["dorian", ""], in: stored) == .draft(KeyModes(key: "A", modes: ["dorian", ""])))
    }

    /// A part mode's editor sets that part's mode, adds the next part's, or takes one away, the
    /// later parts' modes moving up so none leaves a gap.
    @Test(
        arguments: [
            (["major", "minor"], 1, "dorian", ["major", "dorian"]),
            (["major"], 1, "minor", ["major", "minor"]),
            (["major", "minor", "dorian"], 1, "", ["major", "dorian"]),
            (["major", "minor", "dorian", "mixolydian"], 1, "", ["major", "dorian", "mixolydian"]),
        ] as [([String], Int, String, [String])])
    func aPartModeEditSetsAddsOrRemovesThatPart(modes: [String], part: Int, picked: String, saved: [String]) {
        let tune = detail(Tune(createdAt: noon, title: "T", key: "A", modes: modes))
        let edit = AttributeEdit.partMode(part, tune)
        #expect(edit.session.stored == (modes.indices.contains(part) ? modes[part] : ""))
        #expect(applying(edit.patch(picked), to: tune).modes == saved)
    }

    @Test func anEmptyModeRowLeftOpenSavesNothingOnClose() {
        var session = AttributeEdit.key(detail(Tune(createdAt: noon, title: "T", key: "A", modes: ["dorian"]))).session
        session.draft.modes = ["dorian", ""]
        #expect(session.end(.dismissed) == nil)
    }

    @Test func aFrettedInstrumentTakesACapoAndTheViolinDoesNot() {
        #expect(TuningRows.takesCapo("guitar"))
        #expect(TuningRows.takesCapo("five_string_banjo"))
        #expect(TuningRows.takesCapo("mandolin"))
        #expect(TuningRows.takesCapo("violin") == false)
    }

    @Test func aTuningPickStaysOpenForTheCapoOnlyWhereThereIsOne() {
        let draft = TuningValues(tuning: "", capo: 2)
        #expect(
            AttributeEdit.choosing("Open G", instrument: "guitar", in: draft)
                == .stay(TuningValues(tuning: "Open G", capo: 2)))
        #expect(
            AttributeEdit.choosing("AEAE", instrument: "violin", in: TuningValues())
                == .close(TuningValues(tuning: "AEAE")))
    }

    @Test func aTuningSaveWritesOnlyItsInstrument() {
        let tune = detail(
            Tune(createdAt: noon, title: "T", tunings: ["guitar": .object(["tuning": .string("DADGAD")])]))
        let edit = AttributeEdit.tuning("violin", tune)
        #expect(edit.session.stored == TuningValues())
        let saved = applying(edit.patch(TuningValues(tuning: "AEAE")), to: tune)
        #expect(saved.tuning("violin") == TuningValues(tuning: "AEAE"))
        #expect(saved.tuning("guitar") == TuningValues(tuning: "DADGAD"))
    }

    /// A calendar in a zone ten hours behind UTC, where late evening is already tomorrow in UTC.
    private static func honolulu(_ identifier: Calendar.Identifier = .gregorian) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = TimeZone(secondsFromGMT: -10 * 3600)!
        return calendar
    }

    @Test func pickingALearnedOnDaySavesItAsACalendarDayAndCloses() throws {
        let tune = detail(learnedOn: "2024-03-05")
        let calendar = Self.honolulu()
        let picked = try #require(calendar.date(from: DateComponents(year: 2025, month: 7, day: 9, hour: 23)))

        let day = CalendarDay.day(picked, calendar: calendar)

        #expect(day == "2025-07-09")
        #expect(applying(AttributeEdit.learnedOn(tune).patch(day), to: tune).learnedOn == "2025-07-09")
    }

    @Test func clearDateEmptiesASetLearnedOn() {
        let tune = detail(learnedOn: "2024-03-05")
        var session = AttributeEdit.learnedOn(tune).session
        // Clear Date closes the editor with empty text.
        let cleared = ""
        var saved: String?
        session.end(.picked, picked: cleared) { saved = $0 }
        #expect(saved == "")
        #expect(applying(AttributeEdit.learnedOn(tune).patch(cleared), to: tune).learnedOn == "")
    }

    enum FormRowResult: Equatable {
        case set(String)
        case cleared
        case unchanged
    }

    /// A form row's pick or Clear Date, through the editor's session to the row's owner. A row
    /// for days that differ (nil) still clears; an empty row cleared again changes nothing.
    @Test(
        arguments: [
            ("2024-03-05", true, FormRowResult.set("2025-07-09")),
            (nil, true, .set("2025-07-09")),
            ("2024-03-05", false, .cleared),
            (nil, false, .cleared),
            ("", false, .unchanged),
        ] as [(String?, Bool, FormRowResult)])
    func aFormRowPickOrClearReachesTheRow(stored: String?, picks: Bool, expected: FormRowResult) throws {
        let calendar = Self.honolulu()
        let picked = try #require(calendar.date(from: DateComponents(year: 2025, month: 7, day: 9, hour: 23)))
        // A pick closes the editor with the day's stored text, Clear Date with empty text.
        let value = picks ? CalendarDay.day(picked, calendar: calendar) : ""
        var session = AttributeEditSession(stored: stored)
        var result = FormRowResult.unchanged
        session.end(.picked, picked: value) { saved in
            DateValueRow.commit(saved, onSet: { result = .set($0) }, onClear: { result = .cleared })
        }
        #expect(result == expected)
    }

    /// At 23:30 in a zone ten hours behind UTC, UTC has already reached tomorrow. Today is still
    /// the latest day the calendar offers, and tomorrow is past it.
    @Test func theLatestPickableDayIsTodayInTheDevicesZone() throws {
        let calendar = Self.honolulu()
        let now = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 23, minute: 30)))

        let latest = DateCalendar.latest(at: now, calendar: calendar)

        #expect(CalendarDay.day(latest, calendar: calendar) == "2026-12-14")
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14)))
        let tomorrow = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15)))
        #expect((...latest).contains(today))
        #expect((...latest).contains(tomorrow) == false)
    }

    /// A tap on a day is a pick. A move to another month, which carries the day over or holds it
    /// at the month's last day or at today, is a browse and stores nothing. Days are read in the
    /// calendar the picker pages by. Today is 2026-12-14.
    @Test(
        arguments: [
            (Calendar.Identifier.gregorian, [2026, 11, 14], [2026, 11, 3], true),
            (.gregorian, [2026, 11, 14], [2026, 10, 3], true),
            (.gregorian, [2026, 11, 3], [2026, 12, 14], true),
            (.gregorian, [2026, 11, 14], [2026, 10, 14], false),
            (.gregorian, [2026, 10, 31], [2026, 9, 30], false),
            (.gregorian, [2026, 11, 20], [2026, 12, 14], false),
            (.gregorian, [2026, 11, 14], [2026, 11, 14], false),
            (.islamicUmmAlQura, [1448, 5, 10], [1448, 4, 10], false),
            (.islamicUmmAlQura, [1448, 5, 10], [1448, 4, 3], true),
        ])
    func onlyATapOnADayCountsAsAPick(
        identifier: Calendar.Identifier, from: [Int], to: [Int], isPick: Bool
    ) throws {
        let calendar = Self.honolulu(identifier)
        let gregorian = Self.honolulu()
        let shown = try #require(calendar.date(from: DateComponents(year: from[0], month: from[1], day: from[2])))
        let new = try #require(calendar.date(from: DateComponents(year: to[0], month: to[1], day: to[2])))
        let now = try #require(gregorian.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 9)))
        let latest = DateCalendar.latest(at: now, calendar: gregorian)

        let change = DateCalendar.change(from: shown, to: new, latest: latest, calendar: calendar)

        #expect(change == (isPick ? .pick(new) : .browse))
    }

    @Test func thePartsWriteLeavesCrooked() {
        let tune = detail(Tune(createdAt: noon, title: "T", partStructure: "AABB", isCrooked: true))
        #expect(applying(AttributeEdit.partStructure(tune).patch("AB"), to: tune).isCrooked)
    }

    @Test func eachTextAttributeOpensOnItsStoredValueAndWritesItsOwnField() {
        let tune = detail(
            Tune(
                createdAt: noon, title: "T", alternateTitles: ["One", "Two"], genre: "Irish", tuneType: "Reel",
                partStructure: "AABB"))
        let edits: [(AttributeEdit<String>, String, KeyPath<TuneFormValues, String>)] = [
            (.tuneType(tune), "Reel", \.tuneType), (.genre(tune), "Irish", \.genre),
            (.partStructure(tune), "AABB", \.partStructure), (.alternateTitles(tune), "One, Two", \.alternateTitles),
            (.timeSignature(tune), "", \.timeSignature),
            (.learnedOn(tune), "", \.learnedOn),
        ]
        for (edit, stored, field) in edits {
            #expect(edit.session.stored == stored)
            #expect(applying(edit.patch("x"), to: tune)[keyPath: field] == "x")
        }
    }

    @MainActor @Test func eachNameListOpensOnItsStoredNamesAndWritesItsOwnField() {
        let tune = detail(
            Tune(createdAt: noon, title: "T", composer: "Ed Reavy", composerNames: ["Ed Reavy"]),
            learnedFrom: ["Kevin Burke", "Bruce Molsky"])
        let edits: [(AttributeEdit<[String]>, [String], KeyPath<TuneFormValues, [String]>)] = [
            (.composer(tune, editor: NameListEditorModel()), ["Ed Reavy"], \.composerNames),
            (.learnedFrom(tune, editor: NameListEditorModel()), ["Kevin Burke", "Bruce Molsky"], \.learnedFromNames),
        ]
        for (edit, stored, field) in edits {
            #expect(edit.session.stored == stored)
            #expect(
                applying(edit.patch(stored + ["Paddy Fahey"]), to: tune)[keyPath: field] == stored + ["Paddy Fahey"])
        }
    }

    @MainActor @Test func aNameListAddsTheNameStillTypedOnSaveAndDropsItOnEscape() {
        let tune = detail(Tune(createdAt: noon, title: "T", composer: "Ed Reavy", composerNames: ["Ed Reavy"]))
        let editor = NameListEditorModel()
        var saved = AttributeEdit.composer(tune, editor: editor).session
        editor.setText("Paddy Fahey", names: &saved.draft)
        var committed: [[String]] = []
        saved.end(.dismissed) { committed.append($0) }
        #expect(committed == [["Ed Reavy", "Paddy Fahey"]])
        #expect(editor.text.isEmpty)

        var escaped = AttributeEdit.learnedFrom(tune, editor: editor).session
        editor.setText("Kevin Burke", names: &escaped.draft)
        escaped.end(.escaped) { committed.append($0) }
        #expect(committed.count == 1)
        #expect(editor.text.isEmpty)
    }

    @Test func aMacSuggestionPickReadsApartFromTyping() {
        #expect(SuggestionField.edit(SuggestionField.pickToken + "Reel", kept: false) == .pick("Reel"))
        #expect(SuggestionField.edit("Reel", kept: false) == .set("Reel"))
    }

    /// A capo instrument's tuning pick saves while the editor stays open. Changing the draft back
    /// to the value it opened on still saves on close, since the tune now holds the pick.
    @Test func revertingATuningAfterAStayOpenSaveStillSaves() {
        let tune = detail(
            Tune(createdAt: noon, title: "T", tunings: ["guitar": .object(["tuning": .string("DADGAD")])]))
        var session = AttributeEdit.tuning("guitar", tune).session
        #expect(session.save(TuningValues(tuning: "Open G")) == TuningValues(tuning: "Open G"))
        session.draft = TuningValues(tuning: "DADGAD")
        #expect(session.end(.dismissed) == TuningValues(tuning: "DADGAD"))
    }

    @Test func aStayOpenSaveOfTheStoredValueSavesNothing() {
        var session = AttributeEdit.key(detail(Tune(createdAt: noon, title: "T", key: "A"))).session
        #expect(session.save(KeyModes(key: "A", modes: [""])) == nil)
        #expect(session.save(KeyModes(key: "D", modes: [])) == KeyModes(key: "D", modes: []))
        // Closing on what the last key press saved writes nothing more.
        #expect(session.end(.dismissed) == nil)
    }

    @Test func aStayOpenSaveAfterTheEndSavesNothing() {
        var session = AttributeEditSession.text("Reel")
        _ = session.end(.done)
        #expect(session.save("Jig") == nil)
    }
}

struct KeyModesUnknownModeTests {
    @Test func theKeyEditorOffersNoPartOnceUnknownModesFillThePlaces() {
        func rows(_ modes: [String]) -> TuneFormValues {
            let stored = Tune(createdAt: noon, title: "T", key: "D", modes: modes)
            return KeyModes(
                TuneFormValues(tune: stored, userTune: UserTune(createdAt: noon, tuneID: stored.id, status: "learning"))
            ).rows
        }
        #expect(rows(["major", "lydian", "lydian"]).canAddModeRow)
        #expect(rows(["major", "lydian", "lydian", "lydian"]).canAddModeRow == false)
    }
}
