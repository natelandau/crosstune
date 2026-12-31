import CrosstuneStore
import Foundation
import GRDB

/// What a screen gathers to create a tune. Values match ``Tune``'s own fields; a field left at
/// its default is stored empty, exactly as an unfilled form control would be.
public struct TuneInput: Sendable {
    public var title: String
    public var alternateTitles: [String]
    public var genre: String?
    public var lyrics: String?
    public var key: String?
    public var tuneType: String?
    public var modes: [String]
    public var composerNames: [String]
    public var tunings: JSONObject
    public var partStructure: String?
    public var timeSignature: String?
    public var isCrooked: Bool

    public init(
        title: String, alternateTitles: [String] = [], genre: String? = nil, lyrics: String? = nil,
        key: String? = nil, tuneType: String? = nil, modes: [String] = [], composerNames: [String] = [],
        tunings: JSONObject = [:], partStructure: String? = nil, timeSignature: String? = nil,
        isCrooked: Bool = false
    ) {
        self.title = title
        self.alternateTitles = alternateTitles
        self.genre = genre
        self.lyrics = lyrics
        self.key = key
        self.tuneType = tuneType
        self.modes = modes
        self.composerNames = composerNames
        self.tunings = tunings
        self.partStructure = partStructure
        self.timeSignature = timeSignature
        self.isCrooked = isCrooked
    }
}

/// What a screen gathers to create the signed-in musician's own row for a tune.
public struct UserTuneInput: Sendable {
    public var status: String
    public var learnedFromNames: [String]
    public var learnedOn: String?
    public var notes: String?

    public init(
        status: String, learnedFromNames: [String] = [], learnedOn: String? = nil, notes: String? = nil
    ) {
        self.status = status
        self.learnedFromNames = learnedFromNames
        self.learnedOn = learnedOn
        self.notes = notes
    }
}

/// A partial edit to a tune. Every field defaults to ``Patch/keep``, so a caller sets only what
/// changed.
public struct TunePatch: Sendable {
    public var title: Patch<String>
    public var alternateTitles: Patch<[String]>
    public var genre: Patch<String?>
    public var lyrics: Patch<String?>
    public var key: Patch<String?>
    public var tuneType: Patch<String?>
    public var modes: Patch<[String]>
    public var composerNames: Patch<[String]>
    public var tunings: Patch<JSONObject>
    public var partStructure: Patch<String?>
    public var timeSignature: Patch<String?>
    public var isCrooked: Patch<Bool>

    public init(
        title: Patch<String> = .keep, alternateTitles: Patch<[String]> = .keep, genre: Patch<String?> = .keep,
        lyrics: Patch<String?> = .keep, key: Patch<String?> = .keep, tuneType: Patch<String?> = .keep,
        modes: Patch<[String]> = .keep, composerNames: Patch<[String]> = .keep, tunings: Patch<JSONObject> = .keep,
        partStructure: Patch<String?> = .keep, timeSignature: Patch<String?> = .keep, isCrooked: Patch<Bool> = .keep
    ) {
        self.title = title
        self.alternateTitles = alternateTitles
        self.genre = genre
        self.lyrics = lyrics
        self.key = key
        self.tuneType = tuneType
        self.modes = modes
        self.composerNames = composerNames
        self.tunings = tunings
        self.partStructure = partStructure
        self.timeSignature = timeSignature
        self.isCrooked = isCrooked
    }

    /// Whether the patch keeps every field. A new field joins this check; `PatchEmptinessTests`
    /// fails until it does.
    public var isEmpty: Bool {
        title.isKeep && alternateTitles.isKeep && genre.isKeep && lyrics.isKeep && key.isKeep && tuneType.isKeep
            && modes.isKeep && composerNames.isKeep && tunings.isKeep && partStructure.isKeep && timeSignature.isKeep
            && isCrooked.isKeep
    }
}

/// A partial edit to a musician's own row for a tune.
public struct UserTunePatch: Sendable {
    public var status: Patch<String>
    public var learnedFromNames: Patch<[String]>
    public var learnedOn: Patch<String?>
    public var notes: Patch<String?>

    public init(
        status: Patch<String> = .keep, learnedFromNames: Patch<[String]> = .keep, learnedOn: Patch<String?> = .keep,
        notes: Patch<String?> = .keep
    ) {
        self.status = status
        self.learnedFromNames = learnedFromNames
        self.learnedOn = learnedOn
        self.notes = notes
    }

    /// Whether the patch keeps every field. A new field joins this check; `PatchEmptinessTests`
    /// fails until it does.
    public var isEmpty: Bool {
        status.isKeep && learnedFromNames.isKeep && learnedOn.isKeep && notes.isKeep
    }
}

