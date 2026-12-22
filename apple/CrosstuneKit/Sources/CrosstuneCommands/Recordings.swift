import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import GRDB

/// `text` cut to the longest label a recording takes, counted in Unicode scalars as the server
/// counts it, so a character built from several scalars never carries a label past the limit.
public func clippedRecordingLabel(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.prefix(Vocabulary.Limits.Recording.label)))
}

/// The name a new recording gets: when it started, as the local `YYYY-MM-DD HH:MM`. `timeZone`
/// defaults to the device's own so a caller only overrides it in a test.
public func defaultRecordingLabel(recordedAt: Timestamp, timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: recordedAt.date)
    return String(
        format: "%04d-%02d-%02d %02d:%02d", parts.year!, parts.month!, parts.day!, parts.hour!, parts.minute!)
}

/// A tune's recordings that have not been tombstoned, in position order.
private func activeRecordings(tuneID: String, db: Database) throws -> [Recording] {
    activeByPosition(try Recording.filter(Column("tune_id") == tuneID).fetchAll(db))
}

/// The recordings among `ids` a delete of all of them keeps: each split parent whose waiting
/// piece plays from its audio, unless that piece goes with the same delete.
func recordingsHeldByDelete(_ ids: [String], in db: Database) throws -> Set<String> {
    try recordingsHeldByDelete(Recording.fetchAll(db, keys: ids), in: db)
}

/// ``recordingsHeldByDelete(_:in:)`` over rows already read.
private func recordingsHeldByDelete(_ rows: [Recording], in db: Database) throws -> Set<String> {
    RecordingLimits.keptByDelete(rows, pieces: try RecordingLimits.splitPieces(db))
}

/// The type every finished capture is stored as.
public let capturedContentType = "audio/mp4"

/// The server's allowance for a device clock running ahead.
public let recordedAtLeewayMs: Int64 = 24 * 60 * 60 * 1000

private func checkRecordedDate(_ at: Timestamp?, precision: RecordingPrecision?, now: Timestamp) throws {
    guard let at, let precision else {
        if at != nil || precision != nil { throw CommandError.recordedDateMismatch }
        return
    }
    // A time is a device's capture, so a fast clock must still sync; only a partial date is typed.
    if precision == .time { return }
    if at.milliseconds > now.milliseconds + recordedAtLeewayMs { throw CommandError.recordedDateFuture }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let parts = calendar.dateComponents([.year, .month, .day], from: at.date)
    let start = DateComponents(
        year: parts.year, month: precision == .year ? 1 : parts.month, day: precision == .day ? parts.day : 1)
    guard let periodStart = calendar.date(from: start), Timestamp(periodStart) == at else {
        throw CommandError.recordedDateOffPeriod
    }
}

extension StoreWriter {
    public func activeRecordingsForTune(_ tuneID: String) throws -> [Recording] {
        try activeRecordings(tuneID: tuneID, db: db)
    }

    /// Marks a capture as in progress before its first audio is written, so a capture the app
    /// never finished is found and recovered the next time the store opens.
    public func beginCapture(
        _ recordingID: String, fileName: String, tuneID: String?, recordedAt: Timestamp, at time: Timestamp = .now
    ) throws {
        try RecordingFile(
            id: recordingID, localState: .capturing, fileName: fileName, tuneID: tuneID, recordedAt: recordedAt,
            updatedAt: time
        ).save(db)
    }

    /// Turns a capture into a recording: its finished file becomes `captured`, waiting to upload,
    /// and the recording row is queued under the tune the capture began for, when that tune still
    /// exists. Returns the row's `updatedAt` as written, or nil when the capture was already
    /// finished or cancelled.
    @discardableResult
    public func finishCapture(
        _ recordingID: String, fileName: String, bytes: Int64, durationMs: Int64, peaksFileName: String? = nil,
        coordinate: Coordinate? = nil, at time: Timestamp = .now
    ) throws -> Timestamp? {
        guard let file = try RecordingFile.fetchOne(db, key: recordingID), file.localState == .capturing else {
            return nil
        }
        let recordedAt = file.recordedAt ?? time
        let tuneID = try file.tuneID.flatMap { id in try Tune.fetchOne(db, key: id)?.deletedAt == nil ? id : nil }
        try RecordingFile(
            id: recordingID, localState: .captured, fileName: fileName, contentType: capturedContentType,
            bytes: bytes, localDurationMs: durationMs, peaksFileName: peaksFileName, updatedAt: time
        ).update(db)
        return try putNewRecording(
            recordingID, tuneID: tuneID, source: "microphone",
            // Named for when it started, so a recording is never nameless in a list.
            label: defaultRecordingLabel(recordedAt: recordedAt), recordedAt: recordedAt,
            coordinate: coordinate, at: time
        ).updatedAt
    }

