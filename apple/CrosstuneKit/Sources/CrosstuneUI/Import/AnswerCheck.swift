import CrosstuneCommands
import CrosstuneStore
import CrosstuneSync

/// Whether one press may send photos or texts to be read with AI.
///
/// The person can have turned AI off on another device, which this one learns only from a sync. So the
/// first check of a press syncs before it trusts a yes that is stored here, and later checks of the
/// same press read the stored answer alone. The app can be in the background for long, so the first
/// check after its return syncs again.
@MainActor
final class AnswerCheck {
    /// How long the person waits for the sync before they are asked.
    private static let longestSync: Duration = .seconds(5)

    private let kind: AIReadKind
    private let store: CrosstuneStore
    private let sync: (@Sendable () async -> Bool)?
    private let sleep: Sleeper
    private let isDeclined: Bool
    private var syncing: Task<Bool, Never>?
    private var isCancelled = false
    /// Nil until the first check has ended.
    private var firstResult: Bool?
    /// Changes when a check that is still under way must start again.
    private var restartCount = 0

    /// Whether the checks trust the stored answer without a sync.
    private var skipsSync: Bool

    /// Whether the press must lead to the question about AI, as its sync brought no yes.
    var needsQuestion: Bool { sync != nil && !skipsSync && firstResult == false }

    /// - Parameters:
    ///   - sync: Syncs the account, and says whether the server's answers of now are stored here. Nil
    ///     without an account.
    ///   - skipsSync: Whether the press is itself the newest answer, which needs no sync until the app
    ///     returns from the background.
    ///   - isDeclined: Whether the person said Not Now to what the press sends. A stored yes then says
    ///     nothing.
    ///   - sleep: Waits out the time that the sync gets.
    init(
        _ kind: AIReadKind, in store: CrosstuneStore, sync: (@Sendable () async -> Bool)?, skipsSync: Bool = false,
        isDeclined: Bool = false, sleep: @escaping Sleeper = liveSleeper
    ) {
        self.kind = kind
        self.store = store
        self.sync = sync
        self.skipsSync = skipsSync
        self.isDeclined = isDeclined
        self.sleep = sleep
    }

    /// Asks the check of the newest press right before a send, as only that press counts. A press can come
    /// while an earlier one still waits. Nil from `newest` means that nothing may go out any more.
    ///
    /// - Parameter waitUntilReady: Returns once no question about losing the import shows and the app is not
    ///   in the background, and says whether it had to wait. The answer can have changed in that time.
    static func isAllowed(
        byNewest newest: () -> AnswerCheck?, waitUntilReady: () async -> Bool
    ) async -> Bool {
        var checked: AnswerCheck?
        var isAllowed = false
        while let check = newest() {
            if await waitUntilReady() {
                checked = nil
            } else if check === checked {
                return isAllowed
            } else {
                checked = check
                isAllowed = await check.isAllowed()
            }
        }
        return false
    }

    /// Ask right before each send. A sync that fails or takes too long gives no, so the person is asked.
    func isAllowed() async -> Bool {
        while true {
            let restartCount = restartCount
            let isAllowed = await isAllowedNow()
            guard restartCount == self.restartCount else { continue }
            if firstResult == nil { firstResult = isAllowed }
            return isAllowed
        }
    }

    /// Makes the next check sync, also after a press that needed no sync. Call it when the app returns from
    /// the background, where a sync can fail and an answer from another device does not arrive.
    func forgetSync() {
        skipsSync = false
        syncing?.cancel()
        syncing = nil
        firstResult = nil
        restartCount += 1
    }

    private func isAllowedNow() async -> Bool {
        // The question comes anyway, with nothing to wait for.
        guard !isDeclined, await AIPermission.isGiven(for: kind, in: store) else { return false }
        // The person can have left the page during that read.
        guard !isCancelled, !Task.isCancelled else { return false }
        guard let sync, !skipsSync else { return true }
        let syncing = syncing ?? Task { [sleep] in await Self.ends(sync, sleep: sleep) }
        self.syncing = syncing
        let isSynced = await withTaskCancellationHandler {
            await syncing.value
        } onCancel: {
            syncing.cancel()
        }
        // The sync waits outside the queue of the answers, as it can take long.
        guard isSynced else { return false }
        return await AIPermission.isGiven(for: kind, in: store) && !isCancelled
    }

    /// Ends the wait for the sync, once the person has left the page or made another press. This one then
    /// sends nothing.
    func cancel() {
        isCancelled = true
        syncing?.cancel()
    }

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
