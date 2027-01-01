import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import GRDB
import SwiftUI
import Testing

@testable import CrosstuneUI

private func entry(
    _ id: String, key: String? = nil, modes: [String] = [], timeSignature: String? = nil, isCrooked: Bool = false,
    tunings: JSONObject = [:], status: String = "want_to_learn"
) -> CatalogEntry {
    CatalogEntry(
        tune: Tune(
            id: "tune_\(id)", title: id, key: key, modes: modes, timeSignature: timeSignature, isCrooked: isCrooked,
            tunings: tunings),
        userTune: UserTune(id: "user_tune_\(id)", tuneID: "tune_\(id)", status: status))
}

private func tuning(_ instrument: String, _ tuning: String? = nil, capo: Int64? = nil) -> JSONObject {
    var value: JSONObject = [:]
    if let tuning { value["tuning"] = .string(tuning) }
    if let capo { value["capo"] = .integer(capo) }
    return [instrument: .object(value)]
}

private let a = entry(
    "Say Old Man", key: "A", tunings: tuning("violin", "Standard (GDAE)"), status: "known")
private let b = entry(
    "Lost Indian", key: "A", tunings: tuning("violin", "Cross A (AEAE)"), status: "learning")

private func with(_ entry: CatalogEntry, modes: [String]? = nil, timeSignature: String? = nil, status: String? = nil)
    -> CatalogEntry
{
    var tune = entry.tune
    var userTune = entry.userTune
    if let modes { tune.modes = modes }
    if let timeSignature { tune.timeSignature = timeSignature }
    if let status { userTune.status = status }
    return CatalogEntry(tune: tune, userTune: userTune)
}

struct BatchEditSummaryTests {
    @Test func reportsSharedMixedAndEmptyFields() {
        let summary = BatchEdit.summarize([a, b])
        #expect(summary[.key] == .shared(.text("A")))
        #expect(summary[.tuning("violin")] == .mixed)
        #expect(summary[.genre] == .empty)
        #expect(summary[.status] == .mixed)
        #expect(summary[.isCrooked] == .shared(.flag(false)))
    }

    @Test func treatsAModeThisClientDoesNotKnowAsNoValue() {
        let lydian1 = with(a, modes: ["lydian"])
        let lydian2 = with(b, modes: ["lydian"])
        #expect(BatchEdit.summarize([lydian1, lydian2])[.mode] == .empty)
        let major = with(b, modes: ["major"])
        #expect(BatchEdit.summarize([lydian1, major])[.mode] == .mixed)
    }

    @Test func summarizesPartModesAsOneSharedValueWhenEveryTuneAgrees() {
        let kesh1 = with(a, modes: ["major", "minor"])
        let kesh2 = with(b, modes: ["major", "minor"])
        #expect(BatchEdit.summarize([kesh1, kesh2])[.mode] == .shared(.text("major, minor")))
    }

    @Test func treatsAnUnknownStatusAsNoValue() {
        #expect(BatchEdit.summarize([with(a, status: "retired")])[.status] == .empty)
    }

    @Test func treatsATimeSignatureThisClientDoesNotKnowAsNoValue() {
        #expect(BatchEdit.summarize([with(a, timeSignature: "7/8")])[.timeSignature] == .empty)
        #expect(BatchEdit.summarize([with(a, timeSignature: "3/2")])[.timeSignature] == .shared(.text("3/2")))
    }

    @Test(arguments: [
        TuneFieldLabels.title, TuneFieldLabels.alternateTitles, TuneFieldLabels.notes, TuneFieldLabels.lyrics,
    ])
    func neverOffersAFieldUniqueToOneTune(unique: String) {
        #expect(EditField.all.map { $0.label(played: []) }.contains(unique) == false)
    }
}

struct BatchEditFieldTests {
    private let violin: Set<String> = ["violin"]

    @Test func showsATuningForAPlayedInstrumentOrOneASelectedTuneHolds() {
        let plain = entry("plain")
        let bouzouki = entry("bouzouki", tunings: tuning("bouzouki", "GDAD"))
        let fields = BatchEdit.visibleFields([plain, bouzouki], instruments: violin)
        #expect(fields.contains(.tuning("violin")))
        #expect(fields.contains(.tuning("bouzouki")))
        #expect(fields.contains(.tuning("guitar")) == false)
    }

    @Test func doesNotShowATuningFieldForACapoAlone() {
        let capo = entry("capo", tunings: tuning("guitar", capo: 2))
        #expect(BatchEdit.visibleFields([a, capo], instruments: violin).contains(.tuning("guitar")) == false)
    }

    @Test func treatsAValueEqualToTheSharedOneOrABlankOverEmptyAsUnchanged() {
        #expect(BatchEdit.isUnchanged(.shared(.text("A")), .text("A")))
        #expect(BatchEdit.isUnchanged(.shared(.text("A")), .text(" A ")) == false)
        #expect(BatchEdit.isUnchanged(.shared(.text("A")), .text("D")) == false)
        #expect(BatchEdit.isUnchanged(.empty, .text("")))
        #expect(BatchEdit.isUnchanged(.empty, .clear))
        #expect(BatchEdit.isUnchanged(.mixed, .text("")) == false)
        #expect(BatchEdit.isUnchanged(.shared(.flag(false)), .flag(false)))
    }
}

