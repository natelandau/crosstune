import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import GRDB
import Observation
import os

/// The words of the actions a selection offers.
public enum BulkActionText {
    public static let status = TuneFieldLabels.status
    public static let setStatus = "Set Status"
    public static let edit = TuneRowActions.edit
    @MainActor public static let addToList = TuneScreen.addToList
    public static let more = "More"

    /// The bulk edit sheet's title: "Edit 3 Tunes".
    public static func editTitle(_ count: Int) -> String {
        "Edit \(CatalogSearch.tunesTitleCase(count))"
    }

    /// "Archive 3 Tunes" or "Unarchive 3 Tunes".
    public static func archive(_ archived: Bool, count: Int) -> String {
        "\(TuneRowActions.archiveLabel(archived: !archived)) \(CatalogSearch.tunesTitleCase(count))"
    }

    /// "Remove 3 from List".
    public static func remove(_ count: Int) -> String {
        "Remove \(groupedThousands(count)) from List"
    }

    /// "Delete 3 Tunes".
    public static func delete(_ count: Int) -> String {
        "Delete \(CatalogSearch.tunesTitleCase(count))"
    }

    // MARK: What happened, for the undo banner

    /// "Set 3 tunes to Known".
    public static func statusSet(_ status: String, count: Int) -> String {
        "Set \(CatalogSearch.tunes(count)) to \(StatusStyle.label(status))"
    }

    /// "Archived 3 tunes" or "Unarchived 3 tunes".
    public static func archived(_ archived: Bool, count: Int) -> String {
        "\(TuneRowActions.archiveLabel(archived: !archived))d \(CatalogSearch.tunes(count))"
    }

    /// "Removed 3 tunes from Tuesday session".
    public static func removed(_ count: Int, from list: String) -> String {
        "Removed \(CatalogSearch.tunes(count)) from \(list)"
    }

    /// "Edited 3 tunes".
    public static func edited(_ count: Int) -> String {
        "Edited \(CatalogSearch.tunes(count))"
    }

    public static let undoFailed = "The change could not be undone."

    /// "Added 3 tunes to Waltzes", or "Created Waltzes with 3 tunes" for a new list.
    public static func added(_ addition: ListAddition) -> String {
        addition.created
            ? "Created \(addition.listName) with \(CatalogSearch.tunes(addition.added))"
            : "Added \(CatalogSearch.tunes(addition.added)) to \(addition.listName)"
    }
}

/// The delete confirmation for a selection, read when Delete is pressed.
public struct BulkDeleteQuestion: Identifiable, Sendable {
    public let id = UUID()
    public let title: String
    public let message: String
    /// The button that deletes the tunes and keeps their recordings.
    public let button: String
    /// The recordings the delete can remove when the musician chooses, held split parents left out.
    public let deletableRecordings: Int
    /// The button that also deletes the recordings, nil when none can go.
    public let optionButton: String?
    /// The user tunes the delete takes.
    public let userTuneIDs: [String]
    /// The same tunes by tune, which the detail column names.
    public let tuneIDs: Set<String>
}

/// What a selection can do to its tunes, and the one place each action is defined: what it
/// writes, what the banner says, and how it is undone. Every action but delete applies at once
/// and shows its undo in a banner and through the system undo manager; delete asks first and
/// shows nothing, because the recordings it takes cannot come back. A failure keeps the
/// selection, so the action can be tried again. A failed undo shows in the window's alert, since
/// it can land after the screen has gone.
@MainActor
@Observable
public final class BulkActions: BulkActionRunner {
    /// The last failed action outside the edit sheet, cleared by the next.
    public internal(set) var failure: String?
    /// The last failed save of the edit sheet, which stays open with it.
    public private(set) var editFailure: String?
    public internal(set) var isPending = false
    @ObservationIgnored var isOnScreen = true
    /// Whether the open edit sheet's edit has saved.
    public private(set) var isEditSaved = false
    /// The last action's undo, for the banner.
    public var undoBannerItem: UndoBannerItem?
    /// The window's undo manager, which carries each action's undo for Command-Z, the Edit menu,
    /// and shake.
    @ObservationIgnored public weak var undoManager: UndoManager?

