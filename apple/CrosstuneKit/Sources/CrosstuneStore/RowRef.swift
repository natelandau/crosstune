/// A row named by table and id, as a queued change's `cascaded` list names the rows its delete
/// removed locally.
public struct RowRef: Codable, Hashable, Sendable {
    public var table: SyncTable
    public var id: String

    public init(table: SyncTable, id: String) {
        self.table = table
        self.id = id
    }
}
