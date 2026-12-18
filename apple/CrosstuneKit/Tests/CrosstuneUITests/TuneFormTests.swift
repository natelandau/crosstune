import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import GRDB
import SwiftUI
import Testing

@testable import CrosstuneUI

private func tune(
    _ title: String, id: String = UUID().uuidString, key: String? = nil, modes: [String] = [],
    composer: String? = nil, genre: String? = nil, type: String? = nil, timeSignature: String? = nil,
    alternateTitles: [String] = [], lyrics: String? = nil, tunings: JSONObject = [:], deleted: Bool = false
) -> Tune {
    Tune(
        id: id, createdAt: noon, deletedAt: deleted ? noon : nil, title: title, alternateTitles: alternateTitles,
        composer: composer, genre: genre, tuneType: type, key: key, modes: modes, timeSignature: timeSignature,
        lyrics: lyrics, tunings: tunings)
}

private func userTune(_ tuneID: String, status: String = "want_to_learn", notes: String? = nil) -> UserTune {
    UserTune(createdAt: noon, tuneID: tuneID, status: status, notes: notes)
}

private func entry(_ tuning: String? = nil, capo: Int64? = nil) -> JSONValue {
    var object: JSONObject = [:]
    if let tuning { object["tuning"] = .string(tuning) }
    if let capo { object["capo"] = .integer(capo) }
    return .object(object)
}

struct TuneFormValuesTests {
    @Test func startsANewTuneAsWantToLearnIn44() {
        let values = TuneFormValues()
        #expect(values.status == "want_to_learn")
        #expect(values.timeSignature == "4/4")
        #expect(values.title == "")
    }

    @Test func roundTripsATuneAndTrimsSplitsAndNilsBlanksOnTheWayOut() {
        let stored = tune("Soldier's Joy", key: "D", modes: ["major"], alternateTitles: ["Joy"])
        var values = TuneFormValues(tune: stored, userTune: userTune(stored.id, status: "known", notes: "  "))
        #expect(values.title == "Soldier's Joy")
        #expect(values.key == "D")
        #expect(values.alternateTitles == "Joy")
        #expect(values.modes == ["major"])
        #expect(values.status == "known")
        values.alternateTitles = " Joy , Soldier ,"
        values.genre = "  "
        #expect(values.tuneInput.alternateTitles == ["Joy", "Soldier"])
        #expect(values.tuneInput.genre == nil)
        #expect(values.userTuneInput.notes == nil)
    }

    @Test func keepsNoMoreAlternateTitlesThanATuneHolds() {
        let count = Vocabulary.Limits.Tune.alternateTitlesCount
        let names = (0..<(count + 3)).map { "Title \($0)" }
        let stored = tune("Soldier's Joy")
        var values = TuneFormValues(tune: stored, userTune: userTune(stored.id))
        values.alternateTitles = names.joined(separator: ", ")
        #expect(values.tuneInput.alternateTitles == Array(names.prefix(count)))
    }

    @Test func fallsBackWhenAStoredModeTimeSignatureOrStatusIsUnknown() {
        let stored = tune("Odd", modes: ["lydian"], timeSignature: "7/8")
        let values = TuneFormValues(tune: stored, userTune: userTune(stored.id, status: "bogus"))
        #expect(values.modes == [])
        #expect(values.timeSignature == "")
        #expect(values.status == "want_to_learn")
        #expect(values.tuneInput.timeSignature == "7/8")
        #expect(values.tuneInput.modes == ["lydian"])
    }

    @Test func savesPartModesInOrderWithNoGaps() {
        var values = TuneFormValues()
        values.modes = ["", "dorian", ""]
        #expect(values.tuneInput.modes == ["dorian"])
    }

    @Test func keepsEveryPartModeAndKeepsOneThisBuildDoesNotKnowInPlace() {
        let stored = tune("Cooley's", modes: ["major", "lydian", "dorian"])
        let values = TuneFormValues(tune: stored, userTune: userTune(stored.id))
        #expect(values.modes == ["major", "dorian"])
        #expect(values.tuneInput.modes == ["major", "lydian", "dorian"])
    }

    @Test func carriesTheNameListsAndLyricsThroughAndNilsBlankLyrics() {
        var stored = tune("Lucy Farr", composer: "Ed Reavy, Paddy Fahey", lyrics: "Did you ever go to meeting")
        stored.composerNames = ["Ed Reavy", "Paddy Fahey"]
        var held = userTune(stored.id)
        held.learnedFromNames = ["Kevin Burke"]
        var values = TuneFormValues(tune: stored, userTune: held)
        #expect(values.composerNames == ["Ed Reavy", "Paddy Fahey"])
        #expect(values.learnedFromNames == ["Kevin Burke"])
        #expect(values.tuneInput.composerNames == ["Ed Reavy", "Paddy Fahey"])
        #expect(values.userTuneInput.learnedFromNames == ["Kevin Burke"])
        #expect(values.tuneInput.lyrics == "Did you ever go to meeting")
        values.composerNames = []
        values.lyrics = "  \n\n  "
        #expect(values.tuneInput.composerNames == [])
        #expect(values.tuneInput.lyrics == nil)
    }