struct BatchEditPatchTests {
    @Test func splitsTouchedFieldsBetweenTuneAndUserTuneTrimmingAndClearing() {
        let patch = BatchEdit.patch([
            .tuning("violin"): .text(" Cross A (AEAE) "),
            .genre: .text(""),
            .mode: .clear,
            .isCrooked: .flag(true),
            .status: .text("known"),
        ])
        #expect(
            patch
                == BulkPatch(
                    tune: BulkTunePatch(genre: .value(nil), modes: .value([]), isCrooked: .value(true)),
                    userTune: BulkUserTunePatch(status: .value("known")),
                    tunings: ["violin": .value("Cross A (AEAE)")]))
    }

    @Test func clearsATuningLeftBlank() {
        #expect(BatchEdit.patch([.tuning("guitar"): .text("  ")]) == BulkPatch(tunings: ["guitar": .value(nil)]))
    }

    @Test func writesAPickedModeAsTheWholeList() {
        #expect(BatchEdit.patch([.mode: .text("dorian")]).tune == BulkTunePatch(modes: .value(["dorian"])))
        #expect(BatchEdit.patch([.mode: .clear]).tune == BulkTunePatch(modes: .value([])))
    }

    @Test func editsTheType() {
        #expect(BatchEdit.patch([.tuneType: .text("Reel")]).tune == BulkTunePatch(tuneType: .value("Reel")))
    }

    @Test func skipsAValueOutsideItsFieldVocabulary() {
        let patch = BatchEdit.patch([
            .status: .text("mastered"), .mode: .text("lydian"), .timeSignature: .text("13/8"), .isCrooked: .clear,
        ])
        #expect(patch == BulkPatch())
        #expect(BatchEdit.patch([.timeSignature: .clear]).tune == BulkTunePatch(timeSignature: .value(nil)))
    }

    @Test func neverClearsStatus() {
        #expect(BatchEdit.patch([.status: .clear]) == BulkPatch())
    }
}

private func named(_ id: String, composers: [String] = [], learnedFrom: [String] = []) -> CatalogEntry {
    let plain = entry(id)
    var tune = plain.tune
    var userTune = plain.userTune
    tune.composerNames = composers
    userTune.learnedFromNames = learnedFrom
    return CatalogEntry(tune: tune, userTune: userTune)
}

struct BatchEditNamesTests {
    @Test(
        arguments: [
            ([["A", "B"], ["A", "C"]], ["A"]),
            ([["Ed Haley", "Bruce Molsky"], ["bruce molsky", "ED HALEY"]], ["Ed Haley", "Bruce Molsky"]),
            ([["A"], []], []),
            ([], []),
        ] as [([[String]], [String])])
    func sharesOnlyTheNamesEveryListHasInTheFirstListsOrder(_ lists: [[String]], _ shared: [String]) {
        #expect(BatchEdit.commonNames(lists) == shared)
    }

    /// The names of two tunes, what an edit makes of the names they share, and what the row then shows.
    struct NamesRow: CustomTestStringConvertible {
        let testDescription: String
        let one: [String]
        let two: [String]
        var edited: [String]?
        var shown: [String] = []
        /// What the row says when it shows no name.
        var emptyText = TuneFieldLabels.notSet

        static let all = [
            NamesRow(testDescription: "no tune has a name", one: [], two: []),
            NamesRow(testDescription: "different names", one: ["A"], two: ["B"], emptyText: BulkEditForm.mixed),
            NamesRow(testDescription: "a name and none", one: ["A"], two: [], emptyText: BulkEditForm.mixed),
            NamesRow(
                testDescription: "a shared name removed, others left", one: ["A", "B"], two: ["A", "C"], edited: [],
                emptyText: BulkEditForm.mixed),
            NamesRow(testDescription: "the only name of every tune removed", one: ["A"], two: ["A"], edited: []),
            NamesRow(testDescription: "a shared name", one: ["A", "B"], two: ["A", "C"], shown: ["A"]),
            NamesRow(testDescription: "a name added", one: ["A"], two: ["B"], edited: ["D"], shown: ["D"]),
        ]
    }

    @Test(arguments: NamesRow.all, [EditField.composer, .learnedFrom])
    func showsTheSharedNamesNotSetOrMixed(row: NamesRow, field: EditField) {
        let entries = [("one", row.one), ("two", row.two)].map { id, names in
            field == .composer ? named(id, composers: names) : named(id, learnedFrom: names)
        }
        var form = BulkEditForm(entries: entries, instruments: [])
        if let edited = row.edited { form.setNames(edited, for: field) }
        #expect(form.names(field) == row.shown)
        #expect(form.isMixed(field) == (row.emptyText == BulkEditForm.mixed))
        #expect(form.placeholder(field) == row.emptyText)
    }

    @Test(
        arguments: [
            (["A", "B"], ["B", "A"], nil),
            (["A"], ["a"], NameListChange(add: ["a"], remove: ["A"])),
            (["A"], [], NameListChange(remove: ["A"])),
            (["A"], ["A", "D"], NameListChange(add: ["D"])),
        ] as [([String], [String], NameListChange?)])
    func comparesNamesByExactSpelling(_ shared: [String], _ edited: [String], _ change: NameListChange?) {
        #expect(BatchEdit.nameChange(from: shared, to: edited) == change)
    }

    @Test func aNameRespelledInAnotherCaseIsWrittenAndKeepsItsPlace() {
        var form = BulkEditForm(
            entries: [
                named("one", composers: ["tommy jarrell", "Ben"]), named("two", composers: ["tommy jarrell"]),
            ], instruments: [])
        form.setNames(["Tommy Jarrell", "Cy"], for: .composer)
        let change = NameListChange(add: ["Tommy Jarrell", "Cy"], remove: ["tommy jarrell"])
        #expect(form.patch == BulkPatch(tune: BulkTunePatch(composerNames: change)))
        #expect(Names.applying(change, to: ["tommy jarrell", "Ben"]) == ["Tommy Jarrell", "Ben", "Cy"])
    }

    @Test func removingAndAddingANameWritesTheChangeAgainstTheCommonNames() {
        var form = BulkEditForm(
            entries: [named("one", composers: ["A", "B"]), named("two", composers: ["A", "C"])], instruments: [])
        form.setNames(["D"], for: .composer)
        #expect(form.isEdited)
        #expect(form.names(.composer) == ["D"])
        #expect(form.patch == BulkPatch(tune: BulkTunePatch(composerNames: NameListChange(add: ["D"], remove: ["A"]))))
        #expect(Names.applying(NameListChange(add: ["D"], remove: ["A"]), to: ["A", "B"]) == ["B", "D"])
    }

