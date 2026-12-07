import GRDB

/// Work that exists only on this device, so deleting the store would lose it. Events, such as plays,
/// are not part of it.
public enum UnsentWork: Sendable, Equatable {
    /// Recording files not uploaded yet that can still upload.
    case recordings
    /// Scan files not uploaded yet that can still upload.
    case scans
    case edits
    /// Only recordings and scans that cannot reach the account: nothing else waits.
    case onlyUnsendableFiles(UnsendableFiles)

    /// The first kind the store holds, nil with none. Files come first: a file can wait for room with
    /// its queued row, and only its message says how to make that wait end. Unsendable files come
    /// last, since any other unsent work keeps the store either way.
    ///
    /// A file whose row came from the device catalog and that the server refuses never uploads, so
    /// it does not count: the device catalog keeps it.
    static func first(in db: Database) throws -> UnsentWork? {
        let held = try StoreWriter.localOnlyRows(in: db)
        let notUploadedRecordings = try RecordingFile.notUploadedIDs(db)
        let notUploadedScans = try ScanFile.notUploadedIDs(db)
        let edits = try OutboxEntry.edits.fetchAll(db)
        if held.isEmpty, notUploadedRecordings.isEmpty, notUploadedScans.isEmpty, edits.isEmpty { return nil }

        let refusedCopies =
            notUploadedRecordings.isEmpty && notUploadedScans.isEmpty
            ? []
            : try String.fetchSet(
                db,
                CopiedRow.filter(
                    CopiedRow.CodingKeys.refusedReason != nil
                        && [SyncTable.recordings.rawValue, SyncTable.scans.rawValue].contains(
                            CopiedRow.CodingKeys.table)
                ).select(CopiedRow.CodingKeys.accountID))

        let unsentRecordings = notUploadedRecordings.subtracting(refusedCopies)
        let blockedRecordings =
            unsentRecordings.isEmpty
            ? []
            : try String.fetchSet(
                db,
                RecordingFile.filter(CodingKey.localState == LocalFileState.blockedQuota).select(CodingKey.id))
        let heldRecordings =
            held.isEmpty ? [] : try String.fetchSet(db, Recording.filter(keys: held).select(Recording.CodingKeys.id))
        // Only once the upload pass has marked the file failed, so a push answered moments ago
        // still reads as waiting.
        let refusedRecordings =
            unsentRecordings.isEmpty
            ? []
            : try unsentRecordings.intersection(SyncTable.recordings.refusedRowIDs(in: db)).intersection(
                String.fetchSet(
                    db, RecordingFile.filter(CodingKey.localState == LocalFileState.failedUpload).select(CodingKey.id)))
        let unsendableRecordings = heldRecordings.union(unsentRecordings.intersection(blockedRecordings))
            .union(refusedRecordings)
        if !unsentRecordings.isSubset(of: unsendableRecordings) { return .recordings }

        let unsentScans = notUploadedScans.subtracting(refusedCopies)
        let quotaBlockedScans =
            unsentScans.isEmpty
            ? []
            : try String.fetchSet(
                db,
                ScanFile.filter(ScanFile.CodingKeys.error == ScanFile.storageFullError).select(
                    ScanFile.CodingKeys.scanID))
        let heldScans =
            held.isEmpty ? [] : try String.fetchSet(db, ScanRecord.filter(keys: held).select(ScanRecord.CodingKeys.id))
        let refusedScans =
            unsentScans.isEmpty
            ? []
            : try unsentScans.intersection(SyncTable.scans.refusedRowIDs(in: db)).intersection(
                String.fetchSet(
                    db,
                    ScanFile.filter(ScanFile.CodingKeys.error == ScanFile.refusedError).select(
                        ScanFile.CodingKeys.scanID)))
        let unsendableScans = heldScans.union(unsentScans.intersection(quotaBlockedScans)).union(refusedScans)
        if !unsentScans.isSubset(of: unsendableScans) { return .scans }

        let waitForHeldRows = edits.allSatisfy { edit in
            guard edit.op == .upsert else { return false }
            let heldRowID = SyncTable.fileTables.contains(edit.tableName) ? edit.rowID : edit.recordingID
            return heldRowID.map(held.contains) ?? false
        }
        if !waitForHeldRows { return .edits }

        let unsendableFiles = UnsendableFiles(
            recordingIDs: unsendableRecordings, scanIDs: unsendableScans,
            refusedIDs: refusedRecordings.union(refusedScans))
        return unsendableFiles.isEmpty ? nil : .onlyUnsendableFiles(unsendableFiles)
    }

    private typealias CodingKey = RecordingFile.CodingKeys
}

/// The recordings and scans that exist only on this device because they cannot reach the
/// account: the plan has no room for them (held for the free plan's recording limit, or refused for
/// the storage quota), or the server refused them for good. Signing out deletes them, so the person
/// is told how many first. Two values are equal only when they name the same rows, so consent to
/// delete one set never covers another of the same size.
public struct UnsendableFiles: Sendable, Hashable {
    public let recordingIDs: Set<String>
    public let scanIDs: Set<String>
    /// The rows among `recordingIDs` and `scanIDs` the server refused, as opposed to those the plan
    /// has no room for.
    public let refusedIDs: Set<String>

    public init(recordingIDs: Set<String> = [], scanIDs: Set<String> = [], refusedIDs: Set<String> = []) {
        self.recordingIDs = recordingIDs
        self.scanIDs = scanIDs
        self.refusedIDs = refusedIDs
    }

    public var recordings: Int { recordingIDs.count }
    public var scans: Int { scanIDs.count }
    public var isEmpty: Bool { recordingIDs.isEmpty && scanIDs.isEmpty }

    /// Why the files cannot reach the account.
    public enum Reason: Sendable {
        case noRoomInPlan, refused, someOfEach
    }

    public var reason: Reason {
        if refusedIDs.isEmpty { return .noRoomInPlan }
        return refusedIDs == recordingIDs.union(scanIDs) ? .refused : .someOfEach
    }
}