    @Test func reportsANameListChangeAsItsField() {
        var stored = tune("Lucy Farr", composer: "Ed Reavy")
        stored.composerNames = ["Ed Reavy"]
        let opened = TuneFormValues(tune: stored, userTune: userTune(stored.id))
        var values = opened
        values.composerNames = ["Ed Reavy", "Paddy Fahey"]
        values.learnedFromNames = ["Kevin Burke"]
        #expect(values.changedFields(from: opened, storedTunings: [:]) == [.composer, .learnedFrom])
        values = opened
        values.composerNames = ["ed reavy"]
        #expect(values.changedFields(from: opened, storedTunings: [:]) == [.composer], "a new spelling is a change")
    }

    @Test func showsOneEmptyModeRowForATuneWithNoMode() {
        #expect(TuneFormValues().modeRows == [""])
    }

    @Test func setsOnePartAndKeepsTheOthers() {
        var values = TuneFormValues()
        values.modes = ["major", "minor"]
        values.setMode("dorian", part: 1)
        #expect(values.modes == ["major", "dorian"])
    }

    @Test func setsTheFirstPartOfATuneWithNoMode() {
        var values = TuneFormValues()
        values.setMode("dorian", part: 0)
        #expect(values.modes == ["dorian"])
    }

    @Test func emptiesAPartSetToAModeThisBuildDoesNotKnow() {
        var values = TuneFormValues()
        values.modes = ["major", "minor"]
        values.setMode("lydian", part: 0)
        #expect(values.modes == ["", "minor"])
    }

    @Test func addsAPartRowOnlyOnceTheLastHoldsAModeAndUpToTheLimit() {
        var values = TuneFormValues()
        #expect(values.canAddModeRow == false)
        values.setMode("major", part: 0)
        #expect(values.canAddModeRow)
        values.addModeRow()
        #expect(values.modeRows == ["major", ""])
        #expect(values.canAddModeRow == false)
        values.modes = ["major", "minor", "dorian", "major"]
        #expect(values.canAddModeRow == false)
    }

    @Test func storedModesThisBuildDoesNotKnowTakePartPlaces() {
        let fits = TuneFormValues(
            tune: tune("A", modes: ["major", "lydian", "lydian"]), userTune: userTune("t"))
        #expect(fits.modes == ["major"])
        #expect(fits.canAddModeRow)
        let full = TuneFormValues(
            tune: tune("A", modes: ["major", "lydian", "lydian", "lydian"]), userTune: userTune("t"))
        #expect(full.canAddModeRow == false)
    }

    @Test(
        arguments: [
            (["lydian", "major", "dorian"], "minor", ["lydian", "minor", "dorian"]),
            (["major", "lydian"], "dorian", ["dorian", "lydian"]),
            (["lydian"], "dorian", ["lydian", "dorian"]),
        ] as [([String], String, [String])])
    func aSaveKeepsStoredModesThisBuildDoesNotKnowInPlace(stored: [String], picked: String, saved: [String]) {
        let opened = TuneFormValues(tune: tune("A", modes: stored), userTune: userTune("t"))
        var values = opened
        values.setPartMode(picked, part: 0)
        guard case .value(let written) = values.patches(from: opened, storedTunings: [:]).tune.modes else {
            Issue.record("A changed mode writes the modes")
            return
        }
        #expect(written == saved)
    }

    @Test func removesAPartRowAndKeepsTheRest() {
        var values = TuneFormValues()
        values.modes = ["major", "minor", "dorian"]
        values.removeModeRow(at: 1)
        #expect(values.modes == ["major", "dorian"])
        values.removeModeRow(at: 0)
        values.removeModeRow(at: 0)
        #expect(values.modeRows == [""])
    }

