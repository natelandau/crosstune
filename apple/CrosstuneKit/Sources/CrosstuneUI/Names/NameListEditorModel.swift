import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import Observation
import os

/// What the name editor offers under its field.
struct NameSuggestions: Equatable {
    enum Heading: Equatable {
        case usedBefore
        case allNames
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

/// Something VoiceOver says about the list, never shown. The id changes with each one, so the
/// same words said twice still post twice.
struct NameAnnouncement: Equatable {
    let id: Int
    let text: String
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
    /// Every name the library and the list hold, as the alert opened.
    let knownNames: [String]

    var title: String { NamesCopy.renameTitle(original) }

    /// The typed text as one tidied name, or nil when it is blank, holds a break, which would
    /// remove the name or turn it into several, or is longer than a name can be.
    var newName: String? {
        let tidied = Names.tidy([text])
        guard tidied.count == 1, tidied[0].unicodeScalars.count <= NameListEditorModel.maxNameLength else {
            return nil
        }
        return tidied[0]
    }

    /// Whether Change Everywhere and Change Here Only can act.
    var canChange: Bool { newName != nil }

    /// Another name the new spelling folds to, which Change Everywhere would merge into. A
    /// change of case or accents alone is the same name, not a merge.
    var mergesInto: String? {
        guard let newName, !sameText(newName, original) else { return nil }
        return knownNames.first { sameText($0, newName) }
    }

    /// Where the name is used, when anywhere, then what Change Everywhere does. A name used
    /// nowhere has no other rows to fix, so only a merge has a note, and nil means none.
    var note: String? {
        let merge = mergesInto.map(NamesCopy.mergeNote)
        guard let usage = NamesCopy.usedOn(recordings: recordings, tunes: tunes) else { return merge }
        return usage + " " + (merge ?? NamesCopy.everywhereNote)
    }
}

/// A rename the person confirmed: the name as the list held it and its new spelling.
struct NameRename: Equatable, Sendable {
    let from: String
    let to: String

