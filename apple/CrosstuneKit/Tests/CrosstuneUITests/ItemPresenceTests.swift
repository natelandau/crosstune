import CrosstuneTestSupport
import Observation
import Testing

@testable import CrosstuneUI

/// A sync a test ends by hand, to see what a page shows while it runs and after.
@MainActor
final class HeldSync {
    private(set) var started = 0
    private var waiting: [CheckedContinuation<Bool, Never>] = []

    /// A page's tracker that waits on this sync.
    func tracker(isOnline: Bool = true) -> SyncSinceOpen {
        SyncSinceOpen(run: { await self.run() }, isOnline: { isOnline })
    }

    func finish(clean: Bool) {
        let ending = waiting
        waiting = []
        for run in ending { run.resume(returning: clean) }
    }

    private func run() async -> Bool {
        started += 1
        return await withCheckedContinuation { waiting.append($0) }
    }
}

/// Whether a page's item is on this device, as its read last said.
@MainActor
@Observable
private final class LocalRead {
    var found: Bool?
}

@MainActor @Suite struct ItemPresenceTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        var foundLocally = false
        var wasShown = false
        var syncedSinceOpen = false
        var lastSyncFailed = false
        var isOnline = true
        let expected: ItemPresence

        var testDescription: String { name }
    }

    @Test(arguments: [
        Case(name: "missing, no sync finished since open", expected: .loading),
        Case(name: "found before any sync", foundLocally: true, expected: .present),
        Case(name: "sync finished with the item", foundLocally: true, syncedSinceOpen: true, expected: .present),
        Case(name: "sync finished without the item", syncedSinceOpen: true, expected: .gone),
        Case(name: "offline", isOnline: false, expected: .gone),
        Case(name: "sync failed", lastSyncFailed: true, expected: .gone),
        Case(name: "deleted after the page showed it", wasShown: true, expected: .gone),
    ])
    func judgesTheItem(_ item: Case) {
        let presence = ItemPresence.judge(
            foundLocally: item.foundLocally, wasShown: item.wasShown, syncedSinceOpen: item.syncedSinceOpen,
            lastSyncFailed: item.lastSyncFailed, isOnline: item.isOnline)
        #expect(presence == item.expected)
    }

    @Test(arguments: [true, false])
    func aMissingItemWaitsForTheSyncItStarts(clean: Bool) async throws {
        let sync = HeldSync()
        let read = LocalRead()
        let tracker = sync.tracker()
        tracker.follow { read.found }
        read.found = false
        try await eventually { sync.started == 1 }
        #expect(tracker.presence(foundLocally: false) == .loading)

        sync.finish(clean: clean)
        try await eventually { tracker.presence(foundLocally: false) == .gone }
    }

    @Test func anItemShownOnceIsGoneAtOnce() async throws {
        let sync = HeldSync()
        let read = LocalRead()
        let tracker = sync.tracker()
        tracker.follow { read.found }
        read.found = true
        try await eventually { tracker.wasShown }
        #expect(tracker.presence(foundLocally: false) == .gone)
    }
}