    @Test func readsEachTuningAndCapoAndWritesBackACompactMap() {
        let stored: JSONObject = [
            "hardanger": entry("x"),
            "guitar": entry("DADGAD", capo: 2),
            "bouzouki": entry(capo: 3),
        ]
        let row = tune("Sally Ann", tunings: stored)
        var values = TuneFormValues(tune: row, userTune: userTune(row.id))
        #expect(values.tuning("guitar") == TuningValues(tuning: "DADGAD", capo: 2))
        #expect(values.tuning("bouzouki") == TuningValues(tuning: "", capo: 3))
        #expect(values.tuning("violin") == TuningValues())
        values.tunings["violin"] = TuningValues(tuning: " Cross A (AEAE) ")
        values.tunings["guitar"] = TuningValues()
        #expect(
            values.tuningsMap(stored: stored) == [
                "hardanger": entry("x"), "bouzouki": entry(capo: 3), "violin": entry("Cross A (AEAE)"),
            ])
    }

    @Test func keepsAnUntouchedTuningEntryExactlyAsStored() {
        let stored: JSONObject = [
            "guitar": .object(["tuning": .string("DADGAD"), "capo": .integer(2), "strings": .integer(6)]),
            "violin": entry("AEAE", capo: 1),
        ]
        let row = tune("Sally Ann", tunings: stored)
        let values = TuneFormValues(tune: row, userTune: userTune(row.id))
        #expect(values.tuningsMap(stored: stored) == stored)
    }

    @Test func keepsTheCapoWhenAStoredTuningIsCleared() {
        let stored: JSONObject = ["guitar": entry("DADGAD", capo: 2)]
        let row = tune("Sally Ann", tunings: stored)
        var values = TuneFormValues(tune: row, userTune: userTune(row.id))
        values.tunings["guitar"]?.tuning = ""
        #expect(values.tuningsMap(stored: stored) == ["guitar": entry(capo: 2)])
    }

    @Test func writesOnlyTheInstrumentsTheFormTouchedForANewTune() {
        var values = TuneFormValues()
        values.tunings["guitar"] = TuningValues(capo: 2)
        #expect(values.tuneInput.tunings == ["guitar": entry(capo: 2)])
    }

    @Test func patchesOnlyTheFieldsTheMusicianChanged() {
        let stored = tune("Angeline", key: "D", modes: ["major"], genre: " Old-time ", timeSignature: "7/8")
        let opened = TuneFormValues(tune: stored, userTune: userTune(stored.id, notes: "slow"))
        var values = opened
        values.key = ""
        values.status = "known"
        values.title = " Angeline "
        let (tunePatch, userPatch) = values.patches(from: opened, storedTunings: stored.tunings)
        #expect(tunePatch.key.resolved(from: "x") == nil)
        #expect(tunePatch.title.isKeep)
        #expect(tunePatch.genre.isKeep)
        #expect(tunePatch.timeSignature.isKeep)
        #expect(tunePatch.modes.isKeep)
        #expect(tunePatch.tunings.isKeep)
        #expect(userPatch.status.resolved(from: "") == "known")
        #expect(userPatch.notes.isKeep)
    }

    @Test func patchesNothingForAnUntouchedForm() {
        let stored = tune("Angeline", tunings: ["hardanger": entry("x")])
        let opened = TuneFormValues(tune: stored, userTune: userTune(stored.id))
        let (tunePatch, userPatch) = opened.patches(from: opened, storedTunings: stored.tunings)
        #expect(tunePatch.isEmpty)
        #expect(userPatch.isEmpty)
    }
}

struct TypeTimeSignatureTests {
    @Test func keepsAnEditedTunesStoredTimeSignature() {
        var values = TuneFormValues()
        values.setType("Jig")
        #expect(values.timeSignature == "4/4")
    }

    @Test func fillsAnEditedTunesEmptyTimeSignature() {
        var values = TuneFormValues()
        values.timeSignature = ""
        values.setType("Slide")
        #expect(values.timeSignature == "12/8")
    }

    @Test func leavesTheTimeSignatureForATypeWithoutOne() {
        var values = TuneFormValues()
        values.timeSignature = ""
        values.setType("Air")
        #expect(values.timeSignature == "")
    }

    @Test(arguments: [
        ("Reel", "4/4"), ("HORNPIPE", "4/4"), ("Barndance", "4/4"), ("Highland", "4/4"), ("Strathspey", "4/4"),
        ("Breakdown", "4/4"), ("Rag", "4/4"), ("jig", "6/8"), ("slip JIG", "9/8"), ("Hop jig", "9/8"),
        ("Slide", "12/8"), ("Single jig", "12/8"), ("Polka", "2/4"), ("March", "2/4"), ("Waltz", "3/4"),
        ("Mazurka", "3/4"),
    ])
    func readsEachTypesOwnTimeSignature(type: String, expected: String) {
        #expect(TuneSuggestions.timeSignature(for: type) == expected)
    }

    @Test func hasNoTimeSignatureForATypeWrittenInSeveral() {
        #expect(TuneSuggestions.timeSignature(for: "Set dance") == nil)
        #expect(TuneSuggestions.timeSignature(for: "Air") == nil)
    }
}

