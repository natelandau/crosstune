import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

/// A name index whose first name is the most recently used: each recording holds one player,
/// newest first.
private func index(_ newestFirst: [String]) -> [NameUse] {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let recordings = newestFirst.enumerated().map { offset, name in
        Recording(
            id: "r\(offset)", updatedAt: Timestamp(start.addingTimeInterval(-Double(offset) * 60)), tuneID: nil,
            source: "microphone", playerNames: [name])
    }
    return NameIndex.build(recordings: recordings, tunes: [], userTunes: [])
}

@MainActor
struct NameListEditorTests {
    // MARK: - Adding

    @Test func returnAddsTheTypedName() {
        let model = NameListEditorModel()
        var names: [String] = []
        model.setText("  Bruce   Molsky ", names: &names)
        model.submit(names: &names)
        #expect(names == ["Bruce Molsky"])
        #expect(model.text.isEmpty)
    }

    @Test func aTypedCommaAddsTheNameBeforeIt() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky"]
        model.setText("Ed Haley", names: &names)
        model.setText("Ed Haley,", names: &names)
        #expect(names == ["Bruce Molsky", "Ed Haley"])
        #expect(model.text.isEmpty)
    }

    /// Text pasted with a comma in it is every name it holds, the last one included.
    @Test func pastedTextWithACommaAddsEveryName() {
        let model = NameListEditorModel()
        var names: [String] = []
        model.setText("Bruce Molsky, Rayna Gellert", names: &names)
        #expect(names == ["Bruce Molsky", "Rayna Gellert"])
        #expect(model.text.isEmpty)
    }

    /// "Simon and Garfunkel" typed and Return is one name: the editor never splits at "and".
    @Test func typedTextIsTidiedButNeverSplitAtAnd() {
        let model = NameListEditorModel()
        var names: [String] = []
        model.setText("Simon and Garfunkel", names: &names)
        model.submit(names: &names)
        #expect(names == ["Simon and Garfunkel"])
    }

    @Test func aNameAlreadyInTheListIsNotAddedTwice() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky"]
        model.setText("bruce molsky", names: &names)
        model.submit(names: &names)
        #expect(names == ["Bruce Molsky"])
        #expect(model.text.isEmpty)
    }

    @Test func aBlankReturnAddsNothing() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky"]
        model.setText("   ", names: &names)
        model.submit(names: &names)
        #expect(names == ["Bruce Molsky"])
    }

    /// Text typed but not yet added goes in when the editor closes and saves.
    @Test func savingAddsTheTextStillInTheField() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky"]
        model.setText(" ed  haley ", names: &names)
        model.commitPending(names: &names)
        #expect(names == ["Bruce Molsky", "ed haley"])
        #expect(model.text.isEmpty)
        model.setText("BRUCE MOLSKY", names: &names)
        model.commitPending(names: &names)
        #expect(names == ["Bruce Molsky", "ed haley"])
    }

    /// Escape discards the edit, the text still in the field with it.
    @Test func cancelDropsTheTextStillInTheField() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky"]
        model.setText("Ed Haley", names: &names)
        model.discardPending()
        model.commitPending(names: &names)
        #expect(names == ["Bruce Molsky"])
        #expect(model.text.isEmpty)
    }

    @Test func theListStopsAtItsNameLimit() {
        let model = NameListEditorModel()
        var names = (1..<NameListEditorModel.maxNames).map { "Player \($0)" }
        model.setText("Last One, One Too Many", names: &names)
        #expect(names.count == NameListEditorModel.maxNames)
        #expect(names.last == "Last One")
    }

    @Test func theFieldTakesNoMoreThanANamesLength() {
        let model = NameListEditorModel()
        var names: [String] = []
        let limit = NameListEditorModel.maxNameLength
        model.setText(String(repeating: "a", count: limit + 10), names: &names)
        #expect(model.text.unicodeScalars.count == limit)
        model.setText(String(repeating: "b", count: limit + 10) + ", Ed Haley", names: &names)
        #expect(names.map { $0.unicodeScalars.count } == [limit, 8])
    }

    // MARK: - Backspace and remove

    @Test func backspaceOnTheEmptyFieldSelectsThenRemovesTheLastName() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky", "Rayna Gellert"]
        #expect(model.deleteBackward(names: &names))
        #expect(model.selectedName == "Rayna Gellert")
        #expect(names == ["Bruce Molsky", "Rayna Gellert"])
        #expect(model.deleteBackward(names: &names))
        #expect(names == ["Bruce Molsky"])
        #expect(model.selectedName == nil)
    }

    @Test func backspaceWithTextInTheFieldLeavesTheNamesToTheField() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky"]
        model.setText("Ed", names: &names)
        #expect(model.deleteBackward(names: &names) == false)
        #expect(model.selectedName == nil)
        #expect(names == ["Bruce Molsky"])
    }

    @Test func typingClearsTheSelection() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky"]
        model.deleteBackward(names: &names)
        model.setText("E", names: &names)
        #expect(model.selectedName == nil)
        #expect(names == ["Bruce Molsky"])
    }

    @Test func removeTakesOutThatName() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky", "Rayna Gellert"]
        model.remove("Bruce Molsky", names: &names)
        #expect(names == ["Rayna Gellert"])
    }

    // MARK: - Suggestions

    @Test func theEmptyFieldOffersFiveRecentNamesThenShowAll() {
        let model = NameListEditorModel(
            index: index([
                "Bruce Molsky", "Ed Haley", "Rayna Gellert", "Tommy Jarrell", "Henry Reed", "Alice Gerrard",
                "Melvin Wine",
            ]))
        let suggestions = model.suggestions(excluding: ["Ed Haley"])
        #expect(suggestions.heading == .usedBefore)
        #expect(suggestions.names == ["Bruce Molsky", "Rayna Gellert", "Tommy Jarrell", "Henry Reed", "Alice Gerrard"])
        #expect(suggestions.addText == nil)
        #expect(suggestions.showAllCount == 6)

        model.showsAllNames = true
        let all = model.suggestions(excluding: ["Ed Haley"])
        #expect(
            all.names == [
                "Alice Gerrard", "Bruce Molsky", "Henry Reed", "Melvin Wine", "Rayna Gellert", "Tommy Jarrell",
            ])
        #expect(all.showAllCount == nil)
    }

    @Test func typingOffersMatchesAtTheStartOfAnyWord() {
        let model = NameListEditorModel(index: index(["Tommy Jarrell", "Bruce Molsky"]))
        var names: [String] = []
        model.setText("jar", names: &names)
        let suggestions = model.suggestions(excluding: names)
        #expect(suggestions.heading == .matches)
        #expect(suggestions.names == ["Tommy Jarrell"])
        #expect(suggestions.addText == "jar")
    }

    @Test func aKnownNameTypedInFullOffersNoAddRow() {
        let model = NameListEditorModel(index: index(["Tommy Jarrell"]))
        var names: [String] = []
        model.setText("tommy jarrell", names: &names)
        #expect(model.suggestions(excluding: names).addText == nil)
        names = ["Bruce Molsky"]
        model.setText("bruce MOLSKY", names: &names)
        #expect(model.suggestions(excluding: names).addText == nil)
    }

    @Test func pickingASuggestionAddsItAndClearsTheField() {
        let model = NameListEditorModel(index: index(["Tommy Jarrell"]))
        var names: [String] = []
        model.setText("jar", names: &names)
        model.pick("Tommy Jarrell", names: &names)
        #expect(names == ["Tommy Jarrell"])
        #expect(model.text.isEmpty)
    }

    // MARK: - Rename

    @Test func renameNotesWhereTheNameIsUsed() {
        let model = NameListEditorModel(index: index(["Bruce Molsky", "Rayna Gellert"]))
        model.beginRename("Bruce Molsky")
        #expect(model.renaming?.title == NamesCopy.renameTitle("Bruce Molsky"))
        #expect(model.renaming?.text == "Bruce Molsky")
        #expect(model.renaming?.note == "Used on 1 recording and 0 tunes. \(NamesCopy.everywhereNote)")
        model.renaming?.text = "rayna gellert"
        #expect(model.renaming?.note == "Used on 1 recording and 0 tunes. \(NamesCopy.mergeNote("Rayna Gellert"))")
        // A change of case is the same name, not a merge.
        model.renaming?.text = "BRUCE MOLSKY"
        #expect(model.renaming?.note == "Used on 1 recording and 0 tunes. \(NamesCopy.everywhereNote)")
    }

    @Test(arguments: ["", "   ", "Bruce, Ann", "Bruce\nAnn"])
    func renameIsRefusedForTextThatIsNotOneName(text: String) {
        let model = NameListEditorModel()
        model.beginRename("Bruce")
        model.renaming?.text = text
        #expect(model.renaming?.canChange == false)
        var names = ["Bruce"]
        #expect(model.renameHere(names: &names) == false)
        #expect(names == ["Bruce"])
    }

    @Test func changeHereOnlyRenamesOnlyThisList() {
        let model = NameListEditorModel()
        var names = ["Bruce", "Rayna Gellert"]
        model.beginRename("Bruce")
        model.renaming?.text = "  Bruce  Molsky "
        #expect(model.renameHere(names: &names))
        #expect(names == ["Bruce Molsky", "Rayna Gellert"])
        #expect(model.renaming == nil)
    }

    /// Renaming into a name the list holds keeps one copy, in the first position either held.
    @Test func renameIntoANameTheListHoldsKeepsOneCopy() {
        let model = NameListEditorModel()
        var names = ["Ann", "Bruce", "Rayna Gellert"]
        model.beginRename("Rayna Gellert")
        model.renaming?.text = "bruce"
        model.renameHere(names: &names)
        #expect(names == ["Ann", "Bruce"])
    }

    @Test func changeEverywhereRenamesEveryRecordingAndRefreshesTheIndex() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", playerNames: ["Bruce"]))
            try writer.put(Recording(id: "r2", tuneID: nil, source: "microphone", playerNames: ["Bruce", "Ann"]))
        }
        let model = NameListEditorModel()
        await model.loadIndex(from: store)
        #expect(model.index.map(\.name).sorted() == ["Ann", "Bruce"])

        model.beginRename("Bruce")
        model.renaming?.text = "Bruce Molsky"
        let names = await model.renameEverywhere(["Bruce", "Ed Haley"], commands: commands, store: store)

        #expect(names == ["Bruce Molsky", "Ed Haley"])
        #expect(model.renaming == nil)
        let second = try await store.read { db in try Recording.fetchOne(db, key: "r2") }
        #expect(second?.playerNames == ["Bruce Molsky", "Ann"])
        #expect(model.index.map(\.name).sorted() == ["Ann", "Bruce Molsky"])
    }

    @Test func aFailedChangeEverywhereSaysSoAndKeepsTheList() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = NameListEditorModel()
        model.beginRename("Bruce")
        model.renaming?.text = "Bruce Molsky"
        try store.close()
        let names = await model.renameEverywhere(["Bruce"], commands: Commands(store: store), store: store)
        #expect(names == nil)
        #expect(model.failure != nil)
        #expect(model.renaming == nil)
    }
}