    /// The list with `from` renamed, keeping one copy where the new spelling was there already.
    func applied(to names: [String]) -> [String] {
        Names.replacing(from, with: to, in: names)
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
    /// Names the suggestions offer even when the library holds none like them, such as
    /// Traditional for a composer.
    let alwaysSuggested: [String]
    private(set) var text = ""
    /// The capsule a Backspace on the empty field selected, which the next Backspace removes.
    private(set) var selectedName: String?
    /// True once Show All was chosen, until the person types or adds a name.
    var showsAllNames = false
    var renaming: NameRenameDraft?
    /// What went wrong with the last Change Everywhere, shown beside the field.
    private(set) var failure: String?
    /// The last selection or removal, for the view to post to VoiceOver.
    private(set) var announcement: NameAnnouncement?
    /// How many more names a list can take, given the list as edited. The batch edit sheet
    /// narrows it to what the fullest selected tune can hold.
    @ObservationIgnored var room: ([String]) -> Int = { maxNames - $0.count }

    init(index: [NameUse] = [], alwaysSuggested: [String] = []) {
        self.index = index
        self.alwaysSuggested = alwaysSuggested
    }

    /// The editor of one kind of list of names: a composer's also suggests Traditional.
    static func editing(_ field: NameListField) -> NameListEditorModel {
        NameListEditorModel(alwaysSuggested: field == .composer ? [TuneSuggestions.traditional] : [])
    }

    // MARK: - The field

    /// Takes the field's new text. A break in it adds the names before it: typed, the text after
    /// the last break stays in the field; pasted, every name goes in. Text longer than a name can
    /// be is cut to fit. Names past the list's limit stay in the field, so none is lost unseen.
    func setText(_ new: String, names: inout [String]) {
        setText(new, isPaste: false, names: &names)
    }

    /// A paste into the field, from a field that tells a paste from typing: `pasted`, and the
    /// field's text with it in place. Pasted text with a break is a list, so every name in it is
    /// added, the last one too. Returns false, changing nothing, when `pasted` holds no break, so
    /// the field inserts it as it would typed text.
    @discardableResult
    func paste(_ pasted: String, giving fieldText: String, names: inout [String]) -> Bool {
        guard pasted.unicodeScalars.contains(where: Names.isNameBreak) else { return false }
        setText(fieldText, isPaste: true, names: &names)
        return true
    }

    private func setText(_ new: String, isPaste: Bool, names: inout [String]) {
        // A full list's field takes no typing, as on the web, though Backspace still works.
        if isFull(names) { return }
        selectedName = nil
        failure = nil
        if !new.isEmpty { showsAllNames = false }
        let scalars = Array(new.unicodeScalars)
        guard let lastBreak = scalars.lastIndex(where: Names.isNameBreak) else {
            text = new.cappedCodePoints(Self.maxNameLength)
            return
        }
        // Unless the field said so, one character more than before is typing; more is a paste.
        let typed = !isPaste && new.count == text.count + 1
        if typed {
            let leftover = add(String(String.UnicodeScalarView(scalars[..<lastBreak])), to: &names)
            let rest = String(String.UnicodeScalarView(scalars[(lastBreak + 1)...])).cappedCodePoints(
                Self.maxNameLength)
            text = [leftover, rest].filter { !$0.isEmpty }.joined(separator: ", ")
        } else {
            text = add(new, to: &names)
        }
    }

    /// Whether a save would add the field's text to `names`, so a dismissal would lose it: not
    /// for spaces alone, a name the list holds, or a list already full.
    func addsPendingName(to names: [String]) -> Bool {
        adding(Self.tidiedAddition(text), to: names) != names
    }

    /// Return in the field: adds what was typed, leaving the names that did not fit.
    func submit(names: inout [String]) {
        text = add(text, to: &names)
    }

    /// Adds the text still in the field. Call it as the editor closes and saves, so a name typed
    /// but never added is not lost. A name that did not fit goes with the closed editor.
    func commitPending(names: inout [String]) {
        submit(names: &names)
        text = ""
        endEditing()
    }

    /// Drops the text still in the field. Call it as the editor closes without saving.
    func discardPending() {
        text = ""
        endEditing()
    }

    /// An edit of a list of names that opens on `stored`. A name still typed in the field when the
    /// edit ends is added on a save and dropped on Escape.
    func session(stored: [String]) -> AttributeEditSession<[String]> {
        AttributeEditSession(
            stored: stored,
            willEnd: { [self] names, saves in
                if saves { commitPending(names: &names) } else { discardPending() }
            })
    }

    /// Leaves the editor as a fresh opening finds it: the names used before, no capsule selected,
    /// and no failure, since the host keeps one model across openings.
    private func endEditing() {
        selectedName = nil
        showsAllNames = false
        failure = nil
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
            if let last = names.last { announce(NamesCopy.nameSelected(last)) }
        }
        return true
    }

    func remove(_ name: String, names: inout [String]) {
        names = Names.applying(NameListChange(remove: [name]), to: names)
        if let selectedName, sameText(selectedName, name) { self.selectedName = nil }
        announce(NamesCopy.nameRemoved(name))
    }

    /// Whether `names` holds the most names a list can, so the Name field takes no more.
    func isFull(_ names: [String]) -> Bool { room(names) <= 0 }

    private func announce(_ text: String) {
        announcement = NameAnnouncement(id: (announcement?.id ?? 0) + 1, text: text)
    }

    /// A suggestion or the Add row picked: adds it and empties the field.
    func pick(_ name: String, names: inout [String]) {
        text = add(name, to: &names)
    }

    // MARK: - Suggestions

    /// The rows under the field for the names in `listed`, which it never offers. A name always
    /// suggested that the library lacks follows the names used before, and joins All Names and
    /// the matches as any name does.
    func suggestions(excluding listed: [String]) -> NameSuggestions {
        let excluded = NameIndex.foldedNames(listed)
        let unstored = alwaysSuggested.map { NameUse(name: $0, recordings: 0, tunes: 0, lastUsedAt: .distantPast) }
            .filter { name in !index.contains { $0.foldedName == name.foldedName } }
        let offered = index + unstored
        let query = Names.tidy([text]).first
        guard let query else {
            if showsAllNames {
                return NameSuggestions(
                    heading: .allNames, names: NameIndex.all(offered, excluding: excluded).map(\.name))
            }
            let recent =
                NameIndex.recent(index, excluding: excluded, limit: Self.recentLimit)
                + NameIndex.all(unstored, excluding: excluded)
            let allCount = NameIndex.count(offered, excluding: excluded)
            return NameSuggestions(
                heading: .usedBefore, names: recent.map(\.name),
                showAllCount: allCount > recent.count ? allCount : nil)
        }
        let queryKey = FoldedText(query)
        let isKnown = excluded.contains(queryKey) || offered.contains { $0.foldedName == queryKey }
        return NameSuggestions(
            heading: .matches, addText: isKnown ? nil : query,
            names: NameIndex.matches(offered, query: query, excluding: excluded).map(\.name))
    }