struct TuneSuggestionsTests {
    @Test func putsAGenresOwnTypesFirstThenTheRestAlphabetically() {
        let types = TuneSuggestions.types(genre: "Irish", tunes: [])
        #expect(Array(types.prefix(3)) == ["Reel", "Jig", "Slip jig"])
        #expect(types.firstIndex(of: "Breakdown")! > types.firstIndex(of: "Waltz")!)
        #expect(Set(types).count == types.count)
    }

    @Test func matchesTheGenreIgnoringCase() {
        #expect(TuneSuggestions.types(genre: "irish", tunes: []).first == "Reel")
    }

    @Test func ordersByTheCatalogsOwnUseWhenTheTuneHasNoGenre() {
        let tunes = [tune("a", type: "Polka"), tune("b", type: "polka"), tune("c", type: "Rag")]
        #expect(Array(TuneSuggestions.types(genre: "", tunes: tunes).prefix(2)) == ["Polka", "Rag"])
    }

    @Test func spellsAKnownTypeTheCanonicalWayOnce() {
        let types = TuneSuggestions.types(genre: "", tunes: [tune("a", type: "polka")])
        #expect(types.first == "Polka")
        #expect(types.count(where: { $0 == "Polka" }) == 1)
        #expect(types.contains("polka") == false)
    }

    @Test func keepsACustomTypeTheCatalogUses() {
        #expect(TuneSuggestions.types(genre: "", tunes: [tune("a", type: "Fling")]).contains("Fling"))
    }

}

struct TuneFormControlTests {
    /// A Details row of names reads its label and every name, or Not Set with none.
    @Test(arguments: [
        (["Ed Reavy", "Paddy Fahey"], "Composer, Ed Reavy, Paddy Fahey"),
        ([], "Composer, Not Set"),
    ])
    func aNamesRowReadsItsNamesOrNotSet(names: [String], expected: String) {
        #expect(NameListFormRow.accessibilityLabel(TuneFieldLabels.composer, names: names) == expected)
    }

    @Test func showsTheQuickKeysAndAChosenKeyTheyLack() {
        #expect(KeyChooser.shown(chosen: "") == Vocabulary.quickKeys)
        #expect(KeyChooser.shown(chosen: "D") == Vocabulary.quickKeys)
        #expect(KeyChooser.shown(chosen: "F#") == Vocabulary.quickKeys + ["F#"])
        #expect(KeyChooser.shown(chosen: "C/G") == Vocabulary.quickKeys + ["C/G"])
    }

    @Test func offersEveryOtherKeyUnderMoreKeysInOrder() {
        #expect(KeyChooser.more(chosen: "") == ["A#", "Ab", "C#", "D#", "Db", "F#", "G#", "Gb"])
        #expect(KeyChooser.more(chosen: "F#").contains("F#") == false)
    }

    @Test func clearsTheKeyWhenTheChosenPillIsPressed() {
        #expect(KeyChooser.pressing("D", chosen: "D") == "")
        #expect(KeyChooser.pressing("A", chosen: "D") == "A")
    }

    @Test func keepsAValueTheSuggestionsLackAsItsOwnChoice() {
        #expect(SuggestionPicker.choices(["Reel"], value: "Fling") == ["Reel", "Fling"])
        #expect(SuggestionPicker.choices(["Reel"], value: "Reel") == ["Reel"])
        #expect(SuggestionPicker.choices(["Reel"], value: "") == ["Reel"])
    }

    @Test func offersEverySuggestionForAnEmptyField() {
        #expect(SuggestionField.matches(["Reel", "Jig"], typed: "") == ["Reel", "Jig"])
    }

    @Test func narrowsSuggestionsToThoseHoldingTheTypedText() {
        let types = ["Reel", "Jig", "Slip jig", "Hornpipe"]
        #expect(SuggestionField.matches(types, typed: "jig") == ["Jig", "Slip jig"])
        #expect(SuggestionField.matches(["Cajun", "Cape Breton"], typed: "cajún") == ["Cajun"])
        #expect(SuggestionField.matches(types, typed: "Waltz").isEmpty)
    }

    @Test func neverSuggestsTheValueAlreadyTyped() {
        #expect(SuggestionField.matches(["Jig", "Slip jig"], typed: "Jig") == ["Slip jig"])
    }

    @Test func takesTypedTextAsTheValueWithNoPick() {
        #expect(SuggestionField.edit("Fling", kept: false) == .set("Fling"))
        #expect(SuggestionField.edit("Fling", kept: true) == .set("Fling"))
    }

    @Test func emptiesAFieldWhoseTextIsDeleted() {
        #expect(SuggestionField.edit("", kept: false) == .set(""))
    }

