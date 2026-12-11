import CrosstuneAuth
import CrosstuneSync
import Observation

/// Whether a list, tune, or recording page has its item to show.
enum ItemPresence: Equatable, Sendable {
    /// The page shows its loading state.
    case loading
    case present
    case gone

    /// Judges a page's item. An item missing from this device may still arrive with the next
    /// sync, so the page calls it gone only once a sync has finished since it opened, or once
    /// no sync can tell: the device is offline or the sync failed. An item the page has shown
    /// that then goes is gone at once, since its delete has already landed here.
    static func judge(
        foundLocally: Bool, wasShown: Bool, syncedSinceOpen: Bool, lastSyncFailed: Bool, isOnline: Bool
    ) -> ItemPresence {
        if foundLocally { return .present }
        if wasShown || syncedSinceOpen || lastSyncFailed || !isOnline { return .gone }
        return .loading
    }
}

/// The sync a page waits for before it calls its item gone. Made when the page opens; the first
/// read that misses the item starts a sync, and this records how that sync ended.
@MainActor
@Observable
final class SyncSinceOpen {
    /// Runs one sync and says whether it finished clean.
    typealias Run = @MainActor () async -> Bool

    private(set) var syncedSinceOpen = false
    private(set) var lastSyncFailed = false
    private(set) var wasShown = false
    @ObservationIgnored private let run: Run?
    @ObservationIgnored private let isOnline: @MainActor () -> Bool
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var syncing: Task<Void, Never>?

    /// - Parameters:
    ///   - run: The sync to wait for, nil where nothing syncs, which judges from local data.
    ///   - isOnline: Whether the device can reach the server now.
    init(run: Run? = nil, isOnline: @escaping @MainActor () -> Bool = { true }) {
        self.run = run
        self.isOnline = isOnline
    }

    /// Waits for `engine`'s next sync, while `session` says whether the device is online. With
    /// no engine, as for a catalog that never syncs, the page judges from local data.
    convenience init(engine: SyncEngine?, session: AccountSession?) {
        var run: Run?
        if let engine {
            run = {
                await engine.sync()
                return engine.status == .idle
            }
        }
        self.init(run: run, isOnline: { session?.isOffline != true })
    }

    isolated deinit {
        following?.cancel()
        syncing?.cancel()
    }

    /// Follows the page's reads of its item: `found` is nil until the first read lands, then
    /// whether the item is on this device.
    func follow(_ found: @escaping @MainActor () -> Bool?) {
        following?.cancel()
        following = Task { [weak self] in
            for await read in Observations({ @MainActor in found() }) {
                guard let self, let read else { continue }
                if read { wasShown = true } else { startSync() }
            }
        }
    }

    /// What the page shows of an item that is, or is not, on this device now.
    func presence(foundLocally: Bool) -> ItemPresence {
        ItemPresence.judge(
            foundLocally: foundLocally, wasShown: wasShown, syncedSinceOpen: syncedSinceOpen,
            lastSyncFailed: lastSyncFailed,
            // With nothing to sync, nothing can arrive, as when offline.
            isOnline: run != nil && isOnline())
    }

    private func startSync() {
        guard let run, syncing == nil, !wasShown else { return }
        syncing = Task { [weak self] in
            let clean = await run()
            guard let self else { return }
            if clean { syncedSinceOpen = true } else { lastSyncFailed = true }
        }
    }
}
