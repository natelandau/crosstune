import GRDB
import Testing

@testable import CrosstuneStore

/// A queued change as the fixtures/outbox and sync cases state it, in wire field names.
///
/// `cascaded` compares as a set, so it is kept sorted by table, then id, in code point order,
/// the order a case lists it in. An empty list and an absent one differ.
public struct SharedCaseOutboxEntry: Codable, Hashable, Sendable {
    public struct Ref: Codable, Hashable, Sendable {
        public let table: String
        public let id: String
    }

    public let table: String
    public let rowID: String
    public let op: String
    public let updatedAt: String
    public let data: JSONObject?
    public let cascaded: [Ref]?
    /// True for an entry a revival queued to send a row again; nil otherwise, never false.
    public let resent: Bool?

    enum CodingKeys: String, CodingKey {
        case table
        case rowID = "row_id"
        case op
        case updatedAt = "updated_at"
        case data
        case cascaded
        case resent
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        table = try container.decode(String.self, forKey: .table)
        rowID = try container.decode(String.self, forKey: .rowID)
        op = try container.decode(String.self, forKey: .op)
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
        data = try container.decodeIfPresent(JSONObject.self, forKey: .data)
        cascaded = Self.sorted(try container.decodeIfPresent([Ref].self, forKey: .cascaded))
        resent = try container.decodeIfPresent(Bool.self, forKey: .resent)
    }

    public init(_ entry: OutboxEntry) {
        table = entry.tableName.rawValue
        rowID = entry.rowID
        op = entry.op.rawValue
        updatedAt = entry.updatedAt.iso
        data = entry.data
        cascaded = Self.sorted(entry.cascaded?.map { Ref(table: $0.table.rawValue, id: $0.id) })
        resent = entry.isRevivalResend ? true : nil
    }

    private static func sorted(_ refs: [Ref]?) -> [Ref]? {
        guard let refs else { return nil }
        // UTF-8 byte order is code point order.
        return refs.sorted { a, b in
            a.table == b.table
                ? a.id.utf8.lexicographicallyPrecedes(b.id.utf8)
                : a.table.utf8.lexicographicallyPrecedes(b.table.utf8)
        }
    }

    /// The `cascaded` refs to queue, empty when the entry names none.
    public func rowRefs() throws -> [RowRef] {
        try (cascaded ?? []).map { ref in
            RowRef(table: try #require(SyncTable(rawValue: ref.table), "cascaded table \(ref.table)"), id: ref.id)
        }
    }

    /// Queues each entry in order through the client's own enqueue, as a case's starting outbox.
    public static func enqueue(_ entries: [SharedCaseOutboxEntry], in db: Database) throws {
        for entry in entries {
            let table = try #require(SyncTable(rawValue: entry.table), "table \(entry.table)")
            let op = try #require(OutboxEntry.Operation(rawValue: entry.op), "op \(entry.op)")
            let updatedAt = try #require(Timestamp(iso: entry.updatedAt), "updated_at \(entry.updatedAt)")
            try Outbox.enqueue(
                db, table: table, rowID: entry.rowID, op: op, updatedAt: updatedAt, data: entry.data,
                cascaded: try entry.rowRefs(), isRevivalResend: entry.resent == true)
        }
    }

    /// The outbox in queue order, to compare with a case's expected outbox.
    public static func queued(in db: Database) throws -> [SharedCaseOutboxEntry] {
        try OutboxEntry.order(OutboxEntry.CodingKeys.seq).fetchAll(db).map(SharedCaseOutboxEntry.init)
    }
}