    /// Saves a recording's fix that settled after the recording did, as its place with no name. Only a
    /// live recording still exactly as its save left it, at `savedAt`, with no coordinates and
    /// no name takes it, so any edit since, a cleared place included, is never undone. Returns
    /// whether it was written.
    @discardableResult
    public func addLateFix(
        _ recordingID: String, coordinate: Coordinate, savedAt: Timestamp, at time: Timestamp = .now
    ) throws -> Bool {
        guard var recording = try Recording.fetchOne(db, key: recordingID), recording.deletedAt == nil,
            recording.updatedAt == savedAt, recording.placeName == nil, recording.placeLat == nil,
            recording.placeLon == nil
        else { return false }
        recording.placeLat = coordinate.lat
        recording.placeLon = coordinate.lon
        recording.placeAccuracyM = coordinate.accuracyM
        recording.placeOrigin = PlaceOrigin.device.rawValue
        try put(recording, at: time)
        try queuePlaceToName(recordingID, place: coordinate)
        try requeueFailedUpload(recordingID, at: time)
        return true
    }

    /// Forgets a capture that is still in progress. A finished one is left alone, since its
    /// recording row already depends on it.
    public func cancelCapture(_ recordingID: String) throws {
        guard let file = try RecordingFile.fetchOne(db, key: recordingID), file.localState == .capturing else {
            return
        }
        try file.delete(db)
    }

    /// Adds a recording from an audio file already copied into the user's audio folder. When the
    /// music was played stays unknown: a file's dates usually record a download or copy.
    public func addUploadedFile(
        _ recordingID: String = newID(), fileName: String, contentType: String?, bytes: Int64, tuneID: String?,
        label: String?, peaksFileName: String? = nil, at time: Timestamp = .now
    ) throws -> String {
        try RecordingFile(
            id: recordingID, localState: .captured, fileName: fileName,
            contentType: contentType ?? "application/octet-stream", bytes: bytes, peaksFileName: peaksFileName,
            updatedAt: time
        ).save(db)
        try putNewRecording(
            recordingID, tuneID: tuneID, source: "upload", label: label, recordedAt: nil, at: time)
        return recordingID
    }

    /// Saves a link's audio as a recording of its tune. Only the row is written: the server sees
    /// `source: "import"` on push and fetches the audio itself, so there is no file to upload.
    /// A live recording of the tune that already came from the link's page is returned as is.
    public func addRecordingFromLink(_ linkID: String, at time: Timestamp = .now) throws -> String {
        guard let link = try RecordingLink.fetchOne(db, key: linkID), link.deletedAt == nil else {
            throw CommandError.linkNotFound
        }
        if let saved = try activeRecordings(tuneID: link.tuneID, db: db).first(where: { $0.originURL == link.url }) {
            return saved.id
        }
        let recordingID = newID(at: time)
        try putNewRecording(
            recordingID, tuneID: link.tuneID, source: "import",
            label: link.title.flatMap { $0.isEmpty ? nil : clippedRecordingLabel($0) },
            recordedAt: nil, origin: link.provider, originURL: link.url,
            namedSource: link.provider == "slippery_hill"
                ? (name: Vocabulary.slipperyHillSourceName, url: link.url) : nil,
            at: time)
        return recordingID
    }

