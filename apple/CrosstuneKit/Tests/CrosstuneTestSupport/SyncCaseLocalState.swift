import CrosstuneStore

/// A local database as a sync case states it: rows by table, the outbox, both cursors, the
/// recordings and scans kept local until subscribed, the tunes held for a revival with the rows
/// kept for them, and the fields no stored row of a table may carry.
public struct SyncCaseLocalState: Decodable, Sendable {
    /// A row kept live or filed for a held tune: its local `updated_at` when kept, and the
    /// `deleted_at` of the tombstone it drops to, or nil for a recording kept filed.
    public struct KeptRow: Decodable, Hashable, Sendable {
        public let table: String
        public let id: String
        public let updatedAt: String
        public let deletedAt: String?

        enum CodingKeys: String, CodingKey {
            case table, id
            case updatedAt = "updated_at"
            case deletedAt = "deleted_at"
        }
    }

    public let rows: [String: [JSONObject]]
    public let outbox: [SharedCaseOutboxEntry]
    public let pullCursor: Int64
    public let eventsCursor: Int64
    public let localOnly: [String]?
    public let revivalHolds: [String]?
    public let revivalKeptRows: [KeptRow]?
    public let absentFields: [String: [String]]?

    enum CodingKeys: String, CodingKey {
        case rows, outbox
        case pullCursor = "pull_cursor"
        case eventsCursor = "events_cursor"
        case localOnly = "local_only"
        case revivalHolds = "revival_holds"
        case revivalKeptRows = "revival_kept_rows"
        case absentFields = "absent_fields"
    }
}