    @Test func leavesAKeptFieldAloneUntilTypedIntoAndKeepsOnItsChoice() {
        #expect(SuggestionField.edit("", kept: true) == nil)
        #expect(SuggestionField.edit(SuggestionField.keepToken, kept: false) == .keep)
    }

    @Test(arguments: ["Pacific/Kiritimati", "Pacific/Pago_Pago", "UTC"])
    func storesACalendarDayAndReadsItBackUnchanged(zone: String) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        let date = try #require(CalendarDay.date("2024-03-04", calendar: calendar))
        #expect(CalendarDay.day(date, calendar: calendar) == "2024-03-04")
    }

    @Test func readsNoDayFromTextThatIsNotACalendarDay() {
        #expect(CalendarDay.date("2024-02-30") == nil)
        #expect(CalendarDay.date("March 4") == nil)
        #expect(CalendarDay.date("") == nil)
    }

    @Test func namesTuningAndCapoRowsInFull() {
        #expect(TuneFieldLabels.tuning("five_string_banjo") == "5\u{2011}String Banjo Tuning")
        #expect(TuneFieldLabels.capo("guitar") == "Guitar Capo")
    }
}

@MainActor
@Suite struct TuneFormModelTests {
    private func seed(
        _ store: CrosstuneStore, instruments: [String] = ["violin"], tunes: [Tune] = [],
        newTuneGenre: String? = nil, newTuneStatus: String = UserSettings.defaultNewTuneStatus
    ) async throws {
        try await store.write { writer in
            try writer.put(
                UserSettings(
                    id: settingsID(clerkUserID: store.userID), createdAt: noon, audioQuality: "standard",
                    instruments: instruments, newTuneGenre: newTuneGenre, newTuneStatus: newTuneStatus), at: noon)
            for tune in tunes {
                try writer.put(tune, at: noon)
                try writer.put(userTune(tune.id), at: noon)
            }
        }
    }

    @Test func editsATuneWithItsOwnGenreAndStatusNotTheNewTuneSettings() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let bare = tune("Bare")
        let learning = userTune(bare.id, status: "learning")
        try await seed(store, newTuneGenre: "Old-time", newTuneStatus: "known")
        try await store.write { writer in
            try writer.put(bare, at: noon)
            try writer.put(learning, at: noon)
        }
        let model = TuneFormModel(store: store, target: .edit(tuneID: bare.id, userTuneID: learning.id))
        await model.load()

