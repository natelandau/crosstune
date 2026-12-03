import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneSync

@MainActor
@Suite(.timeLimit(.minutes(1))) struct SyncTriggersTests {
    let root = TemporaryRoot()
    let store: CrosstuneStore
    let sleeper = ManualSleeper()
    let syncs = Counter()

    init() throws {
        store = try root.open()
    }

    func triggers(isActive: Bool? = true) -> SyncTriggers {
        let syncs = syncs
        return SyncTriggers(store: store, isActive: isActive, sleep: sleeper.sleep, sync: { syncs.count += 1 })
    }

    func putRecording(id: String = "r1", state: String) async throws {
        try await store.write { writer in
            try writer.put(Recording(id: id, tuneID: nil, source: "microphone", addedAt: noon, state: state))
        }
    }

    /// Starts the triggers and waits for the store's first answer to both watches.
    func started(_ triggers: SyncTriggers, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        triggers.start()
        try await eventually(sourceLocation: sourceLocation) {
            triggers.outboxCount != nil && triggers.processing != nil
        }
    }

    @Test func syncsOnLaunchOnReturningToTheForegroundAndOnComingOnline() async throws {
        let triggers = triggers(isActive: false)
        triggers.start()
        #expect(syncs.count == 1)

        triggers.setActive(true)
        #expect(syncs.count == 2)
        triggers.setActive(true)
        #expect(syncs.count == 2)
        triggers.setActive(false)
        #expect(syncs.count == 2)

        triggers.cameOnline()
        #expect(syncs.count == 3)

        triggers.stop()
        triggers.cameOnline()
        triggers.setActive(true)
        #expect(syncs.count == 3)
    }

    @Test func launchSyncsOnceWhenTheSceneReportsItsPhaseAfterStart() async throws {
        let triggers = triggers(isActive: nil)
        triggers.start()
        triggers.setActive(true)
        #expect(syncs.count == 1)

        triggers.setActive(false)
        triggers.setActive(true)
        #expect(syncs.count == 2)
        triggers.stop()
    }

    @Test func syncsOnceAfterABurstOfEditsSettles() async throws {
        let triggers = triggers()
        triggers.start()
        try await createTune(store, title: "A")
        try await eventually { sleeper.requested.count == 1 }
        try await createTune(store, title: "B")
        try await eventually { sleeper.requested.count == 2 }
        #expect(sleeper.requested == [SyncTriggers.writeDebounce, SyncTriggers.writeDebounce])
        // The second edit cancelled the first wait.
        try await eventually { sleeper.pendingCount == 1 }
        #expect(syncs.count == 1)

        sleeper.fire()
        try await eventually { syncs.count == 2 }
        #expect(triggers.isDebouncing == false)
        #expect(sleeper.pendingCount == 0)
        triggers.stop()
    }

    @Test func anEmptyOutboxStartsNoDebounce() async throws {
        let triggers = triggers()
        try await started(triggers)
        #expect(triggers.outboxCount == 0)
        #expect(triggers.isDebouncing == false)
        triggers.stop()
    }

    @Test func stoppingCancelsAPendingDebounce() async throws {
        let triggers = triggers()
        triggers.start()
        try await createTune(store, title: "A")
        try await eventually { sleeper.pendingCount == 1 }

        triggers.stop()

        #expect(triggers.isDebouncing == false)
        try await eventually { sleeper.pendingCount == 0 }
        #expect(syncs.count == 1)
    }

    @Test func eventRowsDoNotScheduleSync() async throws {
        let triggers = triggers()
        try await started(triggers)
        try await recordPlay(store, id: "p1")
        try await recordScanView(store, id: "v1")

        // The watch answers in commit order, so once it has seen this edit it has seen the events.
        try await createTune(store, title: "A")
        // The debounce asks for its wait from its own task, after the count updates.
        try await eventually { triggers.outboxCount == 2 && sleeper.requested.count == 1 }

        #expect(try await store.pendingChangeCount() == 4)
        #expect(sleeper.requested == [SyncTriggers.writeDebounce])
        #expect(syncs.count == 1)
        triggers.stop()
    }

    @Test func aRealEditWithEventsPendingSyncsOnce() async throws {
        let triggers = triggers()
        try await started(triggers)
        try await recordPlay(store, id: "p1")
        try await createTune(store, title: "A")
        try await eventually { triggers.outboxCount == 2 && sleeper.requested.count == 1 }
        #expect(sleeper.requested == [SyncTriggers.writeDebounce])

        sleeper.fire()
        try await eventually { syncs.count == 2 }

        try await recordPlay(store, id: "p2")
        try await createTune(store, title: "B")
        try await eventually { triggers.outboxCount == 4 && sleeper.requested.count == 2 }
        #expect(sleeper.requested == [SyncTriggers.writeDebounce, SyncTriggers.writeDebounce])
        #expect(syncs.count == 2)
        triggers.stop()
    }

    @Test func reEditingAQueuedRowRestartsTheDebounce() async throws {
        let triggers = triggers()
        try await started(triggers)
        let tune = try await createTune(store, title: "A")
        try await eventually { sleeper.requested.count == 1 }

        // The row keeps its one queued entry, so only its new stamp shows the edit.
        var renamed = tune
        renamed.title = "B"
        try await store.write { [renamed] writer in try writer.put(renamed, at: later(1)) }

        try await eventually { sleeper.requested.count == 2 }
        #expect(triggers.outboxCount == 2)
        triggers.stop()
    }

    @Test func pollsWhileARecordingIsProcessingAndStopsOnceNoneRemain() async throws {
        try await putRecording(state: "uploaded")
        let triggers = triggers()
        triggers.start()
        // The put queued a change, so the debounce waits beside the poll.
        try await eventually { sleeper.pendingDurations.contains(SyncTriggers.processingPoll) }

        sleeper.fire(SyncTriggers.processingPoll)
        try await eventually { syncs.count == 2 }
        sleeper.fire(SyncTriggers.processingPoll)
        try await eventually { syncs.count == 3 }
        #expect(sleeper.pendingDurations.contains(SyncTriggers.processingPoll))

        try await putRecording(state: "ready")
        try await eventually { !sleeper.pendingDurations.contains(SyncTriggers.processingPoll) }
        triggers.stop()
    }

    @Test func doesNotPollForADeletedRecording() async throws {
        try await putRecording(state: "processing")
        try await store.write { writer in
            try writer.tombstone(Recording.self, id: "r1")
            try OutboxEntry.deleteAll(writer.db)
        }
        let triggers = triggers()
        try await started(triggers)
        #expect(triggers.processing == false)
        #expect(triggers.isPolling == false)
        triggers.stop()
    }

    @Test func pollsOnlyWhileTheAppIsActive() async throws {
        try await putRecording(state: "processing")
        try await store.write { writer in try OutboxEntry.deleteAll(writer.db) }
        let triggers = triggers(isActive: false)
        try await started(triggers)
        #expect(triggers.processing == true)
        #expect(triggers.isPolling == false)

        triggers.setActive(true)
        #expect(triggers.isPolling)
        try await eventually { sleeper.pendingDurations == [SyncTriggers.processingPoll] }

        triggers.setActive(false)
        #expect(triggers.isPolling == false)
        try await eventually { sleeper.pendingCount == 0 }
        triggers.stop()
    }

    @Test func anEditInTheBackgroundSyncsAtOnce() async throws {
        let triggers = triggers(isActive: false)
        try await started(triggers)
        try await createTune(store, title: "A")

        try await eventually { syncs.count == 2 }
        #expect(sleeper.requested.isEmpty)
        #expect(!triggers.isDebouncing)
        triggers.stop()
    }

    /// The server judges a push in order, so a recording queued before a delete is refused, and the
    /// delete then makes room for it.
    @Test(arguments: [
        // The run that sends it leaves a change queued, so one more run starts, and sends nothing.
        (onlyOnServer: 0, runs: 3),
        // Another device took the place. The run settles nothing, so it starts no other.
        (onlyOnServer: 1, runs: 2),
    ])
    func aRecordingRefusedBeforeADeleteGoesOutInOneLaterRun(onlyOnServer: Int, runs: Int) async throws {
        try await storeEntitlement(store, source: nil)
        try await storeAcceptedRecordings(store, count: 5)
        try await store.write { writer in
            for (id, age) in [("older", 11), ("newer", 12)] as [(String, Int64)] {
                try writer.put(
                    Recording(id: id, createdAt: later(age), tuneID: nil, source: "microphone", addedAt: noon))
            }
            try writer.tombstone(Recording.self, id: "r1")
        }
        let api = FakeSyncAPI()
        var stored = 5 + onlyOnServer
        api.respondToPush = { changes in
            changes.map { change in
                if change.op == .delete {
                    stored -= 1
                } else if stored >= 5 {
                    return FakeSyncAPI.refusedForPlan(change)
                } else {
                    stored += 1
                }
                return FakeSyncAPI.applied(change)
            }
        }
        let engine = SyncEngine(
            store: store, api: api, uploads: FakeUploadTransport(), isOffline: { false }, sleep: sleeper.sleep)
        let triggers = SyncTriggers(
            store: store, isActive: true, sleep: sleeper.sleep, sync: { Task { await engine.sync() } })

        triggers.start()
        for run in 1..<runs {
            try await eventually { api.pulls.count == run && engine.status == .idle }
            // Each of these runs settles one of the three queued changes.
            try await eventually { triggers.outboxCount == 3 - run && sleeper.pendingCount == 1 }
            sleeper.fire()
        }
        try await eventually { api.pulls.count == runs && engine.status == .idle }

        #expect(api.pushes.map { $0.map(\.id) } == [["older", "newer", "r1"], ["older"]])
        let waits = sleeper.requested.count
        // The watch answers in commit order, so once it has seen this edit it has seen the last run.
        try await createTune(store, title: "A")
        try await eventually { triggers.outboxCount == 6 - runs && sleeper.pendingCount == 1 }
        #expect(sleeper.requested.count == waits + 1)
        triggers.stop()
        engine.stop()
    }

    @Test func leavingTheForegroundFlushesAPendingEdit() async throws {
        let triggers = triggers(isActive: true)
        try await started(triggers)
        try await createTune(store, title: "A")
        try await eventually { triggers.isDebouncing }
        #expect(syncs.count == 1)

        triggers.setActive(false)
        #expect(syncs.count == 2)
        #expect(!triggers.isDebouncing)
        triggers.stop()
    }
}

@MainActor final class HoldLog {
    private(set) var names: [String] = []
    private(set) var ended = 0

    /// How many holds are taken and not yet ended.
    var held: Int { names.count - ended }

    func take(_ name: String) -> any BackgroundTimeHold {
        names.append(name)
        return Hold(log: self)
    }

    private final class Hold: BackgroundTimeHold {
        let log: HoldLog
        init(log: HoldLog) { self.log = log }
        func end() { log.ended += 1 }
    }
}