/// The name editor's words are the web's words.
struct NamesCopyWebTests {
    private static let path = "web/src/features/names/namesCopy.ts"

    @Test func theNameWordsMatchTheWeb() throws {
        try expectMatchesWeb(
            Self.path,
            [
                ("NAME_LABEL", NamesCopy.nameLabel),
                ("NAME_PLACEHOLDER", NamesCopy.namePlaceholder),
                ("NAME_HELP", NamesCopy.nameHelp),
                ("USED_BEFORE", NamesCopy.usedBefore),
                ("MATCHES", NamesCopy.matches),
                ("CHANGE_EVERYWHERE", NamesCopy.changeEverywhere),
                ("CHANGE_HERE_ONLY", NamesCopy.changeHereOnly),
                ("EVERYWHERE_NOTE", NamesCopy.everywhereNote),
            ])
        let showAll = try #require(try webTemplate("showAllNames", in: Self.path))
        #expect(NamesCopy.showAllNames(12) == showAll.replacing("${n}", with: "12"))
        let templates: [(name: String, value: String)] = [
            ("addName", NamesCopy.addName("${text}")),
            ("removeName", NamesCopy.removeName("${name}")),
            ("renameTitle", NamesCopy.renameTitle("${name}")),
            ("mergeNote", NamesCopy.mergeNote("${name}")),
        ]
        for (name, value) in templates {
            #expect(try webTemplate(name, in: Self.path) == value, "\(name)")
        }
    }
}