        #expect(model.values.genre == "")
        #expect(model.values.status == "learning")
    }

    private func editing(_ store: CrosstuneStore, _ tuneID: String, focus: TuneFormFocus? = nil) async throws
        -> TuneFormModel
    {
        let userTuneID = try #require(
            try await store.read { db in try UserTune.filter(UserTune.CodingKeys.tuneID == tuneID).fetchOne(db) }
        ).id
        let model = TuneFormModel(store: store, target: .edit(tuneID: tuneID, userTuneID: userTuneID, focus: focus))
        await model.load()
        return model
    }

    @Test func opensOnNoFieldUnlessAskedForLyrics() {
        #expect(TuneFormTarget.edit(tuneID: "t", userTuneID: "u").focus == nil)
        #expect(TuneFormTarget.edit(tuneID: "t", userTuneID: "u", focus: .lyrics).focus == .lyrics)
        #expect(
            TuneFormTarget.edit(tuneID: "t", userTuneID: "u", focus: .lyrics)
                != TuneFormTarget.edit(tuneID: "t", userTuneID: "u"))
    }

    @Test func carriesTheLyricsFocusToTheModel() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let stored = tune("Angeline")
        try await seed(store, tunes: [stored])
        #expect(try await editing(store, stored.id, focus: .lyrics).target.focus == .lyrics)
        #expect(try await editing(store, stored.id).target.focus == nil)
    }

    @Test func holdsAnUntouchedTuneAsUneditedAndRefusesToSaveItWithoutATitle() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let stored = tune("Angeline")
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)

        #expect(model.isEdited == false)
        #expect(model.canSave)
        model.setTitle(" ")
        #expect(model.canSave == false)
        #expect(await model.save() == nil)
        #expect(model.validation == TuneFormModel.titleRequired)
        model.setTitle("Angeline the Baker")
        #expect(model.validation == nil)
        #expect(model.isEdited)
        #expect(model.canSave)
    }

    @Test func confirmDisablesOnlyWithoutATitle() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let stored = tune("Angeline")
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)

        #expect(model.hasTitle)
        model.setTitle(" ")
        #expect(model.hasTitle == false)
        model.setTitle("Angeline the Baker")
        #expect(model.hasTitle)
    }

    @Test func savesAnEditOnceAndNeverCreatesATune() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let stored = tune("Angeline", type: "Reel")
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)
        model.values.key = "D"
        model.values.status = "learning"
        model.setType("Jig")

        #expect(await model.save() == stored.id)
        #expect(await model.save() == nil)
        #expect(model.canSave == false)

        let saved = try await store.read { db in
            (try Tune.fetchAll(db), try UserTune.fetchAll(db))
        }
        #expect(saved.0.map(\.id) == [stored.id])
        #expect(saved.0.first?.key == "D")
        #expect(saved.0.first?.tuneType == "Jig")
        #expect(saved.1.map(\.status) == ["learning"])
    }

    @Test func savesTwoComposersTheSecondStillTypedAtSave() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let stored = tune("Lucy Farr")
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)
        model.composerEditor.setText("Ed Reavy", names: &model.values.composerNames)
        model.composerEditor.submit(names: &model.values.composerNames)
        model.composerEditor.setText("Paddy Fahey", names: &model.values.composerNames)
        model.learnedFromEditor.setText("Kevin Burke", names: &model.values.learnedFromNames)

        #expect(await model.save() == stored.id)

        let tune = try #require(try await store.read { db in try Tune.fetchOne(db, key: stored.id) })
        #expect(tune.composerNames == ["Ed Reavy", "Paddy Fahey"])
        #expect(tune.composer == "Ed Reavy, Paddy Fahey")
        let saved = try #require(
            try await store.read { db in try UserTune.filter(UserTune.CodingKeys.tuneID == stored.id).fetchOne(db) })
        #expect(saved.learnedFromNames == ["Kevin Burke"])
        #expect(model.composerEditor.text.isEmpty)
    }

    /// A name added in a row's editor that is still open is saved, whichever runs first: the
    /// form's Save or the editor's close.
    @Test func savesANameAddedInAnEditorStillOpen() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let stored = tune("Lucy Farr")
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)
        let names = Binding {
            model.values.composerNames
        } set: {
            model.values.composerNames = $0
        }
        let opening = OpenNameEditor(names: names, editor: model.composerEditor)
        opening.editor.setText("Ed Reavy", names: &opening.draft.wrappedValue)
        opening.editor.submit(names: &opening.draft.wrappedValue)
        opening.editor.setText("Paddy Fahey", names: &opening.draft.wrappedValue)

        #expect(await model.save() == stored.id)

        let tune = try #require(try await store.read { db in try Tune.fetchOne(db, key: stored.id) })
        #expect(tune.composerNames == ["Ed Reavy", "Paddy Fahey"])
    }

    /// A save that fails with the editor still open keeps the name it added from typed text when
    /// the editor closes after, so a retry saves it.
    @Test func aFailedSaveKeepsTheTypedNameWhenTheEditorCloses() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let stored = tune("Lucy Farr")
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)
        let names = Binding {
            model.values.composerNames
        } set: {
            model.values.composerNames = $0
        }
        let opening = OpenNameEditor(names: names, editor: model.composerEditor)
        opening.editor.setText("Ed Reavy", names: &opening.draft.wrappedValue)
        opening.editor.submit(names: &opening.draft.wrappedValue)
        opening.editor.setText("Paddy Fahey", names: &opening.draft.wrappedValue)
        try store.close()

        #expect(await model.save() == nil)
        _ = opening.end(.dismissed)

        #expect(model.values.composerNames == ["Ed Reavy", "Paddy Fahey"])
    }

    /// Escape in a row's editor puts back the names it opened on.
    @Test func escapePutsBackTheNamesTheEditorOpenedOn() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        var unsaved = tune("Lucy Farr")
        unsaved.composerNames = ["Ed Reavy"]
        let stored = unsaved
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)
        let names = Binding {
            model.values.composerNames
        } set: {
            model.values.composerNames = $0
        }
        let opening = OpenNameEditor(names: names, editor: model.composerEditor)
        opening.editor.setText("Paddy Fahey", names: &opening.draft.wrappedValue)
        opening.editor.submit(names: &opening.draft.wrappedValue)
        #expect(model.values.composerNames == ["Ed Reavy", "Paddy Fahey"])

        #expect(opening.end(.escaped) == nil)
        #expect(model.values.composerNames == ["Ed Reavy"])
        #expect(model.isEdited == false)
    }

    @Test func changeEverywhereRenamesTheOtherListsUnsavedEdit() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        var unsaved = tune("Lucy Farr")
        unsaved.composerNames = ["Ed Reavy"]
        let stored = unsaved
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)
        model.values.learnedFromNames = ["Ed Reavy", "Kevin Burke"]

        let rename = NameRename(from: "Ed Reavy", to: "Edward Reavy")
        _ = try await Commands(store: store).renameName(rename.from, to: rename.to)
        model.values.composerNames = rename.applied(to: model.values.composerNames)
        await model.renamedEverywhere(rename)
        #expect(await model.save() == stored.id)

        let saved = try #require(
            try await store.read { db in try UserTune.filter(UserTune.CodingKeys.tuneID == stored.id).fetchOne(db) })
        #expect(saved.learnedFromNames == ["Edward Reavy", "Kevin Burke"])
    }

    /// Composer offers Traditional; Learned From does not.
    @Test func onlyComposerSuggestsTraditional() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let stored = tune("Lucy Farr")
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)
        #expect(model.composerEditor.suggestions(excluding: []).names == [TuneSuggestions.traditional])
        #expect(model.learnedFromEditor.suggestions(excluding: []).isEmpty)
    }

    @Test func changeEverywhereRefreshesBothEditorsSuggestions() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        var unsaved = tune("Lucy Farr")
        unsaved.composerNames = ["Ed Reavy"]
        let stored = unsaved
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)
        await model.learnedFromEditor.loadIndex(from: store)
        #expect(model.learnedFromEditor.index.map(\.name) == ["Ed Reavy"])

        let rename = NameRename(from: "Ed Reavy", to: "Edward Reavy")
        _ = try await Commands(store: store).renameName(rename.from, to: rename.to)
        await model.renamedEverywhere(rename)

        #expect(model.learnedFromEditor.index.map(\.name) == ["Edward Reavy"])
        #expect(model.composerEditor.index.map(\.name) == ["Edward Reavy"])
    }

    @Test func aNameTypedButNotAddedHoldsTheForm() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let stored = tune("Lucy Farr")
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)
        model.learnedFromEditor.setText("  ", names: &model.values.learnedFromNames)
        #expect(model.holdsWork == false, "spaces add no name")
        model.learnedFromEditor.setText("Kevin Burke", names: &model.values.learnedFromNames)
        #expect(model.isEdited == false)
        #expect(model.holdsWork)
    }

    @Test func aFormChangedOnlyByChangeEverywhereIsUnedited() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        var unsaved = tune("Lucy Farr")
        unsaved.composerNames = ["Ed Reavy"]
        let stored = unsaved
        try await seed(store, tunes: [stored])
        let model = try await editing(store, stored.id)

        let rename = NameRename(from: "Ed Reavy", to: "Edward Reavy")
        _ = try await Commands(store: store).renameName(rename.from, to: rename.to)
        model.values.composerNames = rename.applied(to: model.values.composerNames)
        #expect(model.isEdited)
        await model.renamedEverywhere(rename)
        #expect(model.isEdited == false)
    }

    @Test func holdsAChoiceThatSavesNothingAsNoEdit() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seed(store, instruments: ["guitar"])
        let stored = tune("Angeline")
        try await store.write { writer in
            try writer.put(stored, at: noon)
            try writer.put(userTune(stored.id), at: noon)
        }
        let model = try await editing(store, stored.id)
        model.values.tunings["guitar"] = TuningValues(tuning: "", capo: nil)
        model.values.composerNames = []
        #expect(model.isEdited == false)
        model.values.tunings["guitar"]?.capo = 2
        #expect(model.isEdited)
    }

    @Test func editsOnlyTheFieldsTheMusicianChanged() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let stored = tune(
            "Sally Ann", key: "A", modes: ["major"], timeSignature: "7/8",
            tunings: ["guitar": entry("DADGAD", capo: 2), "hardanger": entry("x")])
        try await seed(store, instruments: ["violin"], tunes: [stored])
        let userTuneID = try #require(
            try await store.read { db in try UserTune.filter(UserTune.CodingKeys.tuneID == stored.id).fetchOne(db) }
        ).id
        let model = TuneFormModel(store: store, target: .edit(tuneID: stored.id, userTuneID: userTuneID))
        await model.load()
        #expect(model.tuningInstruments == ["violin", "guitar"])
        #expect(model.isEdited == false)

        // Written from elsewhere while the form is open: a field the form leaves alone keeps it.
        try await store.write { writer in try writer.updateTune(stored.id, patch: TunePatch(genre: .value("Irish"))) }
        model.values.key = "D"
        #expect(model.isEdited)
        #expect(await model.save() == stored.id)

        let tune = try #require(try await store.read { db in try Tune.fetchOne(db, key: stored.id) })
        #expect(tune.key == "D")
        #expect(tune.genre == "Irish")
        #expect(tune.timeSignature == "7/8")
        #expect(tune.tunings == stored.tunings)
    }

    @Test func showsATuneThatIsGoneAsGone() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seed(store)
        let model = TuneFormModel(store: store, target: .edit(tuneID: "missing", userTuneID: "missing"))
        await model.load()
        #expect(model.phase == .gone)
        #expect(model.canSave == false)
    }

    @Test func showsATuningRowForAnUnplayedInstrumentOnlyWhenTheTuneHoldsOne() {
        let tunings: JSONObject = ["guitar": entry(capo: 2), "hardanger": entry("x")]
        #expect(TuneFormModel.tuningInstruments(["violin"], tunings: tunings) == ["violin", "guitar"])
        #expect(TuneFormModel.tuningInstruments([], tunings: [:]) == [])
    }
}

