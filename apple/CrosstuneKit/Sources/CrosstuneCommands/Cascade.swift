import CrosstuneStore

extension StoreWriter {
    /// Deletes a row and every row the server's cascade takes with it, so the device removes and
    /// keeps the same rows the server does. Every delete command goes through it, so no command
    /// walks dependents by hand.
    ///
    /// Dependents go as ``StoreWriter/deleteDependents(of:id:at:)`` deletes them. The row's
    /// queued delete names every dependent tombstoned here, a child's dependents ahead of the
    /// child. Deleted recordings and scans let go of their local-only hold and of each local file
    /// the server already holds, so call it inside `writeDroppingFiles`. A deleted tune is no
    /// longer held for a revival, so nothing a pull kept for it is sent again.
    ///
    /// The row is tombstoned last, at `time` or past the newest dependent it removed, so its
    /// delete is never older than an edit of this device's that it takes with it.
    ///
    /// - Returns: The dependents tombstoned here, in the order the row's delete names them.
    /// - Throws: ``CascadeTableUnsupported`` when `table` or a table the graph reaches has no
    ///   stored rows.
    @discardableResult
    public func deleteCascading(_ table: SyncTable, id: String, at time: Timestamp) throws -> [RowRef] {
        let tombstoned = try deleteCascadingLeavingRevivalHold(table, id: id, at: time)
        if table == .tunes { try clearRevivalHolds([id]) }
        return tombstoned
    }

    /// Deletes as ``deleteCascading(_:id:at:)`` does, but leaves a deleted tune's revival hold for
    /// the caller to clear. Call when deleting several tunes, to clear their holds in one write.
    func deleteCascadingLeavingRevivalHold(_ table: SyncTable, id: String, at time: Timestamp) throws -> [RowRef] {
        let recordType = try Self.cascadeRecordType(table)
        let dependents = try deleteDependents(of: table, id: id, at: time)
        let rootStamp = try tombstone(recordType, id: id, at: max(time, dependents.newestTombstoneStamp ?? time))
        let root = RowRef(table: table, id: id)
        try dropLocalState(ofDeleted: (rootStamp == nil ? [] : [root]) + dependents.tombstoned)
        try releaseLocalOnlyHolds(of: [root] + dependents.deleted)
        try nameCascaded(dependents.tombstoned, on: recordType, id: id)
        return dependents.tombstoned
    }
}
