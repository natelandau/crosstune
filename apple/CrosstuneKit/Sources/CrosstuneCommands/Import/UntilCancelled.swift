// A file from a stranger can take seconds to read, and a person who leaves must not wait for it. The
// readers do not throw when their task is cancelled: they stop early, and what they give is then
// incomplete. So a caller in a task checks for cancellation before it uses what a reader gave or
// threw.

/// Asks now and then whether the task is cancelled, for a loop with very many short steps.
struct CancellationCheck {
    private static let stepsBetweenChecks = 256

    private var steps = 0

    /// Call it once for each step.
    mutating func isCancelled() -> Bool {
        defer { steps += 1 }
        return steps.isMultiple(of: Self.stepsBetweenChecks) && Task.isCancelled
    }
}

/// The elements of another sequence, up to the moment that the task is cancelled.
struct UntilCancelled<Base: Sequence>: Sequence, IteratorProtocol {
    private var base: Base.Iterator
    private var check = CancellationCheck()

    fileprivate init(_ base: Base) { self.base = base.makeIterator() }

    mutating func next() -> Base.Element? { check.isCancelled() ? nil : base.next() }
}

extension Sequence {
    /// The same elements, for a loop that must end soon after its task is cancelled.
    func untilCancelled() -> UntilCancelled<Self> { UntilCancelled(self) }
}