    /// `recordedAt` is known only for a recording, which was added the moment it was played.
    /// `namedSource` fills the Source and its link, which the musician owns from then on.
    @discardableResult
    private func putNewRecording(
        _ recordingID: String, tuneID: String?, source: String, label: String?, recordedAt: Timestamp?,
        origin: String = "own", originURL: String? = nil, namedSource: (name: String, url: String)? = nil,
        coordinate: Coordinate? = nil, at time: Timestamp
    ) throws -> Recording {
        let siblings = try tuneID.map(activeRecordingsForTune) ?? []
        if let coordinate { try queuePlaceToName(recordingID, place: coordinate) }
        return try put(
            Recording(
                id: recordingID, createdAt: time, tuneID: tuneID, source: source, origin: origin,
                originURL: originURL, addedAt: recordedAt ?? time, recordedAt: recordedAt,
                recordedPrecision: recordedAt == nil ? nil : RecordingPrecision.time.rawValue, label: label,
                position: nextPosition(siblings), sourceName: namedSource?.name, sourceURL: namedSource?.url,
                placeLat: coordinate?.lat, placeLon: coordinate?.lon,
                placeAccuracyM: coordinate?.accuracyM,
                placeOrigin: coordinate == nil ? nil : PlaceOrigin.device.rawValue),
            at: time)
    }

    /// Applies an edit to a recording: label, tune, trim, speed, pitch, isolate, notes, players,
    /// source, key and its mode, or place. Moving it to a
    /// different, live tune repositions it past that tune's other recordings; clearing its tune
    /// keeps its position. Players are tidied, and the players
    /// text follows them. A failed upload is put back in the queue, since the edit re-pushes the
    /// row.
    public func updateRecording(
        _ recordingID: String, label: Patch<String?> = .keep, tuneID: Patch<String?> = .keep,
        trimStartMs: Patch<Int64> = .keep, trimEndMs: Patch<Int64?> = .keep, speedPercent: Patch<Int> = .keep,
        pitchCents: Patch<Int> = .keep, isolate: Patch<IsolateSetting> = .keep, isMono: Patch<Bool?> = .keep,
        notes: Patch<String?> = .keep, playerNames: Patch<[String]> = .keep, sourceName: Patch<String?> = .keep,
        sourceURL: Patch<String?> = .keep, key: Patch<String?> = .keep, mode: Patch<String?> = .keep,
        place: Patch<RecordingPlace?> = .keep, at time: Timestamp = .now
    ) throws {
        guard var recording = try Recording.fetchOne(db, key: recordingID), recording.deletedAt == nil else {
            throw CommandError.recordingNotFound
        }
        if case .value(let newTuneID) = tuneID, let newTuneID, newTuneID != recording.tuneID {
            guard let tune = try Tune.fetchOne(db, key: newTuneID), tune.deletedAt == nil else {
                throw CommandError.tuneNotFound
            }
            recording.position = nextPosition(try activeRecordingsForTune(newTuneID))
        }
        recording.label = label.resolved(from: recording.label)
        recording.tuneID = tuneID.resolved(from: recording.tuneID)
        recording.trimStartMs = trimStartMs.resolved(from: recording.trimStartMs)
        recording.trimEndMs = trimEndMs.resolved(from: recording.trimEndMs)
        recording.speedPercent = speedPercent.resolved(from: recording.speedPercent)
        recording.pitchCents = pitchCents.resolved(from: recording.pitchCents)
        // Only an explicit choice rewrites the effect, so an edit never replaces a value this build does not know.
        if case .value(let newIsolate) = isolate { recording.isolate = newIsolate }
        recording.isMono = isMono.resolved(from: recording.isMono)
        recording.notes = notes.resolved(from: recording.notes)
        if case .value(let names) = playerNames { recording.setPlayerNames(names) }
        recording.sourceName = sourceName.resolved(from: recording.sourceName)
        recording.sourceURL = sourceURL.resolved(from: recording.sourceURL)
        recording.key = key.resolved(from: recording.key)
        recording.mode = mode.resolved(from: recording.mode)
        if case .value(let newPlace) = place {
            recording.placeName = newPlace?.name
            recording.placeLat = newPlace?.coordinate.lat
            recording.placeLon = newPlace?.coordinate.lon
            // A hand-set place has no fix, so no accuracy, and no saved location until one is picked.
            recording.placeAccuracyM = nil
            recording.placeID = nil
            recording.placeOrigin = newPlace == nil ? nil : PlaceOrigin.picked.rawValue
            try unqueuePlaceToName(recordingID)
        }
        try put(recording, at: time)
        try requeueFailedUpload(recordingID, at: time)
    }

