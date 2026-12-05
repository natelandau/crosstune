import GRDB

/// Work that exists only on this device, so deleting the store would lose it. Events, such as plays,
/// are not part of it.
public enum UnsentWork: Sendable, Equatable {
    /// Recording files not uploaded yet that the plan has room for.
    case recordings
    /// Scan files not uploaded yet that the plan has room for.
    case scans
    case edits
    /// Only recordings and scans the plan has no room for in the account: nothing else waits.
    case onlyPlanLeftovers(PlanLeftovers)

    /// The first kind the store holds, nil with none. Files come first: a file can wait for room with
    /// its queued row, and only its message says how to make that wait end. Plan leftovers come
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
        let recordingLeftovers = heldRecordings.union(unsentRecordings.intersection(blockedRecordings))
        if !unsentRecordings.isSubset(of: recordingLeftovers) { return .recordings }

        let unsentScans = notUploadedScans.subtracting(refusedCopies)
        let refusedScans =
            unsentScans.isEmpty
            ? []
            : try String.fetchSet(
                db,
                ScanFile.filter(ScanFile.CodingKeys.error == ScanFile.storageFullError).select(
                    ScanFile.CodingKeys.scanID))
        let heldScans =
            held.isEmpty ? [] : try String.fetchSet(db, ScanRecord.filter(keys: held).select(ScanRecord.CodingKeys.id))
        let scanLeftovers = heldScans.union(unsentScans.intersection(refusedScans))
        if !unsentScans.isSubset(of: scanLeftovers) { return .scans }

        let waitForHeldRows = edits.allSatisfy { edit in
            guard edit.op == .upsert else { return false }
            let heldRowID = SyncTable.fileTables.contains(edit.tableName) ? edit.rowID : edit.recordingID
            return heldRowID.map(held.contains) ?? false
        }
        if !waitForHeldRows { return .edits }

        let leftovers = PlanLeftovers(recordingIDs: recordingLeftovers, scanIDs: scanLeftovers)
        return leftovers.isEmpty ? nil : .onlyPlanLeftovers(leftovers)
    }

    private typealias CodingKey = RecordingFile.CodingKeys
}

/// The recordings and scans that exist only on this device because the account's plan has no room
/// for them: held for the free plan's recording limit, or refused for the storage quota. Signing
/// out deletes them, so the person is told how many first. Two values are equal only when they
/// name the same rows, so consent to delete one set never covers another of the same size.
public struct PlanLeftovers: Sendable, Hashable {
    public let recordingIDs: Set<String>
    public let scanIDs: Set<String>

    public init(recordingIDs: Set<String> = [], scanIDs: Set<String> = []) {
        self.recordingIDs = recordingIDs
        self.scanIDs = scanIDs
    }

    public var recordings: Int { recordingIDs.count }
    public var scans: Int { scanIDs.count }
    public var isEmpty: Bool { recordingIDs.isEmpty && scanIDs.isEmpty }
}
