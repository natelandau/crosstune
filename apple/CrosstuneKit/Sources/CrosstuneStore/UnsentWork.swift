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
    static func first(in db: Database) throws -> UnsentWork? {
        let held = try StoreWriter.localOnlyRows(in: db)

        let unsentRecordings = try RecordingFile.notUploadedIDs(db)
        let blockedRecordings = try String.fetchSet(
            db,
            RecordingFile.filter(CodingKey.localState == LocalFileState.blockedQuota).select(CodingKey.id))
        let heldRecordings = try String.fetchSet(db, Recording.filter(keys: held).select(Recording.CodingKeys.id))
        let recordingLeftovers = heldRecordings.union(unsentRecordings.intersection(blockedRecordings))
        if !unsentRecordings.isSubset(of: recordingLeftovers) { return .recordings }

        let unsentScans = try ScanFile.notUploadedIDs(db)
        let refusedScans = try String.fetchSet(
            db,
            ScanFile.filter(ScanFile.CodingKeys.error == ScanFile.storageFullError).select(ScanFile.CodingKeys.scanID))
        let heldScans = try String.fetchSet(db, ScanRecord.filter(keys: held).select(ScanRecord.CodingKeys.id))
        let scanLeftovers = heldScans.union(unsentScans.intersection(refusedScans))
        if !unsentScans.isSubset(of: scanLeftovers) { return .scans }

        let waitForHeldRows = try OutboxEntry.edits.fetchAll(db).allSatisfy { edit in
            guard edit.op == .upsert else { return false }
            let heldRowID = SyncTable.fileTables.contains(edit.tableName) ? edit.rowID : edit.recordingID
            return heldRowID.map(held.contains) ?? false
        }
        if !waitForHeldRows { return .edits }

        let leftovers = PlanLeftovers(recordings: recordingLeftovers.count, scans: scanLeftovers.count)
        return leftovers.isEmpty ? nil : .onlyPlanLeftovers(leftovers)
    }

    private typealias CodingKey = RecordingFile.CodingKeys
}

/// The recordings and scans that exist only on this device because the account's plan has no room
/// for them: held for the free plan's recording limit, or refused for the storage quota. Signing
/// out deletes them, so the person is told how many first.
public struct PlanLeftovers: Sendable, Hashable {
    public let recordings: Int
    public let scans: Int

    public init(recordings: Int, scans: Int) {
        self.recordings = recordings
        self.scans = scans
    }

    public var isEmpty: Bool { recordings == 0 && scans == 0 }
}
