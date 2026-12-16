import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import GRDB
import Observation
import os

/// What the name editor offers under its field.
struct NameSuggestions: Equatable {
    enum Heading: Equatable {
        case usedBefore
        case matches
    }

    var heading: Heading
    /// The typed text, tidied, for the Add row that leads the list while it is not a name yet.
    var addText: String?
    var names: [String]
    /// How many names the Show All row lists, or nil when the row does not show.
    var showAllCount: Int?

    var isEmpty: Bool { addText == nil && names.isEmpty }
}

/// A rename the Rename alert is asking about.
struct NameRenameDraft: Equatable {
    /// The name as the list holds it.
    let original: String
    /// The new spelling as typed.
    var text: String
    /// Where `original` is used, from the name index.
    let recordings: Int
    let tunes: Int
    /// Every name the library holds, as the alert opened.
    let knownNames: [String]

    var title: String { NamesCopy.renameTitle(original) }

    /// The typed text as one tidied name, or nil when it is blank or holds a break, which would
    /// remove the name or turn it into several.
    var newName: String? {
        let tidied = Names.tidy([text])
        return tidied.count == 1 ? tidied[0] : nil
    }

    /// Whether Change Everywhere and Change Here Only can act.
    var canChange: Bool { newName != nil }

    /// Another name the new spelling folds to, which Change Everywhere would merge into. A
    /// change of case or accents alone is the same name, not a merge.
    var mergesInto: String? {
        guard let newName, !Names.same(newName, original) else { return nil }
        return knownNames.first { Names.same($0, newName) }
    }

    var note: String {
        let usage = NamesCopy.usedOn(recordings: recordings, tunes: tunes)
        return usage + " " + (mergesInto.map(NamesCopy.mergeNote) ?? NamesCopy.everywhereNote)
    }
}

