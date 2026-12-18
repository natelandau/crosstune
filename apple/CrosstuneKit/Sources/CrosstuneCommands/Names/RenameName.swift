import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import GRDB

/// How many rows a rename changed. A tune counts once, whether its composers, who it was
/// learned from, or both changed.
public struct NameRenameResult: Sendable, Hashable {
    public var recordings: Int
    public var tunes: Int

    public init(recordings: Int, tunes: Int) {
        self.recordings = recordings
        self.tunes = tunes
    }
}

/// A rename the Rename form prevents, so it carries the refused value and no user-facing copy.
public struct RenameNameError: Error, Equatable, CustomStringConvertible {
    /// The new name as given.
    public let newName: String

    public var description: String {
        "expected the new name to be exactly one name, got \(newName.debugDescription)"
    }
}

extension StoreWriter {
    /// Changes `from` to `to` in the players, composers, and learned-from names of every live
    /// recording, tune, and user tune, so a misspelled name is fixed everywhere at once. A list
    /// that already holds `to` keeps one copy, in the first position either name held. Each
    /// changed row is queued as an ordinary edit, so the rename works offline. Refuses a `to` that
    /// is blank or holds a break, which would remove the name or turn it into several.
    @discardableResult
    public func renameName(_ from: String, to: String, at time: Timestamp = .now) throws -> NameRenameResult {
        guard Names.tidy([to]).count == 1 else { throw RenameNameError(newName: to) }
        let recordings = try renameInEveryRow(
            from, to: to, names: \Recording.playerNames, column: .playerNames,
            set: { $0.setPlayerNames($1) }, at: time)
        let tunes = try renameInEveryRow(
            from, to: to, names: \Tune.composerNames, column: .composerNames,
            set: { $0.setComposerNames($1) }, at: time)
        let userTunes = try renameInEveryRow(
            from, to: to, names: \UserTune.learnedFromNames, column: .learnedFromNames,
            set: { $0.setLearnedFromNames($1) }, at: time)
        let tuneIDs = Set(tunes.map(\.id) + userTunes.map(\.tuneID))
        return NameRenameResult(recordings: recordings.count, tunes: tuneIDs.count)
    }

    /// Renames `from` in one list of names on every live row of `Record` that holds names, and
    /// returns the rows it changed.
    private func renameInEveryRow<Record: SyncedRecord>(
        _ from: String, to: String, names: KeyPath<Record, [String]>,
        column: Record.CodingKeys, set: (inout Record, [String]) -> Void, at time: Timestamp
    ) throws -> [Record] {
        var changed: [Record] = []
        let request = Record.filter(Column("deleted_at") == nil && Column(column.stringValue) != "[]")
        for var row in try request.fetchAll(db) {
            let next = Names.replacing(from, with: to, in: row[keyPath: names])
            guard next != row[keyPath: names] else { continue }
            set(&row, next)
            try put(row, at: time)
            changed.append(row)
        }
        return changed
    }
}

extension Commands {
    /// Changes a name everywhere it is used, in one write. Returns how many recordings and tunes
    /// changed.
    @discardableResult
    public func renameName(_ from: String, to: String, at time: Timestamp = .now) async throws -> NameRenameResult {
        try await store.write { writer in try writer.renameName(from, to: to, at: time) }
    }
}