    let store: CrosstuneStore
    private let analytics: AnalyticsClient
    let failures: FailureAlerts?
    static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "bulk")

    public init(
        store: CrosstuneStore, analytics: AnalyticsClient = .noop, failures: FailureAlerts? = nil
    ) {
        self.store = store
        self.analytics = analytics
        self.failures = failures
    }

    /// Sets every tune's status.
    public func setStatus(_ status: String, of entries: [CatalogEntry]) async -> Bool {
        let ids = entries.map(\.userTune.id)
        let patch = BulkPatch(userTune: BulkUserTunePatch(status: .value(status)))
        return await run { commands in
            let snapshots = try await commands.updateTunes(ids, patch: patch)
            analytics.send(.bulkEditApplied(action: .status, count: ids.count, fieldsChanged: patch.fields))
            return BulkUndoable(
                message: BulkActionText.statusSet(status, count: ids.count), actionName: BulkActionText.setStatus
            ) {
                try await $0.restoreFields(snapshots)
            } redo: {
                try await $0.updateTunes(ids, patch: patch)
            }
        }
    }

    /// Archives or unarchives the tunes not already so.
    public func setArchived(_ archived: Bool, _ entries: [CatalogEntry]) async -> Bool {
        let ids = entries.filter { $0.isArchived != archived }.map(\.userTune.id)
        guard !ids.isEmpty else { return false }
        return await run { commands in
            let snapshots = try await commands.setArchivedMany(ids, archived: archived)
            analytics.send(.bulkEditApplied(action: .archive, count: ids.count, fieldsChanged: nil, archived: archived))
            return BulkUndoable(
                message: BulkActionText.archived(archived, count: ids.count),
                actionName: BulkActionText.archive(archived, count: ids.count)
            ) {
                try await $0.restoreFields(snapshots)
            } redo: {
                try await $0.setArchivedMany(ids, archived: archived)
            }
        }
    }

    /// Takes list items out of the list named `listName`.
    public func remove(itemIDs: [String], from listName: String, listID: String) async -> Bool {
        guard !itemIDs.isEmpty else { return false }
        return await run { commands in
            let removed = try await commands.removeTunesFromList(itemIDs)
            analytics.send(.tunesRemovedFromList(listID: listID, count: removed.count))
            return BulkUndoable(
                message: BulkActionText.removed(removed.count, from: listName),
                actionName: BulkActionText.remove(removed.count)
            ) {
                try await $0.restoreListItems(removed)
            } redo: {
                try await $0.removeTunesFromList(removed)
            }
        }
    }

    /// Writes the edit sheet's patch over every tune. On failure the reason is in
    /// ``editFailure``, for the sheet still holding the musician's work.
    public func edit(_ entries: [CatalogEntry], patch: BulkPatch) async -> Bool {
        editFailure = nil
        let ids = entries.map(\.userTune.id)
        return await run(failure: \.editFailure) { commands in
            let snapshots = try await commands.updateTunes(ids, patch: patch)
            analytics.send(.bulkEditApplied(action: .edit, count: ids.count, fieldsChanged: patch.fields))
            return BulkUndoable(
                message: BulkActionText.edited(ids.count), actionName: BulkActionText.editTitle(ids.count)
            ) {
                try await $0.restoreFields(snapshots)
            } redo: {
                try await $0.updateTunes(ids, patch: patch)
            }
        }
    }

    /// Saves the edit sheet: writes its patch when a row changes something. With nothing edited
    /// there is nothing to write, and the sheet closes as after a save. Once an edit saves, a
    /// second save before the sheet opens again writes nothing and returns false, so a press
    /// while the sheet closes never writes the patch twice.
    public func save(_ entries: [CatalogEntry], form: BulkEditForm) async -> Bool {
        guard !isEditSaved else { return false }
        guard form.isEdited else { return true }
        isEditSaved = await edit(entries, patch: form.patch)
        return isEditSaved
    }

    /// Readies the edit sheet as it opens: no failed save's reason, and nothing saved yet.
    public func beginEditing() {
        editFailure = nil
        isEditSaved = false
    }

    /// Shows the undo of a pick the list picker made, which ran its own write so a failure could
    /// stay in the picker.
    public func added(_ addition: ListAddition) {
        failure = nil
        let current = LatestAddition(addition)
        showUndo(
            BulkUndoable(message: BulkActionText.added(addition), actionName: BulkActionText.addToList) {
                try await current.value.undo(with: $0)
            } redo: {
                current.value = try await current.value.redo(with: $0)
            })
    }

    /// The question to ask before deleting the tunes, naming what goes with them and what can go
    /// by choice. Read as it is asked, since it only has to be right for that moment.
    public func deleteQuestion(_ entries: [CatalogEntry]) async -> BulkDeleteQuestion? {
        guard !entries.isEmpty, !isPending else { return nil }
        let tuneIDs = Array(Set(entries.map(\.tune.id)))
        let files: [RecordingFile?]
        do {
            files = try await store.read { db in try Self.recordingFiles(db, tuneIDs: tuneIDs) }
        } catch {
            Self.logger.warning("Could not read the recordings a delete takes: \(error)")
            say(error, in: \.failure)
            return nil
        }
        let only = entries.count == 1 ? entries.first : nil
        return BulkDeleteQuestion(
            title: only.map { DeleteTuneMessage.title(for: $0.tune.title) }
                ?? DeleteTuneMessage.title(tuneCount: entries.count),
            message: DeleteTuneMessage.message(tuneCount: entries.count, recordingFiles: files),
            button: DeleteTuneMessage.keepButton(tuneCount: entries.count), deletableRecordings: files.count,
            optionButton: DeleteTuneMessage.deleteRecordingsButton(
                tuneCount: entries.count, recordingCount: files.count),
            userTuneIDs: entries.map(\.userTune.id), tuneIDs: Set(tuneIDs))
    }

    /// Deletes the tunes the question named, with their recordings when the musician chose
    /// `deleteRecordings`. There is nothing to undo.
    public func delete(_ question: BulkDeleteQuestion, deleteRecordings: Bool) async -> Bool {
        let ids = question.userTuneIDs
        return await run { commands in
            try await commands.deleteTunes(ids, deleteRecordings: deleteRecordings)
            analytics.send(.bulkEditApplied(action: .delete, count: ids.count, fieldsChanged: nil))
            return nil
        }
    }

    /// The local file of each recording a delete of the tunes can remove, nil where this device
    /// has none. A split parent a waiting piece still plays from is left out.
    nonisolated static func recordingFiles(_ db: Database, tuneIDs: [String]) throws -> [RecordingFile?] {
        let kept = try RecordingLimits.keptByTuneDelete(db, tuneIDs: tuneIDs)
        let recordings = try Recording.filter(tuneIDs.contains(Recording.CodingKeys.tuneID))
            .filter(Recording.CodingKeys.deletedAt == nil).fetchAll(db)
            .filter { !kept.contains($0.id) }
        let files = try RecordingFile.fetchAll(db, keys: recordings.map(\.id))
        let byID = Dictionary(files.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return recordings.map { byID[$0.id] }
    }
}