    /// Changes one instrument's tuning on a recording. The change applies to the row as stored,
    /// so it never writes over another instrument's newer entry with an older copy.
    public func updateRecordingTuning(_ recordingID: String, _ change: TuningChange, at time: Timestamp) throws {
        guard var recording = try Recording.fetchOne(db, key: recordingID), recording.deletedAt == nil else {
            throw CommandError.recordingNotFound
        }
        let entry = tuningEntry(recording.tunings, instrument: change.instrument)
        recording.tunings = setTuning(
            recording.tunings, instrument: change.instrument, tuning: change.tuning.resolved(from: entry.tuning),
            capo: change.capo.resolved(from: entry.capo))
        try put(recording, at: time)
        try requeueFailedUpload(recordingID, at: time)
    }

    /// An edit re-pushes the row, so a failed upload gets another try with it.
    func requeueFailedUpload(_ recordingID: String, at time: Timestamp) throws {
        if var file = try RecordingFile.fetchOne(db, key: recordingID), file.localState == .failedUpload {
            file.localState = .captured
            file.error = nil
            file.updatedAt = time
            try file.update(db)
        }
    }

    /// Sets when a recording's music was played, or clears it with both nil. A failed upload is
    /// put back in the queue, as for any edit. Refuses a date push would refuse, so a bad edit
    /// never sits in the outbox: a date without its precision or the reverse, one more than a
    /// day past `time`, or a partial date off UTC midnight at the start of its year, month, or
    /// day.
    public func updateRecordingDate(
        _ recordingID: String, recordedAt: Timestamp?, precision: RecordingPrecision?, at time: Timestamp = .now
    ) throws {
        try checkRecordedDate(recordedAt, precision: precision, now: time)
        guard var recording = try Recording.fetchOne(db, key: recordingID), recording.deletedAt == nil else {
            throw CommandError.recordingNotFound
        }
        recording.recordedAt = recordedAt
        recording.recordedPrecision = precision?.rawValue
        try put(recording, at: time)
        try requeueFailedUpload(recordingID, at: time)
    }

    /// Puts a file that failed to upload, or keeps failing, back at the front of the queue. The
    /// next transfer pass sends it. A recording the server refused is queued again first, since its
    /// file needs the row there.
    public func retryUpload(_ recordingID: String, at time: Timestamp = .now) throws {
        guard var file = try RecordingFile.fetchOne(db, key: recordingID),
            file.localState == .failedUpload || file.localState == .captured
        else { return }
        if let recording = try Recording.fetchOne(db, key: recordingID), recording.deletedAt == nil,
            recording.serverSeq == 0, try !OutboxEntry.isQueued(db, table: .recordings, rowID: recordingID)
        {
            try put(recording, at: time)
        }
        file.leaveRetryLoop(.captured)
        file.updatedAt = time
        try file.update(db)
    }

    /// Lets go of audio this device can fetch again. Only a ready recording's audio is on the
    /// server to fetch; one still waiting, blocked, failed, or processing is the only copy.
    public func clearDownloadedAudio(at time: Timestamp = .now) throws {
        let candidates = try RecordingFile.filter(
            [LocalFileState.uploaded, .downloaded].contains(RecordingFile.CodingKeys.localState)
                && RecordingFile.CodingKeys.fileName != nil
        ).fetchAll(db)
        for var file in candidates {
            guard let row = try Recording.fetchOne(db, key: file.id), row.deletedAt == nil, row.state == "ready"
            else { continue }
            file.fileName = nil
            file.bytes = 0
            file.updatedAt = time
            try file.update(db)
        }
    }

    /// Files every live recording among `ids` under `tuneID`, moving one filed under another
    /// tune, as the recording page's Tune row does. Returns the tune each moved recording was
    /// under before, nil for unfiled; a recording already under `tuneID` or gone is left out.
    public func linkRecordings(_ ids: [String], to tuneID: String, at time: Timestamp = .now) throws
        -> [String: String?]
    {
        guard let tune = try Tune.fetchOne(db, key: tuneID), tune.deletedAt == nil else {
            throw CommandError.tuneNotFound
        }
        var rows = try Self.byID(Recording.fetchAll(db, keys: ids))
        var earlier: [String: String?] = [:]
        for id in ids {
            // Taken out as it is read, so an id listed twice moves once.
            guard let row = rows.removeValue(forKey: id), row.deletedAt == nil, row.tuneID != tuneID else { continue }
            earlier[id] = row.tuneID
            try updateRecording(id, tuneID: .value(tuneID), at: time)
        }
        return earlier
    }

