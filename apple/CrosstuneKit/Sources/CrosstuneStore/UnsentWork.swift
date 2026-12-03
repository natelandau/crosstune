import GRDB

/// Work that exists only on this device, so deleting the store would lose it. Events, such as plays,
/// are not part of it.
public enum UnsentWork: Sendable, Equatable {
    /// Recording files not uploaded yet, or edits that all wait for a held recording.
    case recordings
    case scans
    case edits

    /// The first kind the store holds, nil with none. Files come first: a file can wait for room with
    /// its queued row, and only its message says how to make that wait end.
    static func first(in db: Database) throws -> UnsentWork? {
        if try RecordingFile.notUploadedCount(db) > 0 { return .recordings }
        if try ScanFile.notUploadedCount(db) > 0 { return .scans }
        let edits = try OutboxEntry.edits.fetchAll(db)
        if edits.isEmpty { return nil }
        let held = try StoreWriter.localOnlyRows(in: db)
        let waitForHeldRecordings = edits.allSatisfy { edit in
            guard edit.op == .upsert else { return false }
            let recordingID = edit.tableName == .recordings ? edit.rowID : edit.recordingID
            return recordingID.map(held.contains) ?? false
        }
        return waitForHeldRecordings ? .recordings : .edits
    }
}