/// A selection's actions: one write at a time, the reason the last one failed, and the undo of
/// the last one that landed.
@MainActor
protocol BulkActionRunner: AnyObject {
    var store: CrosstuneStore { get }
    var isPending: Bool { get set }
    var failure: String? { get set }
    /// False once the screen that draws ``failure`` has gone, which ends this runner's use there.
    var isOnScreen: Bool { get set }
    var undoBannerItem: UndoBannerItem? { get set }
    var undoManager: UndoManager? { get set }
    /// The window's alert, for a failed undo or redo, and for any failure once the screen has gone.
    var failures: FailureAlerts? { get }

    init(store: CrosstuneStore, analytics: AnalyticsClient, failures: FailureAlerts?)
}

extension BulkActionRunner {
    /// Runs `write` unless another is under way, then offers its undo. A failure's reason lands
    /// in `keyPath`, or in the window's alert once the screen has gone, and the selection stays so
    /// it can be tried again.
    func run(
        failure keyPath: ReferenceWritableKeyPath<Self, String?> = \.failure,
        _ write: (Commands) async throws -> BulkUndoable?
    ) async -> Bool {
        guard !isPending else { return false }
        isPending = true
        failure = nil
        defer { isPending = false }
        do {
            if let undoable = try await write(Commands(store: store)) { showUndo(undoable) }
            return true
        } catch {
            BulkActions.logger.warning("A bulk action failed: \(error)")
            say(error, in: keyPath)
            return false
        }
    }

    func say(_ error: any Error, in keyPath: ReferenceWritableKeyPath<Self, String?>) {
        if isOnScreen {
            self[keyPath: keyPath] = failureMessage(error)
        } else {
            failures?.report(failureMessage(error))
        }
    }