    /// Puts each recording back under the tune it was under before, or unfiled for nil: the
    /// undo of ``linkRecordings(_:to:at:)``. A recording gone since is skipped, and one whose
    /// earlier tune is gone, tombstoned or with no row at all, goes unfiled.
    public func restoreRecordingTunes(_ earlier: [String: String?], at time: Timestamp = .now) throws {
        let liveTunes = Set(
            try Tune.fetchAll(db, keys: Set(earlier.values.compactMap { $0 })).filter { $0.deletedAt == nil }.map(\.id))
        for (id, tuneID) in earlier {
            guard let row = try Recording.fetchOne(db, key: id), row.deletedAt == nil else { continue }
            let live = tuneID.flatMap { liveTunes.contains($0) ? $0 : nil }
            try updateRecording(id, tuneID: .value(live), at: time)
        }
    }

    /// Deletes every live recording among `ids` but a split parent whose piece still plays from
    /// its audio, which stays: ``recordingsHeldByDelete(_:in:)``, read once before any delete.
    /// Returns the ids it deleted, in the order given.
    public func deleteRecordings(_ ids: [String], at time: Timestamp = .now) throws -> [String] {
        let fetched = try Recording.fetchAll(db, keys: ids)
        let kept = try recordingsHeldByDelete(fetched, in: db)
        var rows = Self.byID(fetched)
        var deleted: [String] = []
        for id in ids {
            // Taken out as it is read, so an id listed twice is deleted once.
            guard let row = rows.removeValue(forKey: id), row.deletedAt == nil, !kept.contains(id) else { continue }
            try deleteCascading(.recordings, id: id, at: time)
            deleted.append(id)
        }
        return deleted
    }

    /// Tombstones a recording and drops its local audio file entry, refused while a piece split
    /// from it still plays from its audio. Audio not yet uploaded stays until the server confirms
    /// the delete.
    public func deleteRecording(_ recordingID: String, at time: Timestamp = .now) throws {
        if let row = try Recording.fetchOne(db, key: recordingID),
            RecordingLimits.holdsSplitAudio(row, waitingParentIDs: try RecordingLimits.waitingParentIDs(db))
        {
            throw SplitError.openSplit
        }
        try deleteCascading(.recordings, id: recordingID, at: time)
    }