extension Tune {
    /// Makes the edit in memory. Trim and check the title first, as ``StoreWriter/updateTune(_:patch:at:)``
    /// does.
    public mutating func apply(_ patch: TunePatch) {
        title = patch.title.resolved(from: title)
        alternateTitles = patch.alternateTitles.resolved(from: alternateTitles)
        genre = patch.genre.resolved(from: genre)
        lyrics = patch.lyrics.resolved(from: lyrics)
        key = patch.key.resolved(from: key)
        tuneType = patch.tuneType.resolved(from: tuneType)
        modes = patch.modes.resolved(from: modes)
        if case .value(let names) = patch.composerNames { setComposerNames(names) }
        tunings = patch.tunings.resolved(from: tunings)
        partStructure = patch.partStructure.resolved(from: partStructure)
        timeSignature = patch.timeSignature.resolved(from: timeSignature)
        isCrooked = patch.isCrooked.resolved(from: isCrooked)
    }
}

extension UserTune {
    /// Makes the edit in memory.
    public mutating func apply(_ patch: UserTunePatch) {
        status = patch.status.resolved(from: status)
        if case .value(let names) = patch.learnedFromNames { setLearnedFromNames(names) }
        learnedOn = patch.learnedOn.resolved(from: learnedOn)
        notes = patch.notes.resolved(from: notes)
    }
}

extension StoreWriter {
    /// Creates a tune and the caller's own row for it together, so neither exists without the
    /// other. A `tuneID` chosen by the caller ahead of time is used as given.
    @discardableResult
    public func createTune(
        _ tune: TuneInput, userTune: UserTuneInput, tuneID givenID: String? = nil, at time: Timestamp = .now
    ) throws -> (tuneID: String, userTuneID: String) {
        let title = tune.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw CommandError.tuneTitleRequired }
        let tuneID = givenID ?? newID(at: time)
        let userTuneID = newID(at: time)
        var newTune = Tune(
            id: tuneID, createdAt: time, updatedAt: time, title: title, alternateTitles: tune.alternateTitles,
            genre: tune.genre, tuneType: tune.tuneType, key: tune.key, modes: tune.modes,
            timeSignature: tune.timeSignature, partStructure: tune.partStructure, isCrooked: tune.isCrooked,
            lyrics: tune.lyrics, tunings: tune.tunings)
        newTune.setComposerNames(tune.composerNames)
        try put(newTune, at: time)
        var newUserTune = UserTune(
            id: userTuneID, createdAt: time, updatedAt: time, tuneID: tuneID, status: userTune.status,
            learnedOn: userTune.learnedOn, notes: userTune.notes)
        newUserTune.setLearnedFromNames(userTune.learnedFromNames)
        try put(newUserTune, at: time)
        return (tuneID, userTuneID)
    }

    /// Applies `patch` to a live tune. Refuses a title that trims to nothing before touching the
    /// row, and refuses a missing or tombstoned tune.
    public func updateTune(_ tuneID: String, patch: TunePatch, at time: Timestamp = .now) throws {
        var patch = patch
        if case .value(let title) = patch.title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw CommandError.tuneTitleRequired }
            patch.title = .value(trimmed)
        }
        guard var tune = try Tune.fetchOne(db, key: tuneID), tune.deletedAt == nil else {
            throw CommandError.tuneNotFound
        }
        tune.apply(patch)
        try put(tune, at: time)
    }

    /// Applies `patch` to a live user tune. Refuses a missing or tombstoned row.
    public func updateUserTune(_ userTuneID: String, patch: UserTunePatch, at time: Timestamp = .now) throws {
        guard var userTune = try UserTune.fetchOne(db, key: userTuneID), userTune.deletedAt == nil else {
            throw CommandError.tuneNotFound
        }
        userTune.apply(patch)
        try put(userTune, at: time)
    }

    /// Saves an edit to a tune and the musician's own row for it, both or neither. A row whose
    /// patch keeps every field is left alone, so it queues no push.
    public func updateTuneEntry(
        tuneID: String, userTuneID: String, tune: TunePatch, userTune: UserTunePatch, at time: Timestamp = .now
    ) throws {
        if !tune.isEmpty { try updateTune(tuneID, patch: tune, at: time) }
        if !userTune.isEmpty { try updateUserTune(userTuneID, patch: userTune, at: time) }
    }

    /// Archives or unarchives a user tune through `archivedAt`. Returns the time the row was saved
    /// with, which is later than `time` when the row already held that time.
    @discardableResult
    public func setArchived(_ userTuneID: String, archived: Bool, at time: Timestamp = .now) throws -> Timestamp {
        guard var userTune = try UserTune.fetchOne(db, key: userTuneID), userTune.deletedAt == nil else {
            throw CommandError.tuneNotFound
        }
        userTune.archivedAt = archived ? time : nil
        return try put(userTune, at: time).updatedAt
    }

    /// Pins the recording or link lists play first for a user tune, or clears the pin with nil.
    /// Only one of the two columns is ever set.
    public func setPlaySource(_ userTuneID: String, to pin: PlaySourcePin?, at time: Timestamp = .now) throws {
        guard var userTune = try UserTune.fetchOne(db, key: userTuneID), userTune.deletedAt == nil else {
            throw CommandError.tuneNotFound
        }
        userTune.playRecordingID = nil
        userTune.playLinkID = nil
        switch pin {
        case .recording(let id): userTune.playRecordingID = id
        case .link(let id): userTune.playLinkID = id
        case nil: break
        }
        try put(userTune, at: time)
    }

    /// Deletes a tune with its user tune, links, list entries, and scans. Its recordings stay,
    /// unfiled, unless the musician chose `deleteRecordings`: then each goes by its own delete
    /// first, so the tune's delete never names a recording. Call it inside `writeDroppingFiles`.
    public func deleteTune(_ tuneID: String, deleteRecordings: Bool, at time: Timestamp) throws {
        try deleteTunes(tuneIDs: [tuneID], deleteRecordings: deleteRecordings, at: time)
    }

    /// ``deleteTune(_:deleteRecordings:at:)`` over several tunes in one pass, so a split parent
    /// whose waiting piece goes with another of the tunes is deleted rather than held.
    func deleteTunes(tuneIDs: some Collection<String>, deleteRecordings: Bool, at time: Timestamp) throws {
        if deleteRecordings {
            let recordingIDs = try Recording.filter(tuneIDs.contains(Column("tune_id")) && Column("deleted_at") == nil)
                .order(Column("id")).select(Column("id"), as: String.self).fetchAll(db)
            _ = try self.deleteRecordings(recordingIDs, at: time)
        }
        for tuneID in tuneIDs { _ = try deleteCascadingLeavingRevivalHold(.tunes, id: tuneID, at: time) }
        try clearRevivalHolds(tuneIDs)
    }
}

