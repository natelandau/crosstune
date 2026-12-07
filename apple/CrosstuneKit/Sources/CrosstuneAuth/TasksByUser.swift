/// One kind of work under way on each user's folder, such as a store closing, each entry kept until
/// its task ends, so later work on that folder can wait for it. A newer task for the same user
/// replaces the entry, and an older task that ends after it leaves the newer entry in place.
@MainActor
final class TasksByUser {
    private var tasks: [String: Task<Void, Never>] = [:]

    /// The task under way for `userID`, nil when none is.
    subscript(userID: String) -> Task<Void, Never>? { tasks[userID] }

    /// The users with a task under way.
    var userIDs: Set<String> { Set(tasks.keys) }

    /// The tasks under way for every user but `userID`.
    func tasks(except userID: String) -> [Task<Void, Never>] {
        tasks.filter { $0.key != userID }.map(\.value)
    }

    /// Records `task` as `userID`'s until it ends.
    func register(_ task: Task<Void, Never>, for userID: String) {
        tasks[userID] = task
        Task { [weak self] in
            await task.value
            if self?.tasks[userID] == task { self?.tasks[userID] = nil }
        }
    }
}