    // MARK: - Rename

    /// Opens the Rename alert for a capsule's name in `names`, filled with that name.
    func beginRename(_ name: String, in names: [String]) {
        selectedName = nil
        let key = FoldedText(name)
        let use = index.first { $0.foldedName == key }
        renaming = NameRenameDraft(
            original: name, text: name, recordings: use?.recordings ?? 0, tunes: use?.tunes ?? 0,
            knownNames: names + index.map(\.name))
    }

    /// Change Here Only: renames the name in this list alone. Returns false, changing nothing,
    /// when the typed text is not one name.
    @discardableResult
    func renameHere(names: inout [String]) -> Bool {
        guard let rename = takeRename() else { return false }
        names = rename.applied(to: names)
        return true
    }

    /// Ends the Rename alert and returns the rename it asked for, or nil, leaving the alert open,
    /// when the typed text is not one name. Call it as a change button is pressed, so the alert
    /// closes at once whatever runs after.
    func takeRename() -> NameRename? {
        guard let draft = renaming, let newName = draft.newName else { return nil }
        renaming = nil
        return NameRename(from: draft.original, to: newName)
    }

    /// Change Everywhere, once ``takeRename()`` took the rename: renames the name in every name
    /// field of every recording and tune, then reads the index again. Returns false when the
    /// rename failed, with `failure` saying why. The caller applies the rename to its list after,
    /// so an edit made while it ran is kept.
    func renameEverywhere(_ rename: NameRename, commands: Commands, store: CrosstuneStore?) async -> Bool {
        do {
            try await commands.renameName(rename.from, to: rename.to)
        } catch {
            Self.logger.error("Could not rename a name everywhere: \(error, privacy: .public)")
            failure = failureMessage(error)
            return false
        }
        await loadIndex(from: store)
        return true
    }

    // MARK: - The index

    /// Reads the name index from `store`. A failed read logs and keeps the index it had, so the
    /// editor still adds and removes names without suggestions.
    func loadIndex(from store: CrosstuneStore?) async {
        await Self.loadIndex(from: store, into: [self])
    }

    /// Reads the name index from `store` once and gives it to every editor in `editors`, so
    /// editors that share a form stay in step for one read. A failed read logs and keeps each
    /// editor's index.
    static func loadIndex(from store: CrosstuneStore?, into editors: [NameListEditorModel]) async {
        guard let store else { return }
        do {
            let index = try await store.read(NameIndex.read)
            for editor in editors { editor.index = index }
        } catch is CancellationError {
            return
        } catch {
            Self.logger.warning("Could not read the names for suggestions: \(error, privacy: .public)")
        }
    }

    // MARK: - Helpers

    /// Adds the names in `raw`, tidied and each cut to a name's length, after the list's own,
    /// never one it already holds, and never past the list's limit. Returns the names that did
    /// not fit, joined for the field.
    private func add(_ raw: String, to names: inout [String]) -> String {
        let added = Self.tidiedAddition(raw)
        guard !added.isEmpty else { return "" }
        names = adding(added, to: names)
        showsAllNames = false
        selectedName = nil
        return added.filter { name in !names.contains { sameText($0, name) } }.joined(separator: ", ")
    }

    /// The names in `raw`, tidied and each cut to a name's length.
    private static func tidiedAddition(_ raw: String) -> [String] {
        Names.tidy([raw]).map { $0.cappedCodePoints(maxNameLength) }
    }

    private func adding(_ added: [String], to names: [String]) -> [String] {
        guard !added.isEmpty else { return names }
        return Array(Names.tidy(names + added).prefix(names.count + max(0, room(names))))
    }
}
