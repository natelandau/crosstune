/// Reads what an import was given, one piece of work at a time. Reading a large file takes much memory,
/// so a read that the person started waits for the end of one that they left.
actor ImportParser {
    /// Runs `work`, which stops early once the task is cancelled.
    ///
    /// - Throws: `CancellationError` once the task is cancelled, so neither a part of the result nor an
    ///   error that the cancel caused comes out.
    func run<Value: Sendable>(_ work: @Sendable () throws -> Value) throws -> Value {
        try Task.checkCancellation()
        let result = Result { try work() }
        try Task.checkCancellation()
        return try result.get()
    }
}
