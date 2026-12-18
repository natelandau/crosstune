import CrosstuneVocabulary
import Foundation
import GRDB

/// A change waiting to be pushed. A row has at most one: the newest write carries the whole
/// row and keeps the place of the first.
public struct OutboxEntry: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public enum Operation: String, Codable, Sendable {
        case upsert
        case delete
    }

    public static let databaseTableName = "outbox"

    public var seq: Int64?
    public var tableName: SyncTable
    public var rowID: String
    public var op: Operation
    public var updatedAt: Timestamp
    /// The row's change data for an upsert; nil for a delete.
    public var data: JSONObject?
    /// The rows this device deleted locally because it deleted this row, so the server can send
    /// back any of them it still holds live. A delete in `Vocabulary.cascadingTables` always holds
    /// a list, empty when it names no rows. Any other entry with none is nil, as is an entry
    /// queued before the column existed, which the server reads as a client that names none.
    public var cascaded: [RowRef]?
    /// Whether a revival queued this upsert to send the row again, rather than the musician
    /// editing it. A re-send never brings back a tune the server deleted again since. A local
    /// edit of the row replaces the entry and clears it.
    public var isRevivalResend = false

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case seq
        case tableName = "table_name"
        case rowID = "row_id"
        case op
        case updatedAt = "updated_at"
        case data
        case cascaded
        case isRevivalResend = "is_revival_resend"
    }

    public static func databaseJSONEncoder(for column: String) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }
}

/// A queued change as a push sends it: the entry, and the version of its row this device held
/// when the batch was read.
public struct PendingChange: Hashable, Sendable {
    public var entry: OutboxEntry
    /// The row's `server_seq`, 0 for a row the server has never sent back; nil for a delete.
    public var baseServerSeq: Int64?

    public init(entry: OutboxEntry, baseServerSeq: Int64?) {
        self.entry = entry
        self.baseServerSeq = baseServerSeq
    }
}

extension OutboxEntry {
    /// Every queued change but an event row's: the ones that schedule a sync and that sign-out
    /// waits for. An event row waits for a sync something else starts.
    public static var edits: QueryInterfaceRequest<OutboxEntry> {
        filter(!SyncTable.eventTables.map(\.rawValue).contains(CodingKeys.tableName))
    }

    /// Whether a change to the row waits to be pushed, so the server may not have the row yet.
    public static func isQueued(_ db: Database, table: SyncTable, rowID: String) throws -> Bool {
        try filter(CodingKeys.tableName == table.rawValue && CodingKeys.rowID == rowID).fetchCount(db) > 0
    }
}

enum Outbox {
    /// Queues a change, replacing the row's pending entry in place so it keeps its `seq`. The new
    /// entry keeps every `cascaded` ref of the one it replaces, since those rows stay deleted
    /// locally whatever the new change is. Returns the cut when the merged refs first pass
    /// `Vocabulary.maxCascadedRows`, which the API refuses a whole push over, for the caller to
    /// report; an entry already at the cap was reported.
    @discardableResult
    static func enqueue(
        _ db: Database, table: SyncTable, rowID: String, op: OutboxEntry.Operation,
        updatedAt: Timestamp, data: JSONObject?, cascaded added: [RowRef] = [], isRevivalResend: Bool = false
    ) throws -> CascadedRowsCut? {
        assert(table != .entitlements, "the server writes the entitlements row; the client never pushes it")
        let earlier = try entry(db, table: table, rowID: rowID)?.cascaded ?? []
        var merged: [RowRef] = []
        var seen = Set<RowRef>()
        for ref in earlier + added where seen.insert(ref).inserted { merged.append(ref) }
        var cut: CascadedRowsCut?
        if merged.count > Vocabulary.maxCascadedRows {
            if earlier.count < Vocabulary.maxCascadedRows {
                cut = CascadedRowsCut(table: table, rowID: rowID, count: merged.count)
            }
            merged.removeLast(merged.count - Vocabulary.maxCascadedRows)
        }
        // A cascading table's delete always carries `cascaded`, even an empty list, since the
        // server reads a list as every row the device deleted and a missing one as a client that
        // names none.
        let namesRows =
            !merged.isEmpty || (op == .delete && Vocabulary.cascadingTables.contains(table.rawValue))
        let entry = OutboxEntry(
            tableName: table, rowID: rowID, op: op, updatedAt: updatedAt, data: data,
            cascaded: namesRows ? merged : nil, isRevivalResend: isRevivalResend)
        try entry.upsert(db)
        return cut
    }

    static func entry(_ db: Database, table: SyncTable, rowID: String) throws -> OutboxEntry? {
        try OutboxEntry
            .filter(OutboxEntry.CodingKeys.tableName == table.rawValue && OutboxEntry.CodingKeys.rowID == rowID)
            .fetchOne(db)
    }

    static func hasEntry(_ db: Database, table: SyncTable, rowID: String) throws -> Bool {
        try entry(db, table: table, rowID: rowID) != nil
    }
}
