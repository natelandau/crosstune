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
        var recordings = 0
        var tuneIDs = Set<String>()
        for var recording in try Recording.filter(Recording.CodingKeys.deletedAt == nil).fetchAll(db) {
            let next = Names.replacing(from, with: to, in: recording.playerNames)
            guard next != recording.playerNames else { continue }
            recording.setPlayerNames(next)
            try put(recording, at: time)
            recordings += 1
        }
        for var tune in try Tune.filter(Tune.CodingKeys.deletedAt == nil).fetchAll(db) {
            let next = Names.replacing(from, with: to, in: tune.composerNames)
            guard next != tune.composerNames else { continue }
            tune.setComposerNames(next)
            try put(tune, at: time)
            tuneIDs.insert(tune.id)
        }
        for var userTune in try UserTune.filter(UserTune.CodingKeys.deletedAt == nil).fetchAll(db) {
            let next = Names.replacing(from, with: to, in: userTune.learnedFromNames)
            guard next != userTune.learnedFromNames else { continue }
            userTune.setLearnedFromNames(next)
            try put(userTune, at: time)
            tuneIDs.insert(userTune.tuneID)
        }
        return NameRenameResult(recordings: recordings, tunes: tuneIDs.count)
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