    @Test func anEditThatEndsOnTheCommonNamesChangesNothing() {
        var form = BulkEditForm(
            entries: [named("one", learnedFrom: ["A", "B"]), named("two", learnedFrom: ["B", "A"])], instruments: [])
        form.setNames(["B", "A", "C"], for: .learnedFrom)
        form.setNames(["B", "A"], for: .learnedFrom)
        #expect(form.isEdited == false)
        #expect(form.patch == BulkPatch())
        #expect(form.patch.userTune.learnedFromNames == nil)
    }

    @Test func changeEverywhereRenamesBothListsAndAListChangedOnlyByItIsUntouched() {
        var form = BulkEditForm(
            entries: [
                named("one", composers: ["A", "B"], learnedFrom: ["A"]),
                named("two", composers: ["A", "C"], learnedFrom: ["A"]),
            ], instruments: [])
        form.setNames(["A", "D"], for: .learnedFrom)
        let rename = NameRename(from: "A", to: "Z")
        // The Composer editor renames its own list, then hands the rename to the sheet.
        form.setNames(rename.applied(to: form.names(.composer)), for: .composer)
        form.renamedEverywhere(rename)

        #expect(form.names(.composer) == ["Z"])
        #expect(form.names(.learnedFrom) == ["Z", "D"])
        #expect(form.patch == BulkPatch(userTune: BulkUserTunePatch(learnedFromNames: NameListChange(add: ["D"]))))

        form.setNames(["Z"], for: .learnedFrom)
        #expect(form.isEdited == false, "a sheet changed only by the rename is unedited")
    }

    /// Composer offers Traditional; Learned From does not.
    @MainActor @Test func onlyComposerSuggestsTraditional() {
        let editors = BulkNameEditors()
        #expect(editors.composer.suggestions(excluding: []).names == [TuneSuggestions.traditional])
        #expect(editors.learnedFrom.suggestions(excluding: []).isEmpty)
    }

    @MainActor @Test func theFullestSelectedTuneLimitsTheNamesAdded() {
        let crowded = (1..<NameListEditorModel.maxNames).map { "Name \($0)" }
        let form = BulkEditForm(
            entries: [named("one", composers: crowded), named("two", composers: ["Ed"])], instruments: [])
        let editors = BulkNameEditors()
        editors.limitRoom(to: form)
        var names = form.names(.composer)
        #expect(editors.composer.isFull(names) == false)
        editors.composer.setText("Ann, Bo", names: &names)
        #expect(names == ["Ann"])
        #expect(editors.composer.text == "Bo")
        #expect(editors.composer.isFull(names))
    }

    @MainActor @Test func aNameTypedButNotAddedHoldsTheSheet() {
        let full = (1...NameListEditorModel.maxNames).map { "Name \($0)" }
        let form = BulkEditForm(
            entries: [named("one", learnedFrom: full), named("two", learnedFrom: full)], instruments: [])
        let editors = BulkNameEditors()
        var names: [String] = []
        #expect(form.holdsWork(editors) == false)
        editors.learnedFrom.setText("Ed Haley", names: &names)
        #expect(form.holdsWork(editors) == false, "Learned From is full, so a save drops the name")
        editors.composer.setText("Ed Haley", names: &names)
        #expect(form.isEdited == false)
        #expect(form.holdsWork(editors))
    }

    /// A name added in a row's editor that is still open is in the sheet's write at Save.
    @MainActor @Test func aNameAddedInAnEditorStillOpenIsWritten() {
        final class Sheet {
            var form: BulkEditForm
            init(_ form: BulkEditForm) { self.form = form }
        }
        let sheet = Sheet(BulkEditForm(entries: [named("one"), named("two")], instruments: []))
        let editors = BulkNameEditors()
        let names = Binding {
            sheet.form.names(.composer)
        } set: {
            sheet.form.setNames($0, for: .composer)
        }
        let opening = OpenNameEditor(names: names, editor: editors.composer)
        opening.editor.setText("Ed Haley", names: &opening.draft.wrappedValue)
        opening.editor.submit(names: &opening.draft.wrappedValue)

        sheet.form.commitPending(editors.composer, for: .composer)
        #expect(sheet.form.patch.tune.composerNames == NameListChange(add: ["Ed Haley"]))
    }

    @MainActor @Test func aNameStillTypedIsAddedOnSave() {
        var form = BulkEditForm(entries: [named("one"), named("two")], instruments: [])
        let editor = NameListEditorModel()
        var names = form.names(.composer)
        editor.setText("Ed Haley", names: &names)
        form.setNames(names, for: .composer)
        #expect(form.isEdited == false, "a name typed but not added changes nothing yet")
        form.commitPending(editor, for: .composer)
        #expect(form.patch.tune.composerNames == NameListChange(add: ["Ed Haley"]))
        #expect(editor.text.isEmpty)
    }
}

struct BulkEditFormTests {
    @Test func showsTheSharedValueNotSetOrMixed() {
        let form = BulkEditForm(entries: [a, b], instruments: ["violin"])
        #expect(form.shown(.key) == "A")
        #expect(form.shown(.genre) == TuneFieldLabels.notSet)
        #expect(form.shown(.tuning("violin")) == BulkEditForm.mixed)
        #expect(form.shown(.status) == BulkEditForm.mixed)
        #expect(form.shown(.isCrooked) == BulkEditForm.no)
        #expect(BulkEditForm(entries: [a], instruments: []).shown(.status) == Vocabulary.statusLabels["known"])
    }

    @Test func keepsSaveDeadUntilARowChangesSomething() {
        var form = BulkEditForm(entries: [a, b], instruments: ["violin"])
        #expect(form.isEdited == false)
        form.touch(.key, .text("A"))
        #expect(form.isEdited == false, "picking the shared value changes nothing")
        form.touch(.genre, .clear)
        #expect(form.isEdited == false, "clearing an empty field changes nothing")
        form.touch(.key, .text("D"))
        #expect(form.isEdited)
        #expect(form.shown(.key) == "D")
        form.touch(.key, nil)
        #expect(form.isEdited == false)
    }