/// The name editor's behavior: the Name field's text, the capsule Backspace selects, the
/// suggestions, and the Rename alert. The list itself stays with the caller, passed in to each
/// change, so the editor's draft has one owner.
@MainActor @Observable
final class NameListEditorModel {
    /// The longest name any name field stores.
    nonisolated static let maxNameLength = min(
        Vocabulary.Limits.Recording.playerNames, Vocabulary.Limits.Tune.composerNames,
        Vocabulary.Limits.Tune.learnedFromNames)
    /// The most names any name field stores.
    nonisolated static let maxNames = min(
        Vocabulary.Limits.Recording.playerNamesCount, Vocabulary.Limits.Tune.composerNamesCount,
        Vocabulary.Limits.Tune.learnedFromNamesCount)
    nonisolated static let recentLimit = 5

    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "name-editor")

    /// Every name the library holds, for the suggestions and the rename note.
    var index: [NameUse]
    private(set) var text = ""
    /// The capsule a Backspace on the empty field selected, which the next Backspace removes.
    private(set) var selectedName: String?
    /// True once Show All was chosen, until the person types or adds a name.
    var showsAllNames = false
    var renaming: NameRenameDraft?
    /// What went wrong with the last Change Everywhere, shown beside the field.
    private(set) var failure: String?

    init(index: [NameUse] = []) {
        self.index = index
    }

    // MARK: - The field

    /// Takes the field's new text. A break in it adds the names before it: typed, the text after
    /// the last break stays in the field; pasted, every name goes in. Text longer than a name can
    /// be is cut to fit.
    func setText(_ new: String, names: inout [String]) {
        selectedName = nil
        failure = nil
        if !new.isEmpty { showsAllNames = false }
        let scalars = Array(new.unicodeScalars)
        guard let lastBreak = scalars.lastIndex(where: Self.isBreak) else {
            text = new.cappedCodePoints(Self.maxNameLength)
            return
        }
        // One character more than before is typing; more is a paste.
        let typed = new.count == text.count + 1
        if typed {
            add(String(String.UnicodeScalarView(scalars[..<lastBreak])), to: &names)
            text = String(String.UnicodeScalarView(scalars[(lastBreak + 1)...])).cappedCodePoints(Self.maxNameLength)
        } else {
            add(new, to: &names)
            text = ""
        }
    }

    /// Return in the field: adds what was typed.
    func submit(names: inout [String]) {
        add(text, to: &names)
        text = ""
    }

    /// Adds the text still in the field. Call it as the editor closes and saves, so a name typed
    /// but never added is not lost.
    func commitPending(names: inout [String]) {
        submit(names: &names)
    }

    /// Drops the text still in the field. Call it as the editor closes without saving.
    func discardPending() {
        text = ""
        selectedName = nil
    }

    /// Backspace in the field. With the field empty, selects the last capsule, or removes the one
    /// selected. Returns false when the field has text, which the field deletes itself.
    @discardableResult
    func deleteBackward(names: inout [String]) -> Bool {
        guard text.isEmpty else { return false }
        if let selectedName {
            remove(selectedName, names: &names)
        } else {
            selectedName = names.last
        }
        return true
    }

    func remove(_ name: String, names: inout [String]) {
        names = Names.applying(NameListChange(remove: [name]), to: names)
        if let selectedName, Names.same(selectedName, name) { self.selectedName = nil }
    }

    /// A suggestion or the Add row picked: adds it and empties the field.
    func pick(_ name: String, names: inout [String]) {
        add(name, to: &names)
        text = ""
    }

    // MARK: - Suggestions

    /// The rows under the field for the names in `listed`, which it never offers.
    func suggestions(excluding listed: [String]) -> NameSuggestions {
        let query = Names.tidy([text]).first
        guard let query else {
            let all = NameIndex.all(index, excluding: listed)
            if showsAllNames { return NameSuggestions(heading: .usedBefore, names: all.map(\.name)) }
            let recent = NameIndex.recent(index, excluding: listed, limit: Self.recentLimit)
            return NameSuggestions(
                heading: .usedBefore, names: recent.map(\.name),
                showAllCount: all.count > recent.count ? all.count : nil)
        }
        let isKnown = (index.map(\.name) + listed).contains { Names.same($0, query) }
        return NameSuggestions(
            heading: .matches, addText: isKnown ? nil : query,
            names: NameIndex.matches(index, query: query, excluding: listed).map(\.name))
    }

    // MARK: - Rename

    /// Opens the Rename alert for a capsule's name, filled with that name.
    func beginRename(_ name: String) {
        selectedName = nil
        let use = index.first { Names.same($0.name, name) }
        renaming = NameRenameDraft(
            original: name, text: name, recordings: use?.recordings ?? 0, tunes: use?.tunes ?? 0,
            knownNames: index.map(\.name))
    }

    /// Change Here Only: renames the name in this list alone. Returns false, changing nothing,
    /// when the typed text is not one name.
    @discardableResult
    func renameHere(names: inout [String]) -> Bool {
        guard let renaming, let newName = renaming.newName else { return false }
        names = Names.replacing(renaming.original, with: newName, in: names)
        self.renaming = nil
        return true
    }

    /// Change Everywhere: renames the name in every name field of every recording and tune, then
    /// in `names`, and reads the index again. Returns the renamed list, or nil when the rename
    /// failed, with `failure` saying why.
    func renameEverywhere(_ names: [String], commands: Commands, store: CrosstuneStore?) async -> [String]? {
        guard let draft = renaming, let newName = draft.newName else { return nil }
        renaming = nil
        do {
            try await commands.renameName(draft.original, to: newName)
        } catch {
            Self.logger.error("Could not rename a name everywhere: \(error, privacy: .public)")
            failure = failureMessage(error)
            return nil
        }
        await loadIndex(from: store)
        return Names.replacing(draft.original, with: newName, in: names)
    }

    // MARK: - The index

    /// Reads the name index from `store`. A failed read logs and keeps the index it had, so the
    /// editor still adds and removes names without suggestions.
    func loadIndex(from store: CrosstuneStore?) async {
        guard let store else { return }
        do {
            index = try await store.read(Self.readIndex)
        } catch is CancellationError {
            return
        } catch {
            Self.logger.warning("Could not read the names for suggestions: \(error, privacy: .public)")
        }
    }

    nonisolated static func readIndex(_ db: Database) throws -> [NameUse] {
        NameIndex.build(
            recordings: try Recording.filter(Recording.CodingKeys.deletedAt == nil).fetchAll(db),
            tunes: try Tune.filter(Tune.CodingKeys.deletedAt == nil).fetchAll(db),
            userTunes: try UserTune.filter(UserTune.CodingKeys.deletedAt == nil).fetchAll(db))
    }

    // MARK: - Helpers

    private nonisolated static func isBreak(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "," || scalar == ";" || scalar == "\r" || scalar == "\n"
    }

    /// Adds the names in `raw`, tidied and each cut to a name's length, after the list's own,
    /// never one it already holds, and never past the list's limit.
    private func add(_ raw: String, to names: inout [String]) {
        let added = Names.tidy([raw]).map { $0.cappedCodePoints(Self.maxNameLength) }
        guard !added.isEmpty else { return }
        let next = Names.tidy(names + added)
        names = Array(next.prefix(max(names.count, Self.maxNames)))
        showsAllNames = false
        selectedName = nil
    }
}
