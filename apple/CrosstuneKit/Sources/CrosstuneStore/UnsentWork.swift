import GRDB

/// Work that exists only on this device, so clearing the store would lose it. Events, such as plays,
/// are not part of it.
enum UnsentWork {
    /// Whether the store holds a recording or scan whose file the server lacks, or an edit still
    /// waiting to send. Call it before clearing a folder, which then keeps it.
    static func exists(in db: Database) throws -> Bool {
        try fileExists(in: db) || OutboxEntry.edits.fetchCount(db) > 0
    }

    /// Whether the store holds a recording or scan whose file the server lacks. Edits waiting to
    /// send do not count.
    static func fileExists(in db: Database) throws -> Bool {
        let files = try filesServerLacks(in: db)
        return !files.recordingIDs.isEmpty || !files.scanIDs.isEmpty
    }

    /// Whether the store holds a recording or scan whose file the server lacks that a Review of kept
    /// data lists: one not deleted here. A row deleted here keeps the folder while its delete is
    /// unconfirmed, but no list names it, so it alone leaves nothing to review.
    static func reviewableFileExists(in db: Database) throws -> Bool {
        let files = try filesServerLacks(in: db)
        if !files.recordingIDs.isEmpty {
            let deleted = try String.fetchSet(
                db,
                Recording.filter(keys: files.recordingIDs).filter(Recording.CodingKeys.deletedAt != nil)
                    .select(Recording.CodingKeys.id))
            if !files.recordingIDs.subtracting(deleted).isEmpty { return true }
        }
        guard !files.scanIDs.isEmpty else { return false }
        return try !String.fetchSet(db, sql: ScanRecord.liveIDsSQL).isDisjoint(with: files.scanIDs)
    }

    /// The recordings and scans whose file the server lacks: not uploaded yet, held for the plan's
    /// limit, or refused. A refused row copied from the device catalog is left out, since the device
    /// catalog keeps its own copy. Rows deleted here are in it while their delete is unconfirmed.
    static func filesServerLacks(in db: Database) throws -> (recordingIDs: Set<String>, scanIDs: Set<String>) {
        let held = try StoreWriter.localOnlyRows(in: db)
        let notUploadedRecordings = try RecordingFile.notUploadedIDs(db)
        let notUploadedScans = try ScanFile.notUploadedIDs(db)
        let refusedCopies =
            notUploadedRecordings.isEmpty && notUploadedScans.isEmpty ? [] : try refusedCopiedFileRows(in: db)
        let heldRecordings =
            held.isEmpty ? [] : try String.fetchSet(db, Recording.filter(keys: held).select(Recording.CodingKeys.id))
        let heldScans =
            held.isEmpty ? [] : try String.fetchSet(db, ScanRecord.filter(keys: held).select(ScanRecord.CodingKeys.id))
        return (
            notUploadedRecordings.subtracting(refusedCopies).union(heldRecordings),
            notUploadedScans.subtracting(refusedCopies).union(heldScans)
        )
    }

    /// The recordings and scans copied from the device catalog that the server refused for good.
    private static func refusedCopiedFileRows(in db: Database) throws -> Set<String> {
        try String.fetchSet(
            db,
            CopiedRow.filter(
                CopiedRow.CodingKeys.refusedReason != nil
                    && [SyncTable.recordings.rawValue, SyncTable.scans.rawValue].contains(CopiedRow.CodingKeys.table)
            ).select(CopiedRow.CodingKeys.accountID))
    }
}
