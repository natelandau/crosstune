import CrosstuneStore

/// A local database as a sync case states it: rows by table, the outbox, both cursors, the
/// recordings and scans kept local until subscribed, and the fields no stored row of a table may
/// carry.
public struct SyncCaseLocalState: Decodable, Sendable {
    public let rows: [String: [JSONObject]]
    public let outbox: [SharedCaseOutboxEntry]
    public let pullCursor: Int64
    public let eventsCursor: Int64
    public let localOnly: [String]?
    public let absentFields: [String: [String]]?

    enum CodingKeys: String, CodingKey {
        case rows, outbox
        case pullCursor = "pull_cursor"
        case eventsCursor = "events_cursor"
        case localOnly = "local_only"
        case absentFields = "absent_fields"
    }
}