struct StatusFieldTests {
    @Test func statusSegmentsAreTheThreeWordsInOrder() {
        let segments = StatusField.segments
        #expect(segments.map(\.value) == Vocabulary.statuses)
        #expect(segments.map(\.label) == Vocabulary.statuses.map(StatusStyle.label))
    }

    @Test func aStatusThisBuildCannotReadShowsAsWantToLearn() {
        #expect(StatusField.chosen("mastered") == "want_to_learn")
        #expect(StatusField.chosen("known") == "known")
    }

    @Test func aBulkStatusShowsNoSegmentWhenTunesDisagreeOrHoldNone() {
        let entries = [bulkEntry(status: "known"), bulkEntry(status: "learning")]
        var form = BulkEditForm(entries: entries, instruments: [])
        #expect(BulkStatusField.chosen(form) == nil)
        form.touch(.status, .text("known"))
        #expect(BulkStatusField.chosen(form) == "known")
        let same = BulkEditForm(entries: [bulkEntry(status: "known")], instruments: [])
        #expect(BulkStatusField.chosen(same) == "known")
        #expect(same.isEdited == false)
    }

    @Test func aBulkChoiceIsTouchedOnlyWhenItChangesATune() {
        var form = BulkEditForm(entries: [bulkEntry(status: "known")], instruments: [])
        BulkStatusField.choose("known", in: &form)
        #expect(form.isEdited == false)
        BulkStatusField.choose("learning", in: &form)
        #expect(form.touched[.status] == .text("learning"))
    }