    @Test func clearsAMixedRowAndKeepsAYesOrNoRow() {
        var form = BulkEditForm(entries: [a, b], instruments: ["violin"])
        form.touch(.tuning("violin"), .clear)
        #expect(form.shown(.tuning("violin")) == TuneFieldLabels.notSet)
        #expect(form.isMixed(.tuning("violin")) == false)
        #expect(form.patch.tunings == ["violin": .value(nil)])
        form.touch(.isCrooked, .flag(true))
        #expect(form.shown(.isCrooked) == BulkEditForm.yes)
        form.touch(.isCrooked, nil)
        #expect(form.patch.tune.isCrooked == .keep)
    }

    @Test func typesIntoAMixedRowAndKeepsItAgain() {
        var form = BulkEditForm(entries: [a, b], instruments: ["violin"])
        let tuning = EditField.tuning("violin")
        #expect(form.text(tuning).isEmpty)
        #expect(form.isMixed(tuning))
        form.touch(tuning, .text("Cross A"))
        #expect(form.text(tuning) == "Cross A")
        #expect(form.isMixed(tuning) == false)
        form.touch(tuning, nil)
        #expect(form.text(tuning).isEmpty)
        #expect(form.isMixed(tuning))
        #expect(form.isEdited == false)
    }
}

struct TuneSelectionTests {
    private let visible = ["a", "b", "c", "d", "e"]

    @Test func entersFromARowWithThatRowSelected() {
        var selection = TuneSelection()
        selection.enter(with: "c")
        #expect(selection.isActive)
        #expect(selection.ids == ["c"])
        #expect(selection.origin == "c")
        selection.exit()
        #expect(selection.isActive == false)
        #expect(selection.ids.isEmpty)
        #expect(selection.origin == "c", "VoiceOver returns to the row the mode opened from")
    }

    @Test func entersFromTheToolbarWithNothingSelected() {
        var selection = TuneSelection()
        selection.enter()
        #expect(selection.isActive)
        #expect(selection.ids.isEmpty)
    }

    @Test func selectsAllVisibleTunesAndDeselectsThem() {
        var selection = TuneSelection()
        selection.enter()
        selection.toggleAll(visible: visible)
        #expect(selection.ids.count == 5)
        #expect(selection.allSelected(visible: visible))
        selection.toggleAll(visible: visible)
        #expect(selection.ids.isEmpty)
    }

    @Test func isNeverAllSelectedWithNothingVisible() {
        #expect(TuneSelection().allSelected(visible: []) == false)
    }

    @Test func dropsTunesThatAreNoLongerVisible() {
        var selection = TuneSelection()
        selection.enter()
        selection.selectAll(visible: visible)
        selection.prune(visible: ["a", "c"])
        #expect(selection.ids == ["a", "c"])
        selection.prune(visible: visible)
        #expect(selection.ids == ["a", "c"], "a tune shown again does not come back")
    }

    @Test func keepsOnlyVisibleRowsTheListChooses() {
        var selection = TuneSelection()
        selection.enter()
        selection.set(["a", "z"], visible: visible)
        #expect(selection.ids == ["a"])
    }

    @Test func listsTheSelectedRowsInScreenOrder() {
        var selection = TuneSelection()
        selection.enter(with: "d")
        selection.set(["d", "b"], visible: visible)
        #expect(selection.selected(in: visible) { $0 } == ["b", "d"])
    }

    @Test func entersWhenTheListChoosesSeveralRowsAndShowsOneInTheDetailOtherwise() {
        var selection = TuneSelection()
        var detail: String? = "a"
        selection.choose(["b"], detail: &detail)
        #expect(detail == "b")
        #expect(selection.isActive == false)
        selection.choose(["b", "c"], detail: &detail)
        #expect(selection.isActive)
        #expect(selection.ids == ["b", "c"])
        #expect(detail == "b", "the detail column keeps its tune")
    }

    /// A list's selection binding: the selection while the mode is on, the detail column's row
    /// while it is off, and none where no detail column shows.
    @MainActor @Test func bindsTheListToTheSelectionOrTheDetailRow() throws {
        var selection = TuneSelection()
        var detail: String? = "a"
        let selectionBinding = Binding {
            selection
        } set: {
            selection = $0
        }
        let detailBinding = Binding {
            detail
        } set: {
            detail = $0
        }
        let rows = visible

        #expect(TuneSelection.listBinding(selectionBinding, visible: { rows }, detail: nil) == nil)
        let off = try #require(TuneSelection.listBinding(selectionBinding, visible: { rows }, detail: detailBinding))
        #expect(off.wrappedValue == ["a"])
        off.wrappedValue = ["b"]
        #expect(detail == "b")
        off.wrappedValue = ["b", "c"]
        #expect(selection.isActive)
        #expect(selection.ids == ["b", "c"])

        let on = try #require(TuneSelection.listBinding(selectionBinding, visible: { rows }, detail: detailBinding))
        on.wrappedValue = ["a", "z"]
        #expect(selection.ids == ["a"], "only a visible row is selected")
        #expect(detail == "b", "the detail column keeps its row")
    }

    @Test func togglesOneRowFromItsCheckbox() {
        var selection = TuneSelection()
        selection.enter(with: "a")
        selection.setSelected("c", true, visible: visible)
        #expect(selection.ids == ["a", "c"])
        selection.setSelected("a", false, visible: visible)
        #expect(selection.ids == ["c"])
        selection.setSelected("z", true, visible: visible)
        #expect(selection.ids == ["c"], "a row that is not visible is never selected")
    }

