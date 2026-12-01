import GRDB

/// Where each delete this device made of a recording or scan, while its file was not uploaded
/// yet, stands with the server.
public struct FileDeleteStates: Sendable {
    /// Rows still deleted here whose delete the server has not confirmed: their file stays.
    public var waiting: Set<String> = []
    /// Rows the server holds deleted: their file can go.
    public var confirmed: Set<String> = []
    /// Rows live again, because the server refused the delete: their file uploads as before.
    public var live: Set<String> = []
}

/// The rows of one table whose file a delete kept, each with the `server_seq` the row held at
/// the delete, or nil when the row queued its own delete.
typealias AwaitedFileDeletes = [String: Int64?]

/// The awaited deletes by table, as stored under ``MetaKey/filesAwaitingDelete``.
private typealias AwaitedFileDeletesByTable = [String: AwaitedFileDeletes]

extension StoreWriter {
    /// Keeps the unsent files of rows just tombstoned until the server confirms each delete, since
    /// a refused delete brings the row back and the file is the only copy. Call in the delete's
    /// write, after the tombstones and their queued deletes, only for rows that write turned from
    /// live to deleted: an already deleted row's file is the transfer pass's to drop.
    func keepFilesUntilDeleteConfirmed(_ table: SyncTable, ids: [String]) throws {
        guard !ids.isEmpty else { return }
        var stored = try Self.storedAwaitedFileDeletes(in: db)
        var awaited = stored[table.rawValue] ?? [:]
        // A row deleted again replaces any older baseline, which belonged to a refused delete.
        for id in ids {
            let queued = try Outbox.hasEntry(db, table: table, rowID: id)
            let serverSeq: Int64? = queued ? nil : try Self.rowState(of: table, id: id, in: db)?.serverSeq ?? 0
            awaited[id] = .some(serverSeq)
        }
        stored[table.rawValue] = awaited
        try Meta.set(db, .filesAwaitingDelete, to: stored)
    }

    /// Stops awaiting the deletes of `ids`, once their files dropped or their rows came back.
    public func forgetFileDeletes(_ table: SyncTable, ids: some Collection<String>) throws {
        guard !ids.isEmpty else { return }
        var stored = try Self.storedAwaitedFileDeletes(in: db)
        guard var awaited = stored[table.rawValue] else { return }
        let before = awaited.count
        for id in ids { awaited.removeValue(forKey: id) }
        guard awaited.count != before else { return }
        stored[table.rawValue] = awaited.isEmpty ? nil : awaited
        try Meta.set(db, .filesAwaitingDelete, to: stored)
    }

    /// Sorts the awaited deletes of `table`: the one rule that decides whether a kept file still
    /// holds the only copy. The transfer pass drops a file only once its delete is confirmed, and
    /// sign-out counts every other kept file as unsent. A confirmed row is a tombstone here, or
    /// gone, with no change queued, and the server has written it since the delete: a row that
    /// queued its own delete needs nothing more, since that delete settled. A row deleted only
    /// through its parent, such as a scan under a deleted tune, also needs a `server_seq` other
    /// than at the delete, or one of 0 for a row the server never stored: a refused tune delete
    /// leaves its scans deleted here with nothing queued until a pull brings them back. Read
    /// inside a transaction.
    public static func fileDeleteStates(_ table: SyncTable, in db: Database) throws -> FileDeleteStates {
        var states = FileDeleteStates()
        guard let awaited = try storedAwaitedFileDeletes(in: db)[table.rawValue], !awaited.isEmpty else {
            return states
        }
        for (id, baseline) in awaited {
            let row = try rowState(of: table, id: id, in: db)
            if let row, row.live {
                states.live.insert(id)
                continue
            }
            // A scan stored live under a tune still deleted here reads as not live, yet the tune's
            // delete may still be refused, so only the row's own tombstone confirms.
            let deletedHere = row?.deleted ?? true
            let serverWrote = baseline == nil || baseline == 0 || row.map { $0.serverSeq != baseline } ?? true
            if deletedHere, serverWrote, try !Outbox.hasEntry(db, table: table, rowID: id) {
                states.confirmed.insert(id)
            } else {
                states.waiting.insert(id)
            }
        }
        return states
    }

    private static func storedAwaitedFileDeletes(in db: Database) throws -> AwaitedFileDeletesByTable {
        try Meta.value(db, .filesAwaitingDelete, as: AwaitedFileDeletesByTable.self) ?? [:]
    }

    /// The stored row's state, nil when it is not here. A scan is live only while its tune is.
    private static func rowState(of table: SyncTable, id: String, in db: Database) throws
        -> (live: Bool, deleted: Bool, serverSeq: Int64)?
    {
        switch table {
        case .recordings:
            guard let row = try Recording.fetchOne(db, key: id) else { return nil }
            return (row.deletedAt == nil, row.deletedAt != nil, row.serverSeq)
        case .scans:
            guard let row = try ScanRecord.fetchOne(db, key: id) else { return nil }
            let live =
                try Bool.fetchOne(
                    db, sql: "SELECT EXISTS(\(ScanRecord.liveIDsSQL) AND s.id = ?)", arguments: [id]) ?? false
            return (live, row.deletedAt != nil, row.serverSeq)
        default:
            throw FileDeleteTableUnsupported(table: table.rawValue)
        }
    }
}

/// A file delete was awaited for a table whose rows own no file on this device.
public struct FileDeleteTableUnsupported: Error, CustomStringConvertible {
    public let table: String

    public var description: String { "expected recordings or scans for a kept file, got \(table)" }
}
