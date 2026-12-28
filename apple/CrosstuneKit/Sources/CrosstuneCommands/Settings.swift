import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// The one settings row a Clerk user has. Deriving it from their id, rather than generating one
/// and syncing it, lets a second device write the same row before it has ever pulled it.
public func settingsID(clerkUserID: String) -> String {
    UserSettings.rowID(clerkUserID: clerkUserID)
}

/// Known instruments in canonical order, then each unrecognized value once, in first-seen order.
private func normalizeInstruments(_ values: [String]) -> [String] {
    var seen = Set<String>()
    var unique: [String] = []
    for value in values where seen.insert(value).inserted { unique.append(value) }
    let known = Vocabulary.instruments.filter { unique.contains($0) }
    let unknown = unique.filter { !Vocabulary.instruments.contains($0) }
    return known + unknown
}

/// The instruments a settings row holds, deduplicated but otherwise in order, or nil when there
/// is no usable row.
private func storedInstruments(_ row: UserSettings?) -> [String]? {
    guard let row, row.deletedAt == nil else { return nil }
    var seen = Set<String>()
    return row.instruments.filter { seen.insert($0).inserted }
}

/// Every service a tune's recordings can be searched on: each provider but the generic link,
/// in the order the API groups results, services that play inline first. Every stored list and
/// summary follows this order, as the server and the web client do.
public let searchableProviders = [
    "apple_music", "tidal", "internet_archive", "slippery_hill", "youtube", "spotify", "bandcamp", "soundcloud",
]

/// Known services in ``searchableProviders`` order, then each unrecognized value once, so a
/// newer client's choice survives this one's writes. `other` is never kept.
private func normalizeSearchProviders(_ values: [String]) -> [String] {
    var seen = Set<String>()
    let unique = values.filter { $0 != "other" && seen.insert($0).inserted }
    return searchableProviders.filter(unique.contains) + unique.filter { !searchableProviders.contains($0) }
}

/// The services a settings row searches. No usable row means every service; an empty list
/// stays empty.
private func storedSearchProviders(_ row: UserSettings?) -> [String] {
    guard let row, row.deletedAt == nil else { return searchableProviders }
    return normalizeSearchProviders(row.searchProviders)
}

private func storedAudioQuality(_ row: UserSettings?) -> String {
    guard let row, Vocabulary.audioQualities.contains(row.audioQuality) else { return UserSettings.defaultAudioQuality }
    return row.audioQuality
}

/// The audio quality a write keeps: the stored one even when this build does not know it, so a
/// newer client's choice survives.
private func storedAudioQualityValue(_ row: UserSettings?) -> String {
    guard let row, row.deletedAt == nil else { return storedAudioQuality(nil) }
    return row.audioQuality
}

/// The play-first choice a live settings row holds, or the default when this build does not
/// know the stored value. What screens show and lists choose by.
public func storedPlayFirst(_ row: UserSettings?) -> String {
    guard let row, row.deletedAt == nil, Vocabulary.playFirsts.contains(row.playFirst) else {
        return UserSettings.defaultPlayFirst
    }
    return row.playFirst
}

/// The play-first value a write keeps: the stored one even when this build does not know it,
/// so a newer client's choice survives.
private func storedPlayFirstValue(_ row: UserSettings?) -> String {
    guard let row, row.deletedAt == nil else { return UserSettings.defaultPlayFirst }
    return row.playFirst
}

/// Whether a live settings row allows this kind to be sent to be read with AI. No answer is no.
public func storedAIAllowed(_ row: UserSettings?, kind: AIReadKind) -> Bool {
    guard let row, row.deletedAt == nil else { return false }
    return switch kind {
    case .photos: row.aiPhotosAllowed == true
    case .text: row.aiTextAllowed == true
    }
}

/// The genre a new tune starts with, or nil when it starts with none.
public func storedNewTuneGenre(_ row: UserSettings?) -> String? {
    guard let row, row.deletedAt == nil else { return nil }
    return row.newTuneGenre
}

/// The status a new tune starts with, or want to learn when this build does not know the
/// stored value.
public func storedNewTuneStatus(_ row: UserSettings?) -> String {
    guard let row, row.deletedAt == nil, Vocabulary.statuses.contains(row.newTuneStatus) else {
        return UserSettings.defaultNewTuneStatus
    }
    return row.newTuneStatus
}

/// The reference pitch the tuner uses, or 440 when there is no live row or a stored value is
/// outside the range.
public func storedTunerA4Hz(_ row: UserSettings?) -> Int {
    storedTunerA4Hz(hertz: row?.deletedAt == nil ? row?.tunerA4Hz : nil)
}