    private func bulkEntry(status: String) -> CatalogEntry {
        let id = UUID().uuidString
        return CatalogEntry(
            tune: tune("Tune \(id)", id: id), userTune: userTune(id, status: status))
    }
}

#if os(macOS)
    struct MacTuneFormTests {
        /// The Mac title field is the sheet's large heading, so no label beside it names it again.
        @Test func macTuneFormTitleFieldHasNoLabel() throws {
            let file = SourceScan.url(of: "TuneForm/TuneFormSheet.swift")
            let text = SourceScan.withoutComments(SourceScan.withoutPreviews(try SourceScan.text(at: file)))
            let mac = SourceScan.macOSRegions(of: text, in: file)
            let titleField = MacFieldTests.textFieldChains(in: mac).first { $0.contains(".macTitleField") }
            let chain = try #require(titleField, "the Mac tune form draws no large title field")
            #expect(chain.contains(".labelsHidden()"))
            #expect(chain.contains("TuneFieldLabels.title"))
        }

        @Test func segmentedArrowsMoveTheChoiceAndStopAtTheEnds() {
            let values = ["a", "b", "c"]
            #expect(MacSegmentTrack<String>.moved(values, from: "b", by: 1) == "c")
            #expect(MacSegmentTrack<String>.moved(values, from: "c", by: 1) == "c")
            #expect(MacSegmentTrack<String>.moved(values, from: "a", by: -1) == "a")
            #expect(MacSegmentTrack<String>.moved(values, from: nil, by: 1) == "a")
            #expect(MacSegmentTrack<String>.moved(values, from: nil, by: -1) == "c")
        }
    }
#endif

/// One opening of a form row's name editor, as the row wires it: the session, its draft written
/// through to the row's names, and the names Escape puts back.
@MainActor
final class OpenNameEditor {
    let editor: NameListEditorModel
    private(set) var session: AttributeEditSession<[String]>
    private var opened: [String]
    private let names: Binding<[String]>

    init(names: Binding<[String]>, editor: NameListEditorModel) {
        self.names = names
        self.editor = editor
        opened = names.wrappedValue
        session = AttributeEditSession(stored: [])
        session = NameListFormRow.session(
            names: names,
            opened: Binding {
                self.opened
            } set: {
                self.opened = $0
            }, editor: editor)
    }

    /// The draft the editor body edits.
    var draft: Binding<[String]> {
        NameListFormRow.writingThrough(
            Binding {
                self.session.draft
            } set: {
                self.session.draft = $0
            }, to: names)
    }

    /// Ends the opening, returning what the row commits, as the editor's surface does.
    func end(_ how: AttributeEditSession<[String]>.Ending) -> [String]? {
        let value = session.end(how)
        if let value { names.wrappedValue = value }
        return value
    }
}