    @Test func aRowClickTogglesThatRowAndAShiftClickSelectsARange() {
        var selection = TuneSelection()
        selection.enter(with: "a")
        selection.click("c", extending: false, visible: visible)
        #expect(selection.ids == ["a", "c"], "a click adds the row and keeps the others")
        selection.click("e", extending: true, visible: visible)
        #expect(selection.ids == ["a", "c", "d", "e"], "a Shift-click selects from the last row clicked")
        selection.click("a", extending: false, visible: visible)
        #expect(selection.ids == ["c", "d", "e"], "a click on a selected row takes it out")
        selection.setSelected("b", true, visible: visible)
        selection.click("a", extending: true, visible: visible)
        #expect(selection.ids == ["a", "b", "c", "d", "e"], "a checkbox moves the anchor too")

        var chosen = TuneSelection()
        var detail: String? = "b"
        chosen.choose(["b", "c"], detail: &detail)
        chosen.click("e", extending: true, visible: visible)
        #expect(chosen.ids == ["b", "c", "d", "e"], "a Shift-click extends from the row open before the mode")
    }
}

#if os(macOS)
    struct MacSelectionTests {
        private static func source(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> String {
            let file = try #require(
                SourceScan.files().first { $0.lastPathComponent == name }, sourceLocation: sourceLocation)
            return SourceScan.withoutComments(try SourceScan.text(at: file))
        }

        /// The app target's menu commands, beside the package.
        private static func appCommands() throws -> String {
            let url = SourceScan.packageSources
                .deletingLastPathComponent()  // CrosstuneKit
                .deletingLastPathComponent()  // apple
                .appending(path: "Crosstune/AppCommands.swift")
            return SourceScan.withoutComments(try SourceScan.text(at: url))
        }

        /// The pane bar's controls closure: from `.paneBar` to the column title that follows it.
        private static func paneBar(in text: String, sourceLocation: SourceLocation = #_sourceLocation) throws
            -> Substring
        {
            let start = try #require(text.range(of: ".paneBar"), sourceLocation: sourceLocation)
            let end = try #require(
                text.range(of: ".columnTitled(", range: start.upperBound..<text.endIndex),
                sourceLocation: sourceLocation)
            return text[start.lowerBound..<end.lowerBound]
        }

        @Test func macSelectionActionsMenuListsEveryBulkAction() {
            var archivedUserTune = b.userTune
            archivedUserTune.archivedAt = noon
            let archived = CatalogEntry(tune: b.tune, userTune: archivedUserTune)
            let list = SelectionList(id: "list", name: "Waltzes", itemIDs: [a.tune.id: "item_a", b.tune.id: "item_b"])
            let statuses: [SelectionAction] = Vocabulary.statuses.map { .status($0) }
            let rest: [SelectionAction] = [
                .edit, .addToList, .archive(count: 1), .unarchive(count: 1), .remove(count: 2), .delete(count: 2),
            ]
            #expect(SelectionAction.menu(for: [a, archived], list: list) == statuses + rest)
            let catalog = SelectionAction.menu(for: [a], list: nil)
            #expect(catalog.contains(.remove(count: 1)) == false, "only a list removes")
            #expect(catalog.contains(.unarchive(count: 1)) == false)
            #expect(catalog.contains(.archive(count: 1)))
            #expect(SelectionAction.menu(for: [], list: list).isEmpty, "nothing to act on with nothing selected")
        }

        @MainActor @Test func macRowMenuOffersTheBarItemsOnASelectedRowOnly() {
            let items = [MacSelectionMenuItem(label: "Archive"), MacSelectionMenuItem(label: "Delete")]
            let menu = SelectionRowMenu(ids: ["a", "b"], items: items, isPending: false)
            #expect(menu.items(for: "a").map(\.label) == items.map(\.label))
            #expect(menu.items(for: "c").isEmpty)
            let pending = SelectionRowMenu(ids: ["a", "b"], items: items, isPending: true)
            #expect(pending.items(for: "a").isEmpty, "an action under way leaves nothing to choose")
        }

        @Test func selectIsInTheViewMenu() throws {
            for name in ["CatalogScreen.swift", "ListScreen.swift"] {
                let text = try Self.source(name)
                let bar = try Self.paneBar(in: text)
                // A list's pane bar reaches its More menu through `listActions`.
                #expect(bar.contains("moreMenu") || bar.contains("listActions"), "\(name)'s pane bar has a More menu")
                let mac = SourceScan.macOSRegions(of: text)
                #expect(
                    mac.contains("selectAction") && mac.contains("MenuCommand.selectTunes"),
                    "\(name) publishes View > Select tunes")
            }
            let recordings = try Self.source("RecordingsScreen.swift")
            #expect(try Self.paneBar(in: recordings).contains("moreMenu"), "the recordings' pane bar has a More menu")
            let mac = SourceScan.macOSRegions(of: recordings)
            #expect(
                mac.contains("selectAction") && mac.contains("MenuCommand.selectRecordings"),
                "the recordings publish View > Select recordings")
            #expect(try Self.appCommands().contains("@FocusedValue(\\.selectAction)"))
        }
    }
#endif