extension Commands {
    /// Creates a tune and the caller's own row for it together.
    @discardableResult
    public func createTune(
        _ tune: TuneInput, userTune: UserTuneInput, at time: Timestamp = .now
    ) async throws -> (tuneID: String, userTuneID: String) {
        try await store.write { writer in try writer.createTune(tune, userTune: userTune, at: time) }
    }

    public func updateTune(_ tuneID: String, patch: TunePatch, at time: Timestamp = .now) async throws {
        try await store.write { writer in try writer.updateTune(tuneID, patch: patch, at: time) }
    }

    public func updateUserTune(_ userTuneID: String, patch: UserTunePatch, at time: Timestamp = .now) async throws {
        try await store.write { writer in try writer.updateUserTune(userTuneID, patch: patch, at: time) }
    }

    /// Saves an edit to a tune and the musician's own row for it, both or neither.
    public func updateTuneEntry(
        tuneID: String, userTuneID: String, tune: TunePatch, userTune: UserTunePatch, at time: Timestamp = .now
    ) async throws {
        try await store.write { writer in
            try writer.updateTuneEntry(
                tuneID: tuneID, userTuneID: userTuneID, tune: tune, userTune: userTune, at: time)
        }
    }

    @discardableResult
    public func setArchived(_ userTuneID: String, archived: Bool, at time: Timestamp = .now) async throws -> Timestamp {
        try await store.write { writer in try writer.setArchived(userTuneID, archived: archived, at: time) }
    }

    public func setPlaySource(_ userTuneID: String, to pin: PlaySourcePin?, at time: Timestamp = .now) async throws {
        try await store.write { writer in try writer.setPlaySource(userTuneID, to: pin, at: time) }
    }

    /// Deletes a tune with its user tune, links, list entries, and scans, its pages' images on
    /// this device included once the server holds them or confirms the delete. Its recordings
    /// stay, unfiled, unless `deleteRecordings`; a split parent a waiting piece plays from stays
    /// either way.
    public func deleteTune(_ tuneID: String, deleteRecordings: Bool, at time: Timestamp = .now) async throws {
        try await store.writeDroppingFiles { writer in
            try writer.deleteTune(tuneID, deleteRecordings: deleteRecordings, at: time)
        }
    }
}
