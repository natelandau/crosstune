import CrosstuneCommands
import CrosstuneStore
import CrosstuneSync

/// Whether one press may send photos or texts to be read with AI.
///
/// The person can have turned AI off on another device, which this one learns only from a sync. So the
/// first check of a press syncs before it trusts a yes that is stored here, and later checks of the
/// same press read the stored answer alone.
@MainActor
final class AnswerCheck {
    /// How long the person waits for the sync before they are asked.
    private static let longestSync: Duration = .seconds(5)

    private let kind: AIReadKind
    private let store: CrosstuneStore
    private let sync: (@Sendable () async -> Bool)?
    private let sleep: Sleeper
    private var syncing: Task<Bool, Never>?

    /// - Parameters:
    ///   - sync: Syncs the account, and says whether the server's answers of now are stored here. Nil
    ///     without an account, and for a press that is itself the answer.
    ///   - sleep: Waits out the time that the sync gets.
    init(
        _ kind: AIReadKind, in store: CrosstuneStore, sync: (@Sendable () async -> Bool)?,
        sleep: @escaping Sleeper = liveSleeper
    ) {
        self.kind = kind
        self.store = store
        self.sync = sync
        self.sleep = sleep
    }

    /// Ask right before each send. A sync that fails or takes too long gives no, so the person is asked.
    func isAllowed() async -> Bool {
        // The question comes anyway, with nothing to wait for.
        guard await AIPermission.isGiven(for: kind, in: store) else { return false }
        guard let sync else { return true }
        let syncing = syncing ?? Task { [sleep] in await Self.ends(sync, sleep: sleep) }
        self.syncing = syncing
        let isSynced = await withTaskCancellationHandler {
            await syncing.value
        } onCancel: {
            syncing.cancel()
        }
        // The sync waits outside the queue of the answers, as it can take long.
        guard isSynced else { return false }
        return await AIPermission.isGiven(for: kind, in: store)
    }

    /// Ends the wait for the sync, once the person has left the page. The press then sends nothing.
    func cancel() { syncing?.cancel() }

    private nonisolated static func ends(_ sync: @escaping @Sendable () async -> Bool, sleep: @escaping Sleeper) async
        -> Bool
    {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { await sync() }
            group.addTask {
                // It throws once the sync has ended.
                try? await sleep(longestSync)
                return false
            }
            let isSynced = await group.next() == true
            group.cancelAll()
            return isSynced && !Task.isCancelled
        }
    }
}