#if os(macOS)
    /// The menus a right-click opens on rows of a screen that is selecting.
    @MainActor
    @Suite(.enabled(if: hasWindowServer, "Needs a window server to draw the rows"))
    struct MacSelectedRowMenuTests {
        private let root = TemporaryRoot()

        /// The screens' row actions, which build their context menus in different ways.
        enum RowActions: CaseIterable {
            case catalog, recordings
        }

        /// Two rows on the screens' own selection mode and row actions, one of them selected.
        private struct SelectingRows: View {
            let rowActions: RowActions
            @State private var selection: TuneSelection
            @AccessibilityFocusState private var focusedRow: String?

            init(selected: CatalogEntry, rowActions: RowActions) {
                self.rowActions = rowActions
                var selection = TuneSelection()
                selection.enter(with: selected.tune.id)
                _selection = State(initialValue: selection)
            }

            var body: some View {
                List {
                    ForEach([a, b]) { entry in
                        let row = TuneRow(tune: entry.tune, userTune: entry.userTune, instruments: [])
                        switch rowActions {
                        case .catalog:
                            row.catalogRowActions(
                                entry, instruments: [], isSelecting: selection.isActive, onEdit: {}, onArchive: {},
                                onDelete: {})
                        case .recordings:
                            row.recordingRowActions(
                                id: entry.tune.id, onDelete: {}, deleteDisabledReason: nil,
                                isSelecting: selection.isActive, onSelect: {})
                        }
                    }
                }
                .selectionMode($selection, rows: [a, b], instruments: [], focusedRow: $focusedRow)
            }
        }

        private func table(in view: NSView) -> NSTableView? {
            view as? NSTableView ?? view.subviews.lazy.compactMap { table(in: $0) }.first
        }

        /// The menu AppKit would open for a right-click on a table row. It asks the views for it
        /// and opens nothing.
        private func contextMenu(row: Int, in window: NSWindow) throws -> NSMenu? {
            let content = try #require(window.contentView)
            let table = try #require(table(in: content))
            let rect = table.convert(table.rect(ofRow: row), to: nil)
            let point = CGPoint(x: rect.midX, y: rect.midY)
            let event = try #require(
                NSEvent.mouseEvent(
                    with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            var view = content.hitTest(content.superview?.convert(point, from: nil) ?? point)
            while let current = view {
                if let menu = current.menu(for: event) {
                    menu.delegate?.menuNeedsUpdate?(menu)
                    return menu
                }
                view = current.superview
            }
            return nil
        }

        /// Each row takes its turn as the selected one, so a missing menu is never a missed row.
        @Test(arguments: RowActions.allCases, [0, 1])
        func onlyTheSelectedRowOpensAMenuAndItsItemsActOnTheSelection(
            rowActions: RowActions, selectedRow: Int
        ) async throws {
            let selected = [a, b][selectedRow]
            let store = try root.open()
            try await store.write { writer in
                for entry in [a, b] {
                    try writer.put(entry.tune)
                    try writer.put(entry.userTune)
                }
            }
            let window = hiddenWindow(
                size: CGSize(width: 400, height: 300), styleMask: [.borderless], appearance: .aqua)
            defer { window.close() }
            window.contentView = NSHostingView(
                rootView: SelectingRows(selected: selected, rowActions: rowActions).environment(\.store, store))
            window.orderFrontRegardless()
            try await eventually {
                let content = try #require(window.contentView)
                return table(in: content)?.numberOfRows == 2
            }

            let barItems = SelectionAction.menuItems(
                SelectionAction.menu(for: [selected], list: nil), canAddToList: false
            ) { _ in }
            try await eventually {
                let items = try contextMenu(row: selectedRow, in: window)?.items ?? []
                return items.filter { !$0.isSeparatorItem }.map(\.title) == barItems.map(\.label)
            }
            #expect(try contextMenu(row: 1 - selectedRow, in: window) == nil)

            let menu = try #require(try contextMenu(row: selectedRow, in: window))
            menu.performActionForItem(at: menu.indexOfItem(withTitle: BulkActionText.archive(true, count: 1)))
            try await eventually {
                try await store.read { try UserTune.fetchOne($0, key: selected.userTune.id) }?.archivedAt != nil
            }
        }
    }
#endif

struct BulkActionTextTests {
    @Test func namesArchivingAndUnarchivingTheRightWayAround() {
        #expect(BulkActionText.archive(true, count: 3).hasPrefix(TuneRowActions.archive))
        #expect(BulkActionText.archive(false, count: 3).hasPrefix(TuneRowActions.unarchive))
        #expect(BulkActionText.archived(true, count: 3).hasPrefix(TuneRowActions.archive))
        #expect(BulkActionText.archived(false, count: 3).hasPrefix(TuneRowActions.unarchive))
    }
}

@MainActor @Suite struct BulkActionsTests {
    private let root = TemporaryRoot()

    private func sample(_ title: String) -> CatalogEntry {
        let entry = SampleCatalog.entries.first { $0.tune.title == title }!
        return CatalogEntry(tune: entry.tune, userTune: entry.userTune)
    }

    private func userTune(_ store: CrosstuneStore, _ title: String, sourceLocation: SourceLocation = #_sourceLocation)
        async throws -> UserTune
    {
        let id = sample(title).userTune.id
        return try #require(try await store.read { try UserTune.fetchOne($0, key: id) }, sourceLocation: sourceLocation)
    }

    private func tune(_ store: CrosstuneStore, _ title: String, sourceLocation: SourceLocation = #_sourceLocation)
        async throws -> Tune
    {
        let id = sample(title).tune.id
        return try #require(try await store.read { try Tune.fetchOne($0, key: id) }, sourceLocation: sourceLocation)
    }

    @Test func setsStatusOffersItsUndoAndTakesItBackFromTheBanner() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let undoManager = UndoManager()
        bulk.undoManager = undoManager
        let entries = [sample("The Butterfly"), sample("Elzic's Farewell")]
        #expect(await bulk.setStatus("known", of: entries))
        #expect(try await userTune(store, "The Butterfly").status == "known")
        let offer = try #require(bulk.undoBannerItem)
        #expect(offer.message == BulkActionText.statusSet("known", count: 2))
        #expect(undoManager.canUndo)
        #expect(undoManager.undoActionName == BulkActionText.setStatus)

        offer.undo?()
        try await eventually { try await userTune(store, "The Butterfly").status == "want_to_learn" }
        #expect(try await userTune(store, "Elzic's Farewell").status == "want_to_learn")
        #expect(undoManager.canUndo == false, "the banner's undo withdraws the system one")
    }

    @Test func systemUndoTakesTheActionBackAndClosesTheBanner() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let undoManager = UndoManager()
        bulk.undoManager = undoManager
        #expect(await bulk.setArchived(true, [sample("Tam Lin"), sample("Say Old Man")]))
        #expect(
            bulk.undoBannerItem?.message == BulkActionText.archived(true, count: 1),
            "only the tune not already archived counts")
        #expect(try await userTune(store, "Tam Lin").archivedAt != nil)

        undoManager.undo()
        #expect(bulk.undoBannerItem == nil)
        try await eventually { try await userTune(store, "Tam Lin").archivedAt == nil }
        #expect(try await userTune(store, "Say Old Man").archivedAt != nil)
    }

    @Test func systemRedoMakesAnUndoneActionAgainAndStepsBackAndForth() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let undoManager = UndoManager()
        bulk.undoManager = undoManager
        #expect(await bulk.setStatus("known", of: [sample("The Butterfly")]))

        undoManager.undo()
        try await eventually { try await userTune(store, "The Butterfly").status == "want_to_learn" }
        #expect(undoManager.canRedo)
        #expect(undoManager.redoActionName == BulkActionText.setStatus)

        undoManager.redo()
        try await eventually { try await userTune(store, "The Butterfly").status == "known" }
        #expect(undoManager.canUndo)
        #expect(bulk.undoBannerItem == nil, "a redo does not bring the banner back")

        // Asked back to back, the writes still land in order.
        undoManager.undo()
        undoManager.redo()
        undoManager.undo()
        try await eventually { try await userTune(store, "The Butterfly").status == "want_to_learn" }
    }

    @Test func systemRedoMakesAnUndoneListAgain() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let undoManager = UndoManager()
        bulk.undoManager = undoManager
        let picker = ListPickerModel(store: store, userTuneIDs: [sample("Tam Lin").userTune.id])
        picker.newName = "Irish"
        bulk.added(try #require(await picker.create()))
        let names = { try await store.read { try ListSummary.fetchAll($0).map(\.name) } }

        undoManager.undo()
        try await eventually { try await !names().contains("Irish") }
        undoManager.redo()
        try await eventually { try await names().contains("Irish") }
        let remade = try #require(try await store.read { try ListSummary.fetchAll($0) }.first { $0.name == "Irish" })
        #expect(remade.count == 1)

        undoManager.undo()
        try await eventually { try await !names().contains("Irish") }
    }

    @Test func saveWithNothingEditedCloses() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let entries = [sample("Tam Lin"), sample("Big Scioty")]
        let form = BulkEditForm(entries: entries, instruments: [])
        #expect(await bulk.save(entries, form: form), "the sheet closes")
        #expect(bulk.undoBannerItem == nil, "nothing is written, so nothing is offered to undo")
        #expect(bulk.editFailure == nil)
    }

    @Test func saveWithAnEditWritesIt() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let entries = [sample("Tam Lin"), sample("Big Scioty")]
        var form = BulkEditForm(entries: entries, instruments: [])
        form.touch(.genre, .text("Irish"))
        #expect(await bulk.save(entries, form: form))
        #expect(bulk.undoBannerItem?.message == BulkActionText.edited(2))
        #expect(try await tune(store, "Tam Lin").genre == "Irish")
    }

    @Test func aSecondSaveOfTheSameSheetWritesNothing() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let undoManager = UndoManager()
        bulk.undoManager = undoManager
        let entries = [sample("Tam Lin")]
        var form = BulkEditForm(entries: entries, instruments: [])
        form.touch(.genre, .text("Breton"))
        #expect(await bulk.save(entries, form: form))
        #expect((await bulk.save(entries, form: form)) == false, "the sheet is already closing")
        undoManager.undo()
        try await eventually { try await tune(store, "Tam Lin").genre != "Breton" }
        bulk.beginEditing()
        #expect(await bulk.save(entries, form: form), "a sheet opened again saves")
    }

    @Test func doesNothingWhenNoTuneWouldChange() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        #expect((await bulk.setArchived(false, [sample("Tam Lin")])) == false)
        #expect(bulk.undoBannerItem == nil)
    }

    @Test func comparesANameEditAgainstTheNamesTheSheetOpenedOn() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let tamLin = sample("Tam Lin")
        let butterfly = sample("The Butterfly")
        try await store.write { writer in
            try writer.updateTune(tamLin.tune.id, patch: TunePatch(composerNames: .value(["A", "B"])))
            try writer.updateTune(butterfly.tune.id, patch: TunePatch(composerNames: .value(["A"])))
        }
        let opened = try await [tune(store, "Tam Lin"), tune(store, "The Butterfly")].map {
            CatalogEntry(tune: $0, userTune: sample($0.title).userTune)
        }
        var form = BulkEditForm(entries: opened, instruments: [])
        // B becomes common while the sheet is open, from another device.
        try await store.write { writer in
            try writer.updateTune(butterfly.tune.id, patch: TunePatch(composerNames: .value(["A", "B"])))
        }
        form.setNames([], for: .composer)

        #expect(await BulkActions(store: store).save(opened, form: form))
        #expect(try await tune(store, "Tam Lin").composerNames == ["B"])
        #expect(try await tune(store, "The Butterfly").composerNames == ["B"])
    }

    @Test func aRenameEverywhereRefreshesBothNameEditors() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let editors = BulkNameEditors()
        await editors.reloadIndexes(from: store)
        #expect(editors.learnedFrom.index.contains { $0.name == "Tommy Jarrell" })

        _ = try await Commands(store: store).renameName("Tommy Jarrell", to: "Thomas Jarrell")
        await editors.reloadIndexes(from: store)

        for editor in [editors.composer, editors.learnedFrom] {
            #expect(editor.index.contains { $0.name == "Thomas Jarrell" })
            #expect(editor.index.contains { $0.name == "Tommy Jarrell" } == false)
        }
    }

    @Test func keepsTheSelectionWhenAWriteFails() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let gone = entry("gone")
        #expect((await bulk.setStatus("known", of: [gone])) == false)
        #expect(bulk.failure != nil)
        #expect(bulk.undoBannerItem == nil)
        #expect(await bulk.setStatus("known", of: [sample("Tam Lin")]))
        #expect(bulk.failure == nil, "the next action clears the failure")
    }

    @Test func removesTunesFromAListAndPutsThemBack() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let order = { () async throws -> [String] in
            try await store.read { db in
                activeByPosition(
                    try ListItem.filter(ListItem.CodingKeys.listID == SampleCatalog.lists[0].id).fetchAll(db)
                ).map(\.id)
            }
        }
        let before = try await order()
        let items = [before[0], before[2]]
        #expect(await bulk.remove(itemIDs: items, from: "Tuesday session", listID: SampleCatalog.lists[0].id))
        #expect(bulk.undoBannerItem?.message == BulkActionText.removed(2, from: "Tuesday session"))
        #expect(try await order().count == 3)

        bulk.undoBannerItem?.undo?()
        try await eventually { try await order() == before }
    }

    @Test func systemUndoStillWorksAfterTheScreenHasGone() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let undoManager = UndoManager()
        var bulk: BulkActions? = BulkActions(store: store)
        weak let released = bulk
        bulk?.undoManager = undoManager
        #expect(await bulk?.setArchived(true, [sample("Tam Lin")]) == true)
        bulk = nil
        #expect(released == nil)

        undoManager.undo()
        try await eventually { try await userTune(store, "Tam Lin").archivedAt == nil }
    }

    /// An undo can land after the screen that offered it has gone.
    @Test func aFailedUndoAsksForAnAlertAfterTheScreenHasGone() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let failures = FailureAlerts()
        let undoManager = UndoManager()
        var bulk: BulkActions? = BulkActions(store: store, failures: failures)
        bulk?.undoManager = undoManager
        #expect(await bulk?.setArchived(true, [sample("Tam Lin")]) == true)
        bulk = nil
        try await store.lockWrites()

        undoManager.undo()

        try await eventually { failures.hasNext }
        #expect(failures.takeAll() == [BulkActionText.undoFailed])
    }

    @Test func anActionThatFailsOnceItsScreenHasGoneAsksForAnAlert() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let failures = FailureAlerts()
        let bulk = BulkActions(store: store, failures: failures)
        bulk.isOnScreen = false

        #expect(await bulk.setStatus("known", of: [entry("gone")]) == false)

        #expect(bulk.failure == nil)
        #expect(failures.takeAll().count == 1)
    }

    @Test func writesTheEditSheetsPatchAndKeepsAFailureForTheSheet() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        var form = BulkEditForm(entries: [sample("Tam Lin"), sample("Big Scioty")], instruments: [])
        form.touch(.genre, .text("Irish"))
        #expect(await bulk.edit([sample("Tam Lin"), sample("Big Scioty")], patch: form.patch))
        #expect(bulk.undoBannerItem?.message == BulkActionText.edited(2))
        #expect(try await tune(store, "Big Scioty").genre == "Irish")
        #expect(try await tune(store, "Big Scioty").key == "C/G", "an untouched field is not written")

        #expect((await bulk.edit([entry("gone")], patch: form.patch)) == false)
        #expect(bulk.editFailure != nil)
        #expect(bulk.failure == nil, "the sheet holds the failure, not the screen")
    }

    @Test func offersTheUndoOfAListPick() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let picker = ListPickerModel(
            store: store, userTuneIDs: [sample("Tam Lin").userTune.id, sample("The Butterfly").userTune.id])
        picker.newName = "Irish"
        let addition = try #require(await picker.create())
        bulk.added(addition)
        #expect(bulk.undoBannerItem?.message == BulkActionText.added(addition))

        bulk.undoBannerItem?.undo?()
        try await eventually { try await store.read { try ListSummary.fetchAll($0).count } == 2 }
    }

    @Test func asksBeforeDeletingAndCountsTheRecordingsItCanDelete() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let many = try #require(await bulk.deleteQuestion([sample("Soldier's Joy"), sample("Cluck Old Hen")]))
        #expect(many.deletableRecordings == 2)
        #expect(many.optionButton != nil)
        let one = try #require(await bulk.deleteQuestion([sample("Tam Lin")]))
        #expect(one.title == DeleteTuneMessage.title(for: "Tam Lin"))
        #expect(one.deletableRecordings == 0)
        #expect(one.optionButton == nil)

        #expect(await bulk.delete(many, deleteRecordings: false))
        #expect(bulk.undoBannerItem == nil, "a delete has nothing to undo")
        let deletedID = sample("Soldier's Joy").tune.id
        #expect(try await store.read { try Tune.fetchOne($0, key: deletedID)?.deletedAt } != nil)
    }

    /// The musician's choice decides whether the selected tunes' recordings go or stay unfiled.
    @Test(arguments: [false, true])
    func deletesTheRecordingsOnlyWhenChosen(deleteRecordings: Bool) async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let bulk = BulkActions(store: store)
        let entries = [sample("Soldier's Joy"), sample("Cluck Old Hen")]
        let tuneIDs = entries.map(\.tune.id)
        let recordingIDs = try await store.read { db in
            try Recording.filter(tuneIDs.contains(Recording.CodingKeys.tuneID)).fetchAll(db).map(\.id)
        }
        let question = try #require(await bulk.deleteQuestion(entries))

        #expect(await bulk.delete(question, deleteRecordings: deleteRecordings))

        let recordings = try await store.read { db in try Recording.fetchAll(db, keys: recordingIDs) }
        #expect(recordings.count == 2)
        #expect(recordings.allSatisfy { ($0.deletedAt != nil) == deleteRecordings })
        #expect(recordings.allSatisfy { $0.tuneID == nil || $0.deletedAt != nil })
    }

    @Test func offersOnlyTheKeepActionWhenEveryRecordingIsHeld() async throws {
        let store = try root.open()
        let held = entry("Old Joe Clark")
        try await store.write { writer in
            try writer.put(held.tune)
            try writer.put(held.userTune)
            try writer.put(Recording(id: "parent", tuneID: held.tune.id, source: "microphone", state: "ready"))
            try writer.put(
                Recording(
                    id: "piece", tuneID: nil, source: "microphone", state: "processing", splitFromID: "parent",
                    createdBySplitID: "s1"))
        }
        let bulk = BulkActions(store: store)

        let question = try #require(await bulk.deleteQuestion([held]))

        #expect(question.deletableRecordings == 0)
        #expect(question.optionButton == nil)
    }
}