/// The stored frequency, or the default for none or one out of range. Use it where a query reads
/// the column alone.
public func storedTunerA4Hz(hertz: Int?) -> Int {
    guard let hertz, Vocabulary.Ranges.UserSettings.tunerA4Hz.contains(hertz) else {
        return UserSettings.defaultTunerA4Hz
    }
    return hertz
}

/// The new-tune status a write keeps: the stored one even when this build does not know it.
private func storedNewTuneStatusValue(_ row: UserSettings?) -> String {
    guard let row, row.deletedAt == nil else { return UserSettings.defaultNewTuneStatus }
    return row.newTuneStatus
}

/// What a person can allow to be sent to be read with AI. Each kind has its own answer.
public enum AIReadKind: Sendable {
    case photos
    case text

    /// The settings field that holds the answer, by wire name.
    fileprivate var settingsField: String {
        switch self {
        case .photos: UserSettings.CodingKeys.aiPhotosAllowed.rawValue
        case .text: UserSettings.CodingKeys.aiTextAllowed.rawValue
        }
    }
}

/// A yes that ``Commands/allowAI(clerkUserID:kind:at:)`` stored, with what was stored before it.
public struct StoredAIYes: Sendable {
    fileprivate let kind: AIReadKind
    fileprivate let wasAllowed: Bool
    /// Whether the person gave the older answer here, and no push has settled it.
    fileprivate let wasWaiting: Bool
    fileprivate let wasTurnedOff: Bool
}

extension StoreWriter {
    /// Stores the settings row, keeping each field that is nil at its current value. A
    /// `newTuneGenre` of `.some(nil)` clears the genre. An answer about AI given here is pushed also
    /// when the row holds the same one, since another device can have changed it.
    private func writeSettings(
        id: String, existing: UserSettings?, instruments: [String]? = nil, audioQuality: String? = nil,
        searchProviders: [String]? = nil, playFirst: String? = nil, newTuneGenre: String?? = nil,
        newTuneStatus: String? = nil, tunerA4Hz: Int? = nil, aiPhotosAllowed: Bool? = nil,
        aiTextAllowed: Bool? = nil, at time: Timestamp = .now
    ) throws {
        let live = existing?.deletedAt == nil ? existing : nil
        var changed: Set<String> = []
        if aiPhotosAllowed != nil { changed.insert(AIReadKind.photos.settingsField) }
        if aiTextAllowed != nil { changed.insert(AIReadKind.text.settingsField) }
        try put(
            UserSettings(
                id: id, createdAt: existing?.createdAt ?? time, updatedAt: time, deletedAt: nil,
                serverSeq: existing?.serverSeq ?? 0, audioQuality: audioQuality ?? storedAudioQualityValue(existing),
                instruments: normalizeInstruments(instruments ?? storedInstruments(existing) ?? []),
                searchProviders: searchProviders ?? storedSearchProviders(existing),
                playFirst: playFirst ?? storedPlayFirstValue(existing),
                newTuneGenre: newTuneGenre ?? storedNewTuneGenre(existing),
                newTuneStatus: newTuneStatus ?? storedNewTuneStatusValue(existing),
                tunerA4Hz: tunerA4Hz ?? storedTunerA4Hz(existing),
                aiPhotosAllowed: aiPhotosAllowed ?? live?.aiPhotosAllowed,
                aiTextAllowed: aiTextAllowed ?? live?.aiTextAllowed,
                extra: existing?.extra ?? [:]),
            changed: changed, at: time)
    }

    /// Replaces the whole instrument list, in ``Vocabulary/instruments`` order with unrecognized
    /// values kept after it.
    public func setInstruments(clerkUserID: String, instruments: [String], at time: Timestamp = .now) throws {
        let id = settingsID(clerkUserID: clerkUserID)
        try writeSettings(id: id, existing: try UserSettings.fetchOne(db, key: id), instruments: instruments, at: time)
    }

    /// Turns one instrument on or off, computed from the row as read inside this call so a
    /// second toggle issued before the first settles still sees the first's write.
    public func toggleInstrumentSetting(
        clerkUserID: String, instrument: String, on: Bool, at time: Timestamp = .now
    ) throws {
        let id = settingsID(clerkUserID: clerkUserID)
        let existing = try UserSettings.fetchOne(db, key: id)
        var next = storedInstruments(existing) ?? []
        if on {
            if !next.contains(instrument) { next.append(instrument) }
        } else {
            next.removeAll { $0 == instrument }
        }
        try writeSettings(id: id, existing: existing, instruments: next, at: time)
    }

    /// Adds instruments to the ones the musician plays and removes none. Writes nothing when each
    /// is already there, so the row never replaces a newer edit from another device for no reason.
    public func addInstruments(clerkUserID: String, instruments: [String], at time: Timestamp = .now) throws {
        guard !instruments.isEmpty else { return }
        let id = settingsID(clerkUserID: clerkUserID)
        let existing = try UserSettings.fetchOne(db, key: id)
        let stored = storedInstruments(existing) ?? []
        guard !Set(instruments).isSubset(of: stored) else { return }
        try writeSettings(id: id, existing: existing, instruments: stored + instruments, at: time)
    }