    private static func byID(_ rows: [Recording]) -> [String: Recording] {
        Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

extension Commands {
    public func beginCapture(
        _ recordingID: String, fileName: String, tuneID: String?, recordedAt: Timestamp, at time: Timestamp = .now
    ) async throws {
        try await store.write { writer in
            try writer.beginCapture(recordingID, fileName: fileName, tuneID: tuneID, recordedAt: recordedAt, at: time)
        }
    }

    @discardableResult
    public func finishCapture(
        _ recordingID: String, fileName: String, bytes: Int64, durationMs: Int64, peaksFileName: String? = nil,
        coordinate: Coordinate? = nil, at time: Timestamp = .now
    ) async throws -> Timestamp? {
        try await store.write { writer in
            try writer.finishCapture(
                recordingID, fileName: fileName, bytes: bytes, durationMs: durationMs, peaksFileName: peaksFileName,
                coordinate: coordinate, at: time)
        }
    }

    @discardableResult
    public func addLateFix(
        _ recordingID: String, coordinate: Coordinate, savedAt: Timestamp, at time: Timestamp = .now
    ) async throws -> Bool {
        try await store.write { writer in
            try writer.addLateFix(recordingID, coordinate: coordinate, savedAt: savedAt, at: time)
        }
    }

    public func cancelCapture(_ recordingID: String) async throws {
        try await store.write { writer in try writer.cancelCapture(recordingID) }
    }

    @discardableResult
    public func addUploadedFile(
        _ recordingID: String = newID(), fileName: String, contentType: String?, bytes: Int64, tuneID: String?,
        label: String?, peaksFileName: String? = nil, at time: Timestamp = .now
    ) async throws -> String {
        try await store.write { writer in
            try writer.addUploadedFile(
                recordingID, fileName: fileName, contentType: contentType, bytes: bytes, tuneID: tuneID, label: label,
                peaksFileName: peaksFileName, at: time)
        }
    }

    /// Recordings that are still capturing, as left by a capture the app never finished.
    public func capturingFiles() async throws -> [RecordingFile] {
        try await store.read { db in
            try RecordingFile.filter(RecordingFile.CodingKeys.localState == LocalFileState.capturing).fetchAll(db)
        }
    }

    @discardableResult
    public func addRecordingFromLink(_ linkID: String, at time: Timestamp = .now) async throws -> String {
        try await store.write { writer in try writer.addRecordingFromLink(linkID, at: time) }
    }

    public func activeRecordingsForTune(_ tuneID: String) async throws -> [Recording] {
        try await store.read { db in try activeRecordings(tuneID: tuneID, db: db) }
    }

    public func updateRecording(
        _ recordingID: String, label: Patch<String?> = .keep, tuneID: Patch<String?> = .keep,
        trimStartMs: Patch<Int64> = .keep, trimEndMs: Patch<Int64?> = .keep, speedPercent: Patch<Int> = .keep,
        pitchCents: Patch<Int> = .keep, isolate: Patch<IsolateSetting> = .keep, isMono: Patch<Bool?> = .keep,
        notes: Patch<String?> = .keep, playerNames: Patch<[String]> = .keep, sourceName: Patch<String?> = .keep,
        sourceURL: Patch<String?> = .keep, key: Patch<String?> = .keep, mode: Patch<String?> = .keep,
        place: Patch<RecordingPlace?> = .keep, at time: Timestamp = .now
    ) async throws {
        try await store.write { writer in
            try writer.updateRecording(
                recordingID, label: label, tuneID: tuneID, trimStartMs: trimStartMs, trimEndMs: trimEndMs,
                speedPercent: speedPercent, pitchCents: pitchCents, isolate: isolate, isMono: isMono, notes: notes,
                playerNames: playerNames, sourceName: sourceName, sourceURL: sourceURL, key: key,
                mode: mode, place: place, at: time)
        }
    }

    public func updateRecordingTuning(_ recordingID: String, _ change: TuningChange, at time: Timestamp = .now)
        async throws
    {
        try await store.write { writer in try writer.updateRecordingTuning(recordingID, change, at: time) }
    }

    public func updateRecordingDate(
        _ recordingID: String, recordedAt: Timestamp?, precision: RecordingPrecision?, at time: Timestamp = .now
    ) async throws {
        try await store.write { writer in
            try writer.updateRecordingDate(recordingID, recordedAt: recordedAt, precision: precision, at: time)
        }
    }

    public func retryUpload(_ recordingID: String, at time: Timestamp = .now) async throws {
        try await store.write { writer in try writer.retryUpload(recordingID, at: time) }
    }

    /// Deletes the audio of every ready recording from this device. It downloads again when
    /// played.
    public func clearDownloadedAudio(at time: Timestamp = .now) async throws {
        try await store.writeDroppingFiles { writer in try writer.clearDownloadedAudio(at: time) }
    }

    /// Files the recordings under `tuneID`. Returns each moved recording's earlier tune, for undo.
    public func linkRecordings(_ ids: [String], to tuneID: String, at time: Timestamp = .now) async throws
        -> [String: String?]
    {
        try await store.write { writer in try writer.linkRecordings(ids, to: tuneID, at: time) }
    }

    public func restoreRecordingTunes(_ earlier: [String: String?], at time: Timestamp = .now) async throws {
        try await store.write { writer in try writer.restoreRecordingTunes(earlier, at: time) }
    }

    /// The recordings among `ids` a delete of all of them keeps, for the question asked first.
    public func recordingsHeldByDelete(_ ids: [String]) async throws -> Set<String> {
        try await store.read { db in try CrosstuneCommands.recordingsHeldByDelete(ids, in: db) }
    }

    /// Deletes the recordings, their local file rows, and their audio on this device, keeping
    /// each split parent a waiting piece still plays from. Audio not yet uploaded stays until the
    /// server confirms the delete.
    public func deleteRecordings(_ ids: [String], at time: Timestamp = .now) async throws -> [String] {
        try await store.writeDroppingFiles { writer in try writer.deleteRecordings(ids, at: time) }
    }

    /// Deletes a recording, its local file row, and its audio on this device. Audio not yet
    /// uploaded stays until the server confirms the delete.
    public func deleteRecording(_ recordingID: String, at time: Timestamp = .now) async throws {
        try await store.writeDroppingFiles { writer in try writer.deleteRecording(recordingID, at: time) }
    }
}
