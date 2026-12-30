/// Reads what an import was given, one piece of work at a time. Reading a large file takes much memory,
/// so a read that the person started waits for the end of one that they left, also in another window.
actor ImportParser {
    /// The one that every import of the app reads with.
    static let shared = ImportParser()

    /// Runs `work`, whose readers throw once the task is cancelled.
    ///
    /// - Throws: `CancellationError` once the task is cancelled, also in place of what `work` gave or
    ///   threw by then.
    func run<Value: Sendable>(_ work: @Sendable () throws -> Value) throws -> Value {
        try Task.checkCancellation()
        let result = Result { try work() }
        try Task.checkCancellation()
        return try result.get()
    }
}
