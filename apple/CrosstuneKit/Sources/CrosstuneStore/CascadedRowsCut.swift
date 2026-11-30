/// A queued change whose `cascaded` list outgrew what one change may carry and was cut, so some
/// rows it deleted locally may stay deleted on this device while the server holds them live.
public struct CascadedRowsCut: Hashable, Sendable {
    public var table: SyncTable
    public var rowID: String
    /// How many refs the list held before the cut.
    public var count: Int
}