    /// Shows the banner and registers the same undo with the undo manager. Whichever is used
    /// first withdraws the other, so one action is never undone twice: the banner withdraws the
    /// registered undo, and the undo manager's run takes the banner down. The undo and redo
    /// writes hold only the store and the window's alert, so they still run, and say a failure,
    /// after the screen that made the action has gone.
    func showUndo(_ undoable: BulkUndoable) {
        let chain = UndoChain(store: store, failures: failures)
        let manager = undoManager
        let shown = UndoBannerItem(message: undoable.message) {
            manager?.removeAllActions(withTarget: chain)
            chain.undo(undoable)
        }
        let shownID = shown.id
        registerUndo(undoable, chain: chain, manager: manager) { [weak self] in
            if self?.undoBannerItem?.id == shownID { self?.undoBannerItem = nil }
        }
        undoBannerItem = shown
    }
}

/// An action that landed: what the banner says, the undo menu's name for it, its undo, and the
/// redo that makes it again.
struct BulkUndoable {
    let message: String
    let actionName: String
    let undo: @MainActor (Commands) async throws -> Void
    let redo: @MainActor (Commands) async throws -> Void
}

/// Registers the undo, which registers the redo as it runs, which registers the undo again, so
/// the menu steps back and forth through the action.
@MainActor
private func registerUndo(
    _ undoable: BulkUndoable, chain: UndoChain, manager: UndoManager?, onUndo: @escaping @MainActor () -> Void = {}
) {
    manager?.registerUndo(withTarget: chain) { [weak manager] _ in
        MainActor.assumeIsolated {
            onUndo()
            chain.undo(undoable)
            manager?.registerUndo(withTarget: chain) { [weak manager] _ in
                MainActor.assumeIsolated {
                    chain.redo(undoable)
                    registerUndo(undoable, chain: chain, manager: manager)
                }
            }
            manager?.setActionName(undoable.actionName)
        }
    }
    manager?.setActionName(undoable.actionName)
}

/// Runs one action's undos and redos one after another, in the order they were asked for, so a
/// quick undo then redo never lands out of order. The target the action is registered against,
/// so it can be withdrawn on its own. The undo manager does not retain a target, so the
/// registered handlers hold it.
@MainActor
private final class UndoChain {
    private let store: CrosstuneStore
    private let failures: FailureAlerts?
    private var last: Task<Void, Never>?

    init(store: CrosstuneStore, failures: FailureAlerts?) {
        self.store = store
        self.failures = failures
    }

    func undo(_ undoable: BulkUndoable) {
        run(undoable.undo, failure: BulkActionText.undoFailed)
    }

    func redo(_ undoable: BulkUndoable) {
        run(undoable.redo)
    }

    /// - Parameter failure: What the alert says when the step fails, or nil for the error's own words.
    private func run(_ step: @escaping @MainActor (Commands) async throws -> Void, failure: String? = nil) {
        let previous = last
        last = Task { @MainActor [store, failures] in
            await previous?.value
            do {
                try await step(Commands(store: store))
            } catch {
                BulkActions.logger.warning("An undo or redo failed: \(error)")
                failures?.report(failure ?? failureMessage(error))
            }
        }
    }
}

/// The list pick as it is now, which a redo that makes the list again replaces.
@MainActor
private final class LatestAddition {
    var value: ListAddition

    init(_ value: ListAddition) {
        self.value = value
    }
}

extension BulkPatch {
    /// The names of the fields this patch writes, in the order ``TuneField`` lists them.
    var fields: [TuneField] {
        var fields: Set<TuneField> = []
        if !userTune.status.isKeep { fields.insert(.status) }
        if !tune.key.isKeep { fields.insert(.key) }
        if !tune.modes.isKeep { fields.insert(.mode) }
        if tunings.values.contains(where: { !$0.isKeep }) { fields.insert(.tuning) }
        if !tune.genre.isKeep { fields.insert(.genre) }
        if !tune.tuneType.isKeep { fields.insert(.tuneType) }
        if !tune.timeSignature.isKeep { fields.insert(.timeSignature) }
        if !tune.partStructure.isKeep { fields.insert(.partStructure) }
        if tune.composerNames != nil { fields.insert(.composer) }
        if !tune.isCrooked.isKeep { fields.insert(.isCrooked) }
        if !tune.lyrics.isKeep { fields.insert(.lyrics) }
        if userTune.learnedFromNames != nil { fields.insert(.learnedFrom) }
        if !userTune.learnedOn.isKeep { fields.insert(.learnedOn) }
        return TuneField.allCases.filter(fields.contains)
    }
}
