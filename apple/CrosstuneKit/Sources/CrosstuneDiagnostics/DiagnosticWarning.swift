/// Something worth a look that left no feature failed, sent as a warning rather than an error.
public enum DiagnosticWarning: Sendable, Hashable {
    /// A queued change named more locally deleted rows than one change may carry, so this device
    /// may keep some of them deleted while the server holds them live. `count` is the number of
    /// refs before the cut.
    case cascadedRowsCut(table: String, rowID: String, count: Int)
}
