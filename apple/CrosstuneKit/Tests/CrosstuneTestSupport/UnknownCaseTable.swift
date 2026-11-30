/// A case row in a table the sync case reader has no record type for.
public struct UnknownCaseTable: Error, CustomStringConvertible {
    public let table: String
    public var description: String { "a case names table \(table), which this reader has no record type for" }
}