    public func setAudioQuality(clerkUserID: String, quality: String, at time: Timestamp = .now) throws {
        let id = settingsID(clerkUserID: clerkUserID)
        try writeSettings(id: id, existing: try UserSettings.fetchOne(db, key: id), audioQuality: quality, at: time)
    }

    public func setPlayFirst(clerkUserID: String, playFirst: String, at time: Timestamp = .now) throws {
        let id = settingsID(clerkUserID: clerkUserID)
        try writeSettings(id: id, existing: try UserSettings.fetchOne(db, key: id), playFirst: playFirst, at: time)
    }

    /// The genre a new tune starts with; a blank one means none. Kept as typed, since the
    /// settings field writes on every keystroke and trimming would drop a space typed between
    /// two words.
    public func setNewTuneGenre(clerkUserID: String, genre: String?, at time: Timestamp = .now) throws {
        let id = settingsID(clerkUserID: clerkUserID)
        let blank = genre?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        try writeSettings(
            id: id, existing: try UserSettings.fetchOne(db, key: id),
            newTuneGenre: .some(blank ? nil : genre), at: time)
    }

    public func setNewTuneStatus(clerkUserID: String, status: String, at time: Timestamp = .now) throws {
        let id = settingsID(clerkUserID: clerkUserID)
        try writeSettings(
            id: id, existing: try UserSettings.fetchOne(db, key: id), newTuneStatus: status, at: time)
    }

    /// The pitch the tuner takes A4 to be, held within ``Vocabulary/Ranges/UserSettings/tunerA4Hz``.
    public func setTunerA4Hz(clerkUserID: String, hz: Int, at time: Timestamp = .now) throws {
        let id = settingsID(clerkUserID: clerkUserID)
        let range = Vocabulary.Ranges.UserSettings.tunerA4Hz
        try writeSettings(
            id: id, existing: try UserSettings.fetchOne(db, key: id),
            tunerA4Hz: min(max(hz, range.lowerBound), range.upperBound), at: time)
    }

    /// Turns one searched service on or off, read inside this call like
    /// ``toggleInstrumentSetting(clerkUserID:instrument:on:at:)``. `other` is never stored.
    public func toggleSearchProvider(
        clerkUserID: String, provider: String, on: Bool, at time: Timestamp = .now
    ) throws {
        let id = settingsID(clerkUserID: clerkUserID)
        let existing = try UserSettings.fetchOne(db, key: id)
        var next = storedSearchProviders(existing)
        if on {
            next.append(provider)
        } else {
            next.removeAll { $0 == provider }
        }
        try writeSettings(id: id, existing: existing, searchProviders: normalizeSearchProviders(next), at: time)
    }

    /// Stores whether the person allows this kind to be sent to be read with AI. The other kind
    /// keeps its answer, or stays unanswered.
    public func setAIAllowed(
        clerkUserID: String, kind: AIReadKind, allowed: Bool, at time: Timestamp = .now
    ) throws {
        let id = settingsID(clerkUserID: clerkUserID)
        let existing = try UserSettings.fetchOne(db, key: id)
        switch kind {
        case .photos: try writeSettings(id: id, existing: existing, aiPhotosAllowed: allowed, at: time)
        case .text: try writeSettings(id: id, existing: existing, aiTextAllowed: allowed, at: time)
        }
        // The switch in Settings is on for a yes to either kind.
        if allowed { try setMeta(.aiReadingTurnedOff, to: false) }
    }

    /// Stores a yes for this kind, and gives what ``withdrawAIYes(_:clerkUserID:at:)`` needs to take it
    /// back.
    fileprivate func storeAIYes(clerkUserID: String, kind: AIReadKind, at time: Timestamp) throws -> StoredAIYes {
        let id = settingsID(clerkUserID: clerkUserID)
        let row = try UserSettings.fetchOne(db, key: id)
        let yes = StoredAIYes(
            kind: kind, wasAllowed: storedAIAllowed(row, kind: kind),
            wasWaiting: try waitingChanges(of: UserSettings.self, id: id).contains(kind.settingsField),
            wasTurnedOff: try MetaKey.aiReadingTurnedOff.value(in: db) ?? false)
        try setAIAllowed(clerkUserID: clerkUserID, kind: kind, allowed: true, at: time)
        return yes
    }

