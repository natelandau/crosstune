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

    /// The iPhone and iPad field reports a paste as one, so a paste is every name it holds even
    /// when it leaves the field one character longer, as one over a selected name can.
    @Test func aReportedPasteWithABreakAddsEveryName() {
        let model = NameListEditorModel()
        var names: [String] = []
        model.setText("Bruce Molsky", names: &names)
        let handled = model.paste("Ed Haley, Ann", giving: "Ed Haley, Ann", names: &names)
        #expect(handled)
        #expect(names == ["Ed Haley", "Ann"])
        #expect(model.text.isEmpty)
    }

    /// A paste with no break is text like any typed, left for the field to insert.
    @Test func aReportedPasteWithNoBreakIsLeftToTheField() {
        let model = NameListEditorModel()
        var names: [String] = []
        model.setText("Ed", names: &names)
        #expect(!model.paste(" Haley", giving: "Ed Haley", names: &names))
        #expect(names.isEmpty)
        #expect(model.text == "Ed")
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
        #expect(model.text == "One Too Many", "a name that did not fit stays in the field")
    }

    @Test func onlyTextASaveWouldAddIsPending() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky"]
        model.setText("  ", names: &names)
        #expect(model.addsPendingName(to: names) == false, "spaces add no name")
        model.setText("bruce molsky", names: &names)
        #expect(model.addsPendingName(to: names) == false, "the list holds the name")
        model.setText("Rayna Gellert", names: &names)
        #expect(model.addsPendingName(to: names))
        let full = (1...NameListEditorModel.maxNames).map { "Player \($0)" }
        #expect(model.addsPendingName(to: full) == false, "a full list takes no more")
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

    // MARK: - Announcements

    @Test func backspaceAnnouncesTheSelectionThenTheRemoval() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky", "Rayna Gellert"]
        #expect(model.announcement == nil)
        model.deleteBackward(names: &names)
        #expect(model.announcement?.text == NamesCopy.nameSelected("Rayna Gellert"))
        let selected = model.announcement
        model.deleteBackward(names: &names)
        #expect(model.announcement?.text == NamesCopy.nameRemoved("Rayna Gellert"))
        #expect(model.announcement != selected)
    }

    @Test func theRemoveButtonAnnouncesTheRemoval() {
        let model = NameListEditorModel()
        var names = ["Bruce Molsky", "Rayna Gellert"]
        model.remove("Bruce Molsky", names: &names)
        #expect(model.announcement?.text == NamesCopy.nameRemoved("Bruce Molsky"))
    }

    @Test func removingTheSameNameTwiceAnnouncesBothTimes() {
        let model = NameListEditorModel()
        var names = ["Ed"]
        model.remove("Ed", names: &names)
        let first = model.announcement
        names = ["Ed"]
        model.remove("Ed", names: &names)
        #expect(model.announcement?.text == first?.text)
        #expect(model.announcement != first)
    }

    @Test func backspaceOnAnEmptyListOrWithTextAnnouncesNothing() {
        let model = NameListEditorModel()
        var names: [String] = []
        model.deleteBackward(names: &names)
        names = ["Ed"]
        model.setText("A", names: &names)
        model.deleteBackward(names: &names)
        #expect(model.announcement == nil)
    }

    @Test func aListAtTheLimitIsFull() {
        let model = NameListEditorModel()
        let names = (1...NameListEditorModel.maxNames).map { "Player \($0)" }
        #expect(model.isFull(names))
        #expect(model.isFull(Array(names.dropLast())) == false)
    }

    @Test func aFullListTakesNoTypingButBackspaceStillSelects() {
        let model = NameListEditorModel()
        var names = (1...NameListEditorModel.maxNames).map { "Player \($0)" }
        model.setText("Ed", names: &names)
        #expect(model.text.isEmpty)
        model.setText("Ed, Al", names: &names)
        #expect(model.text.isEmpty)
        #expect(names.count == NameListEditorModel.maxNames)
        #expect(model.deleteBackward(names: &names))
        #expect(model.selectedName == names.last)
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
        #expect(all.heading == .allNames)
        #expect(
            all.names == [
                "Alice Gerrard", "Bruce Molsky", "Henry Reed", "Melvin Wine", "Rayna Gellert", "Tommy Jarrell",
            ])
        #expect(all.showAllCount == nil)
    }

    @Test(arguments: [true, false])
    func theEditorOpensOnUsedBeforeAfterShowAll(saves: Bool) {
        let model = NameListEditorModel(
            index: index(["Bruce Molsky", "Ed Haley", "Rayna Gellert", "Tommy Jarrell", "Henry Reed", "Alice Gerrard"]))
        model.showsAllNames = true
        var names: [String] = []
        if saves { model.commitPending(names: &names) } else { model.discardPending() }
        #expect(model.suggestions(excluding: names).heading == .usedBefore)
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

    /// A name the field always suggests, as Composer suggests Traditional: last in Used Before when
    /// the library holds no name like it, else once as the library spells it; among the matches
    /// and All Names by the usual rules; never while the list holds it.
    @Test(
        arguments: [
            (
                ["Melvin Wine", "Henry Reed", "Ed Haley", "Clyde Davenport", "Bruce Molsky", "Alice Gerrard"],
                [String](), "", false, NameSuggestions.Heading.usedBefore,
                ["Melvin Wine", "Henry Reed", "Ed Haley", "Clyde Davenport", "Bruce Molsky", "Traditional"], 7
            ),
            (["traditional", "Ed Haley"], [], "", false, .usedBefore, ["traditional", "Ed Haley"], nil),
            (["Ed Haley", "Trad Jazz Band"], [], "trad", false, .matches, ["Trad Jazz Band", "Traditional"], nil),
            (["Ed Haley"], [], "", true, .allNames, ["Ed Haley", "Traditional"], nil),
            (["Ed Haley"], ["Traditional"], "", false, .usedBefore, ["Ed Haley"], nil),
        ] as [([String], [String], String, Bool, NameSuggestions.Heading, [String], Int?)])
    func offersANameTheFieldAlwaysSuggests(
        stored: [String], listed: [String], typed: String, showsAll: Bool, heading: NameSuggestions.Heading,
        offered: [String], showAllCount: Int?
    ) {
        let model = NameListEditorModel(index: index(stored), alwaysSuggested: [TuneSuggestions.traditional])
        var names = listed
        model.setText(typed, names: &names)
        model.showsAllNames = showsAll
        let suggestions = model.suggestions(excluding: names)
        #expect(suggestions.heading == heading)
        #expect(suggestions.names == offered)
        #expect(suggestions.showAllCount == showAllCount)
    }

    @Test func typingTraditionalOffersNoAddRow() {
        let model = NameListEditorModel(alwaysSuggested: [TuneSuggestions.traditional])
        var names: [String] = []
        model.setText("traditional", names: &names)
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

    @Test func renameNotesWhereTheNameIsUsed() throws {
        let model = NameListEditorModel(index: index(["Bruce Molsky", "Rayna Gellert"]))
        let usage = try #require(NamesCopy.usedOn(recordings: 1, tunes: 0))
        model.beginRename("Bruce Molsky", in: ["Bruce Molsky", "Ed Haley"])
        #expect(model.renaming?.title == NamesCopy.renameTitle("Bruce Molsky"))
        #expect(model.renaming?.text == "Bruce Molsky")
        #expect(model.renaming?.note == "\(usage) \(NamesCopy.everywhereNote)")
        model.renaming?.text = "rayna gellert"
        #expect(model.renaming?.note == "\(usage) \(NamesCopy.mergeNote("Rayna Gellert"))")
        // A name only this list holds is a merge too.
        model.renaming?.text = "ed haley"
        #expect(model.renaming?.note == "\(usage) \(NamesCopy.mergeNote("Ed Haley"))")
        // A change of case is the same name, not a merge.
        model.renaming?.text = "BRUCE MOLSKY"
        #expect(model.renaming?.note == "\(usage) \(NamesCopy.everywhereNote)")
    }

    /// A zero count is left out, and a name used nowhere yet has no usage sentence.
    @Test(arguments: [
        (12, 3, "Used on 12 recordings and 3 tunes."),
        (1, 1, "Used on 1 recording and 1 tune."),
        (2, 0, "Used on 2 recordings."),
        (0, 3, "Used on 3 tunes."),
        (0, 1, "Used on 1 tune."),
    ])
    func theUsageLeavesOutAZeroCount(recordings: Int, tunes: Int, expected: String) {
        #expect(NamesCopy.usedOn(recordings: recordings, tunes: tunes) == expected)
    }

    @Test func aNameUsedNowhereHasANoteOnlyForAMerge() {
        let model = NameListEditorModel()
        model.beginRename("Bruce", in: ["Bruce", "Ann"])
        #expect(model.renaming?.note == nil)
        model.renaming?.text = "ann"
        #expect(model.renaming?.note == NamesCopy.mergeNote("Ann"))
    }

    @Test(arguments: [
        "", "   ", "Bruce, Ann", "Bruce\nAnn", String(repeating: "a", count: NameListEditorModel.maxNameLength + 1),
    ])
    func renameIsRefusedForTextThatIsNotOneName(text: String) {
        let model = NameListEditorModel()
        model.beginRename("Bruce", in: ["Bruce"])
        model.renaming?.text = text
        #expect(model.renaming?.canChange == false)
        var names = ["Bruce"]
        #expect(model.renameHere(names: &names) == false)
        #expect(names == ["Bruce"])
    }

    @Test func changeHereOnlyRenamesOnlyThisList() {
        let model = NameListEditorModel()
        var names = ["Bruce", "Rayna Gellert"]
        model.beginRename("Bruce", in: names)
        model.renaming?.text = "  Bruce  Molsky "
        #expect(model.renameHere(names: &names))
        #expect(names == ["Bruce Molsky", "Rayna Gellert"])
        #expect(model.renaming == nil)
    }

    /// Renaming into a name the list holds keeps one copy, in the first position either held.
    @Test func renameIntoANameTheListHoldsKeepsOneCopy() {
        let model = NameListEditorModel()
        var names = ["Ann", "Bruce", "Rayna Gellert"]
        model.beginRename("Rayna Gellert", in: names)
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

        model.beginRename("Bruce", in: ["Bruce", "Ed Haley"])
        model.renaming?.text = "Bruce Molsky"
        let rename = try #require(model.takeRename())
        // The alert closes as the button is pressed, before the rename runs.
        #expect(model.renaming == nil)
        #expect(await model.renameEverywhere(rename, commands: commands, store: store))

        // Applied to the list as it is once the rename ends.
        #expect(rename.applied(to: ["Bruce", "Ed Haley", "Ann"]) == ["Bruce Molsky", "Ed Haley", "Ann"])
        let second = try await store.read { db in try Recording.fetchOne(db, key: "r2") }
        #expect(second?.playerNames == ["Bruce Molsky", "Ann"])
        #expect(model.index.map(\.name).sorted() == ["Ann", "Bruce Molsky"])
    }

    @Test func aFailedChangeEverywhereSaysSoAndKeepsTheList() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = NameListEditorModel()
        model.beginRename("Bruce", in: ["Bruce"])
        model.renaming?.text = "Bruce Molsky"
        try store.close()
        let rename = try #require(model.takeRename())
        #expect(await model.renameEverywhere(rename, commands: Commands(store: store), store: store) == false)
        #expect(model.failure != nil)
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
                ("ALL_NAMES", NamesCopy.allNames),
                ("CHANGE_EVERYWHERE", NamesCopy.changeEverywhere),
                ("CHANGE_HERE_ONLY", NamesCopy.changeHereOnly),
                ("EVERYWHERE_NOTE", NamesCopy.everywhereNote),
                ("NO_NAMES", NamesCopy.noNames),
                ("LIST_FULL", NamesCopy.listFull),
            ])
        let showAll = try #require(try webTemplate("showAllNames", in: Self.path))
        #expect(NamesCopy.showAllNames(12) == showAll.replacing("${formatCount(count)}", with: "12"))
        let templates: [(name: String, value: String)] = [
            ("addName", NamesCopy.addName("${text}")),
            ("removeName", NamesCopy.removeName("${name}")),
            ("renameTitle", NamesCopy.renameTitle("${name}")),
            ("mergeNote", NamesCopy.mergeNote("${name}")),
            ("nameSelected", NamesCopy.nameSelected("${name}")),
            ("nameRemoved", NamesCopy.nameRemoved("${name}")),
        ]
        for (name, value) in templates {
            #expect(try webTemplate(name, in: Self.path) == value, "\(name)")
        }
    }
}
