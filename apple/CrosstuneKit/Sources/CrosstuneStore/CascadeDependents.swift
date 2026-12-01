import CrosstuneVocabulary
import GRDB

/// A delete reached a table that has no stored rows to delete: an event table, or a table in
/// the published cascade graph that this client does not know.
public struct CascadeTableUnsupported: Error, CustomStringConvertible {
    public let table: String

    public var description: String {
        "expected a synced table with stored rows in the delete cascade, got \(table)"
    }
}

/// The rows a walk of the published cascade graph below one row reached.
public struct CascadedDependents: Sendable {
    /// The rows the walk tombstoned, each row's own dependents ahead of it.
    public var tombstoned: [RowRef]
    /// Every row on a `delete` edge, live or already deleted, for the local cleanup.
    public var deleted: [RowRef]
    /// The newest stamp among the rows the walk tombstoned, or nil when it tombstoned none.
    /// Unfiled rows keep their stamp and do not count.
    public var newestTombstoneStamp: Timestamp?
}

extension StoreWriter {
    /// Deletes a row's dependents the way the server's cascade does, without touching the row
    /// itself. Commands delete through `deleteCascading`, never through this directly: it exists
    /// so the store can bring the device to the server's state for a tune whose revival the
    /// server refused.
    ///
    /// Follows `Vocabulary.cascadeEdges` depth first. A child on a `delete` edge is tombstoned
    /// and queues its own delete only when it has a pending change, except a user tune, whose
    /// queued edit is dropped instead; a child on an `unfile` edge stays live with the column
    /// cleared, its `updated_at` unchanged and nothing queued, as the server writes it.
    ///
    /// - Throws: ``CascadeTableUnsupported`` when a table the graph reaches has no stored rows.
    public func deleteDependents(of table: SyncTable, id: String, at time: Timestamp) throws -> CascadedDependents {
        try deleteDependents(of: table, id: id, at: time, keeping: [])
    }

    /// Deletes a row's dependents as ``deleteDependents(of:id:at:)`` does, but leaves each row in
    /// `keeping` as it is, while its own dependents are still walked.
    func deleteDependents(
        of table: SyncTable, id: String, at time: Timestamp, keeping: Set<RowRef>
    ) throws -> CascadedDependents {
        var dependents = CascadedDependents(tombstoned: [], deleted: [], newestTombstoneStamp: nil)
        try deleteDependents(of: table, id: id, at: time, keeping: keeping, into: &dependents)
        return dependents
    }

    /// Lets go of each local file of recordings and scans this write tombstoned that the server
    /// already holds, so call it inside `writeDroppingFiles`. A file not uploaded yet is the only
    /// copy, since a refused delete brings its row back: it stays, with any background upload of
    /// it stopped, until the server confirms the delete and the transfer pass drops it. Pass only
    /// rows this write tombstoned: a row already deleted keeps its file for the transfer pass,
    /// which drops it or restores the row.
    public func dropLocalState(ofDeleted rows: [RowRef]) throws {
        var unsentRecordings: [String] = []
        var unsentScans: [String] = []
        for ref in rows {
            switch ref.table {
            case .recordings:
                guard var file = try RecordingFile.fetchOne(db, key: ref.id) else { continue }
                guard file.fileName != nil, file.localState.isNotUploaded, file.localState != .capturing else {
                    try file.delete(db)
                    continue
                }
                unsentRecordings.append(ref.id)
                if file.handoff != nil {
                    // A background task sends a hand-off without reading the row. A refused
                    // delete starts the upload over with a new slot.
                    file.handoff = nil
                    file.localState = .captured
                    try file.update(db)
                }
            case .scans:
                guard let file = try ScanFile.fetchOne(db, key: ref.id) else { continue }
                guard file.origin == .captured else {
                    try file.delete(db)
                    continue
                }
                unsentScans.append(ref.id)
            default: break
            }
        }
        try keepFilesUntilDeleteConfirmed(.recordings, ids: unsentRecordings)
        try keepFilesUntilDeleteConfirmed(.scans, ids: unsentScans)
    }

    /// Lets go of the local-only hold of the deleted recordings and scans among `rows`.
    public func releaseLocalOnlyHolds(of rows: [RowRef]) throws {
        try releaseLocalOnlyRows(rows.filter { SyncTable.premiumOnly.contains($0.table) }.map(\.id))
    }

    /// Drops a user tune's queued edit ahead of its tune's delete, which names the user tune in
    /// `cascaded`. A user tune never moves to another tune, so the tune's delete always covers it
    /// on the server. Turned into a delete of its own, the edit would read there as the musician
    /// removing the user tune, which a later revival of the tune never restores. A queued delete
    /// is the musician's own and stays.
    private func dropQueuedUserTuneEdit(_ id: String) throws {
        guard let entry = try Outbox.entry(db, table: .userTunes, rowID: id), entry.op == .upsert else { return }
        try entry.delete(db)
    }

    /// The record type a cascade stores `table`'s rows as.
    ///
    /// - Throws: ``CascadeTableUnsupported`` when `table` has no stored rows.
    public static func cascadeRecordType(_ table: SyncTable) throws -> any SyncedRecord.Type {
        guard let recordType = table.recordType else { throw CascadeTableUnsupported(table: table.rawValue) }
        return recordType
    }

    private func deleteDependents(
        of table: SyncTable, id: String, at time: Timestamp, keeping: Set<RowRef>,
        into dependents: inout CascadedDependents
    ) throws {
        for edge in Vocabulary.cascadeEdges where edge.parent == table.rawValue {
            guard let childTable = SyncTable(rawValue: edge.child) else {
                throw CascadeTableUnsupported(table: edge.child)
            }
            let childType = try Self.cascadeRecordType(childTable)
            switch edge.action {
            case .unfile:
                try unfileChildren(
                    childType, column: edge.column, parentID: id,
                    keeping: Set(keeping.filter { $0.table == childTable }.map(\.id)))
            case .delete:
                for childID in try childIDs(childType, column: edge.column, parentID: id) {
                    let ref = RowRef(table: childTable, id: childID)
                    try deleteDependents(of: childTable, id: childID, at: time, keeping: keeping, into: &dependents)
                    guard !keeping.contains(ref) else { continue }
                    if childTable == .userTunes { try dropQueuedUserTuneEdit(childID) }
                    if let stamp = try tombstone(childType, id: childID, at: time, enqueueDelete: false) {
                        dependents.tombstoned.append(ref)
                        dependents.newestTombstoneStamp = max(stamp, dependents.newestTombstoneStamp ?? stamp)
                    }
                    dependents.deleted.append(ref)
                }
            }
        }
    }

    /// Every row under the parent, already deleted ones included, so a live grandchild under a
    /// deleted child still goes. Sorted by id, the order the web client reads them in, so a cut
    /// `cascaded` list keeps the same refs on both clients.
    private func childIDs<Record: SyncedRecord>(_: Record.Type, column: String, parentID: String) throws -> [String] {
        try Record.filter(Column(column) == parentID).order(Column("id")).select(Column("id"), as: String.self)
            .fetchAll(db)
    }

    private func unfileChildren<Record: SyncedRecord>(
        _: Record.Type, column: String, parentID: String, keeping: Set<String>
    ) throws {
        try Record.filter(Column(column) == parentID && Column("deleted_at") == nil && !keeping.contains(Column("id")))
            .updateAll(db, Column(column).set(to: nil))
    }
}
