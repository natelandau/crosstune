// A file from a stranger can take seconds to read, and a person who leaves must not wait for it. A
// reader throws out of its loops once its task is cancelled, so no code ever has a part of a result.
//
// Only a reader of a source checks for that. The review, the write, and the export run in tasks that
// can be cancelled at any time, so nothing that they call may depend on the state of the task.

/// Ends a reader's loop with very many short steps once the task is cancelled.
struct CancellationCheck {
    /// Says whether the task is cancelled. A test can end a read at each of its checks.
    @TaskLocal static var isTaskCancelled: @Sendable () -> Bool = { Task.isCancelled }

    private static let stepsBetweenChecks = 256

    private var steps = 0

    /// Checks at the first step and then now and then. Call it once for each step.
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    mutating func step() throws {
        defer { steps += 1 }
        if steps.isMultiple(of: Self.stepsBetweenChecks) { try Self.checkNow() }
    }

    /// Checks at once, for the start of long work that cannot be stopped.
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    static func checkNow() throws {
        if isTaskCancelled() { throw CancellationError() }
    }
}
