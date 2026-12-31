import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneSync

@MainActor
@Suite(.timeLimit(.minutes(1))) struct EventsPullTests {
    let root = TemporaryRoot()
    let store: CrosstuneStore
    let api = FakeSyncAPI()
    let sleeper = ManualSleeper()

    init() throws {
        store = try root.open()
    }

    func engine(isOffline: @escaping @MainActor () -> Bool = { false }) -> SyncEngine {
        SyncEngine(
            store: store, api: api, uploads: FakeUploadTransport(), isOffline: isOffline,
            batchSize: SyncEngine.pushBatchSize, sleep: sleeper.sleep,
            transferPass: {})
    }

    func eventsCursor() async throws -> Int64? {
        try await store.meta(.eventsCursor, as: Int64.self)
    }

    func storedIDs() async throws -> [String] {
        try await store.read { db in
            try String.fetchAll(
                db,
                sql: """
                    SELECT id FROM play_events UNION ALL SELECT id FROM practice_sessions
                    UNION ALL SELECT id FROM scan_views UNION ALL SELECT id FROM status_changes
                    """)
        }
    }

    @Test func eventsPullKeepsAppliedPagesWhenALaterPageFails() async throws {
        api.eventsQueue = [
            .success(
                EventsPage(
                    rows: [PulledEvent(table: "play_events", row: serverPlay(id: "p1", serverSeq: 5))], nextSince: 5,
                    hasMore: true)),
            .failure(URLError(.networkConnectionLost)),
        ]
        let engine = engine()

        await engine.pullEvents()

        #expect(api.eventPulls == [0, 5])
        #expect(try await eventsCursor() == 5)
        #expect(try await storedIDs() == ["p1"])

        await engine.pullEvents()
        #expect(api.eventPulls == [0, 5, 5])
    }

    @Test func pullEventsDoesNothingOffline() async throws {
        let engine = engine(isOffline: { true })

        await engine.pullEvents()

        #expect(api.eventPulls.isEmpty)
        #expect(try await eventsCursor() == nil)
    }

    @Test func aPushedPlayKeepsTheServersSeq() async throws {
        let play = try await recordPlay(store, id: "p1")

        await engine().sync()

        let sent = try #require(api.pushes.first?.first)
        #expect(sent.table == .playEvents)
        #expect(sent.op == .upsert)
        #expect(sent.updatedAt == play.createdAt)
        #expect(
            sent.data == [
                "created_at": .string(noon.iso), "context": .string("row"), "started_at": .string(noon.iso),
                "listened_ms": .integer(12_000), "recording_id": .string("r1"), "link_id": .null,
                "list_id": .null, "tune_id": .null, "timed": .bool(true), "skipped": .bool(false),
                "repeated": .bool(false), "opened_externally": .bool(false), "service": .null,
            ])
        let stored = try await store.read { db in try PlayEvent.fetchOne(db, key: "p1") }
        #expect(stored?.serverSeq == 1)
        #expect(try await store.pendingChangeCount() == 0)
    }

    /// Starts an events pull whose request is held, then a sync, and returns once the sync waits
    /// behind it.
    func syncQueuedBehindAHeldEventsPull(
        _ engine: SyncEngine,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> (
        release: CheckedContinuation<Void, Never>, pulling: Task<Void, Never>, syncing: Task<Void, Never>
    ) {
        var held: CheckedContinuation<Void, Never>?
        api.onEvents = { await withCheckedContinuation { held = $0 } }
        let pulling = Task { await engine.pullEvents() }
        try await eventually(sourceLocation: sourceLocation) { held != nil }
        let syncing = Task { await engine.sync() }
        try await eventually(sourceLocation: sourceLocation) { engine.queuedTurns == 2 }
        return (try #require(held, sourceLocation: sourceLocation), pulling, syncing)
    }

    @Test func aSyncWaitsForAnEventsPullInFlight() async throws {
        try await createTune(store, title: "X")
        let engine = engine()
        let (release, pulling, syncing) = try await syncQueuedBehindAHeldEventsPull(engine)

        release.resume()
        await pulling.value
        await syncing.value

        #expect(api.log == ["events-start", "events-end", "push"])
        #expect(api.pulls == [0])
    }

    @Test func aSyncWaitingBehindAnEventsPullStopsWithTheEngine() async throws {
        try await createTune(store, title: "X")
        let engine = engine()
        let (release, pulling, syncing) = try await syncQueuedBehindAHeldEventsPull(engine)

        engine.stop()
        release.resume()
        await pulling.value
        await syncing.value

        #expect(api.log == ["events-start", "events-end"])
        #expect(api.pulls.isEmpty)
        #expect(engine.status == .idle)
    }
}