    /// Takes back a yes, unless an older one was there before it.
    fileprivate func withdrawAIYes(_ yes: StoredAIYes, clerkUserID: String, at time: Timestamp) throws {
        if !yes.wasAllowed {
            // Always a no, also when there was no answer before. The server keeps its own answer for a
            // missing one, and it can have the yes already.
            try setAIAllowed(clerkUserID: clerkUserID, kind: yes.kind, allowed: false, at: time)
        } else if !yes.wasWaiting {
            // The older yes came from the server, and another device can have changed it since.
            try leaveOutOfPush(
                [yes.kind.settingsField], of: UserSettings.self, id: settingsID(clerkUserID: clerkUserID))
        }
        if yes.wasTurnedOff { try setMeta(.aiReadingTurnedOff, to: true) }
    }

    /// Stores one answer for photos and for texts, which the switch in Settings gives.
    public func setAIAllowed(clerkUserID: String, allowed: Bool, at time: Timestamp = .now) throws {
        let id = settingsID(clerkUserID: clerkUserID)
        try writeSettings(
            id: id, existing: UserSettings.fetchOne(db, key: id), aiPhotosAllowed: allowed, aiTextAllowed: allowed,
            at: time)
        try setMeta(.aiReadingTurnedOff, to: !allowed)
    }
}

extension Commands {
    /// The bit rate a new recording captures at, from the signed-in user's audio quality.
    public func captureBitrate() async throws -> Int {
        let id = settingsID(clerkUserID: store.userID)
        let quality = try await store.read { db in storedAudioQuality(try UserSettings.fetchOne(db, key: id)) }
        return Vocabulary.audioBitrates[quality] ?? Vocabulary.audioBitrates[UserSettings.defaultAudioQuality]!
    }

    public func setInstruments(clerkUserID: String, instruments: [String], at time: Timestamp = .now) async throws {
        try await store.write { writer in
            try writer.setInstruments(clerkUserID: clerkUserID, instruments: instruments, at: time)
        }
    }

    public func toggleInstrumentSetting(
        clerkUserID: String, instrument: String, on: Bool, at time: Timestamp = .now
    ) async throws {
        try await store.write { writer in
            try writer.toggleInstrumentSetting(clerkUserID: clerkUserID, instrument: instrument, on: on, at: time)
        }
    }

    public func setAudioQuality(clerkUserID: String, quality: String, at time: Timestamp = .now) async throws {
        try await store.write { writer in
            try writer.setAudioQuality(clerkUserID: clerkUserID, quality: quality, at: time)
        }
    }

    public func setPlayFirst(clerkUserID: String, playFirst: String, at time: Timestamp = .now) async throws {
        try await store.write { writer in
            try writer.setPlayFirst(clerkUserID: clerkUserID, playFirst: playFirst, at: time)
        }
    }

    public func setNewTuneGenre(clerkUserID: String, genre: String?, at time: Timestamp = .now) async throws {
        try await store.write { writer in
            try writer.setNewTuneGenre(clerkUserID: clerkUserID, genre: genre, at: time)
        }
    }

    public func setNewTuneStatus(clerkUserID: String, status: String, at time: Timestamp = .now) async throws {
        try await store.write { writer in
            try writer.setNewTuneStatus(clerkUserID: clerkUserID, status: status, at: time)
        }
    }

    public func setTunerA4Hz(clerkUserID: String, hz: Int, at time: Timestamp = .now) async throws {
        try await store.write { writer in
            try writer.setTunerA4Hz(clerkUserID: clerkUserID, hz: hz, at: time)
        }
    }

    public func toggleSearchProvider(
        clerkUserID: String, provider: String, on: Bool, at time: Timestamp = .now
    ) async throws {
        try await store.write { writer in
            try writer.toggleSearchProvider(clerkUserID: clerkUserID, provider: provider, on: on, at: time)
        }
    }

    /// Stores the answer for one kind; see ``StoreWriter/setAIAllowed(clerkUserID:kind:allowed:at:)``.
    public func setAIAllowed(
        clerkUserID: String, kind: AIReadKind, allowed: Bool, at time: Timestamp = .now
    ) async throws {
        try await store.write { writer in
            try writer.setAIAllowed(clerkUserID: clerkUserID, kind: kind, allowed: allowed, at: time)
        }
    }

    /// Stores a yes for one kind that the person can still take back at once with
    /// ``withdrawAIYes(_:clerkUserID:at:)``.
    public func allowAI(clerkUserID: String, kind: AIReadKind, at time: Timestamp = .now) async throws -> StoredAIYes {
        try await store.write { writer in
            try writer.storeAIYes(clerkUserID: clerkUserID, kind: kind, at: time)
        }
    }

    /// Takes back a yes, also on the server when sync has sent it. An older yes stays.
    public func withdrawAIYes(_ yes: StoredAIYes, clerkUserID: String, at time: Timestamp = .now) async throws {
        try await store.write { writer in
            try writer.withdrawAIYes(yes, clerkUserID: clerkUserID, at: time)
        }
    }
}
