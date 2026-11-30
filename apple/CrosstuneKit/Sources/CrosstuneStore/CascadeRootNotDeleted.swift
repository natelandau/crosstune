/// A cascade named its dependents on a root row that has no queued change and is not deleted
/// locally, so no change could carry the refs.
public struct CascadeRootNotDeleted: Error, CustomStringConvertible {
    public let table: SyncTable
    public let id: String
    public let rowExists: Bool

    public var description: String {
        "expected \(table.rawValue) \(id) to be deleted locally, got \(rowExists ? "a live row" : "no row")"
    }
}
