/// A server error the recorder was told about.
public struct ServerErrorNote: Equatable, Sendable {
    public let status: Int
    public let traceID: String?

    public init(status: Int, traceID: String?) {
        self.status = status
        self.traceID = traceID
    }
}
