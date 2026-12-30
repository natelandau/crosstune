import CrosstuneAPI
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneStore
@testable import CrosstuneSync

@MainActor
@Suite(.timeLimit(.minutes(1))) struct SyncEngineTests {
    let root = TemporaryRoot()
    let store: CrosstuneStore
    let api = FakeSyncAPI()
    let sleeper = ManualSleeper()

    init() throws {
        store = try root.open()
    }

    func engine(
        isOffline: @escaping @MainActor () -> Bool = { false }, batchSize: Int = SyncEngine.pushBatchSize,
        now: @escaping @MainActor () -> Date = Date.init
    ) -> SyncEngine {
        // The transfer loop has its own suite; a real pass here would add its own backoff sleeps.
        SyncEngine(
            store: store, api: api, uploads: FakeUploadTransport(), isOffline: isOffline, batchSize: batchSize,
            sleep: sleeper.sleep, transferPass: {},
            now: now)
    }

    func tuneCount() async throws -> Int {
        try await store.read { db in try Tune.fetchCount(db) }
    }

    @Test func copiesForExportLandOnlyWhereAsked() async throws {
        let engine = engine()
        let folder = root.url.appending(path: "export-copies-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        try await engine.fetchRecordingCopy("r1", to: folder.appending(path: "r1.m4a"))
        try await engine.fetchScanCopy("s1", to: folder.appending(path: "s1.jpg"))

        #expect(api.transfers == ["url r1", "get r1", "scan-url s1", "get s1"])
        #expect(try Data(contentsOf: folder.appending(path: "r1.m4a")) == api.objectData)
        #expect(try Data(contentsOf: folder.appending(path: "s1.jpg")) == api.objectData)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path(percentEncoded: false)).isEmpty)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: store.scansFolder.path(percentEncoded: false)).isEmpty)
        #expect(try await store.read { db in try RecordingFile.fetchCount(db) + ScanFile.fetchCount(db) } == 0)
    }

    @Test func pushesTheOutboxThenPullsUntilHasMoreIsFalse() async throws {
        let tune = try await createTune(store, title: "X")
        api.pullQueue = [
            PullPage(
                rows: [PulledRow(table: .tunes, row: serverTune(id: "a", serverSeq: 10))], nextSince: 10, hasMore: true),
            PullPage(
                rows: [PulledRow(table: .tunes, row: serverTune(id: "b", serverSeq: 12))], nextSince: 12, hasMore: false
            ),
        ]
        let engine = engine()
        var seenDuringRun: [SyncStatus] = []
        api.onRequest = { seenDuringRun.append(engine.status) }

        await engine.sync()

        #expect(api.pushes.first?.map(\.id).contains(tune.id) == true)
        #expect(api.pushes.first?.first?.data?["id"] == nil)
        #expect(api.pulls == [0, 10])
        #expect(try await store.meta(.pullCursor, as: Int64.self) == 12)
        #expect(try await tuneCount() == 3)
        #expect(try await store.pendingChangeCount() == 0)
        #expect(Set(seenDuringRun) == [.syncing])
        #expect(engine.status == .idle)
    }

    @Test func sendsTheRowsADeleteRemovedLocallyWithItsChange() async throws {
        let tune = try await createTune(store, title: "X")
        try await store.write { writer in
            try OutboxEntry.deleteAll(writer.db)
            try writer.tombstone(Tune.self, id: tune.id, at: later(1))
            try writer.nameCascaded([RowRef(table: .userTunes, id: "ut1")], on: Tune.self, id: tune.id)
        }

        await engine().sync()

        let sent = try #require(api.pushes.first?.first)
        #expect(sent.id == tune.id)
        #expect(sent.cascaded == [RowRef(table: .userTunes, id: "ut1")])
    }

    @Test func sendsAnEmptyListWithADeleteThatRemovedNoRowsLocally() async throws {
        let tune = try await createTune(store, title: "X")
        try await store.write { writer in
            try OutboxEntry.deleteAll(writer.db)
            try writer.tombstone(Tune.self, id: tune.id, at: later(1))
        }

        await engine().sync()

        let sent = try #require(api.pushes.first?.first)
        #expect(sent.id == tune.id)
        #expect(sent.cascaded == [])
    }

    /// The server clears a value a job filled only for a change made against the row it stores
    /// now, so each upsert names the version of the row this device last held.
    @Test func sendsTheVersionOfTheRowThisDeviceLastHeldWithEachUpsert() async throws {
        let tune = try await createTune(store, title: "v1")
        let deleted = try await createTune(store, title: "Deleted")
        api.respondToPush = { changes in
            changes.map { change in
                var row = FakeSyncAPI.echo(change)
                row?["server_seq"] = .integer(42)
                return PushResult(table: change.table, id: change.id, status: .applied, row: row)
            }
        }
        let engine = engine()

        await engine.sync()

        let created = try #require(api.pushes.first?.first { $0.id == tune.id })
        #expect(created.baseServerSeq == 0)
        let stored = try await store.read { db in try Tune.fetchOne(db, key: tune.id) }
        #expect(stored?.serverSeq == 42)

        var edited = try #require(stored)
        edited.title = "v2"
        let sent = edited
        try await store.write { writer in
            try writer.put(sent, at: later(1))
            try writer.tombstone(Tune.self, id: deleted.id, at: later(1))
        }
        await engine.sync()

        let second = try #require(api.pushes.last)
        #expect(second.first { $0.id == tune.id }?.baseServerSeq == 42)
        #expect(second.first { $0.id == deleted.id }?.op == .delete)
        #expect(second.first { $0.id == deleted.id }?.baseServerSeq == nil)
    }

    /// How the server answers the first push in ``aClearMadeWhileAnEditIsInFlightSendsTheVersionThatEditMade``.
    enum InFlightAnswer: CaseIterable {
        case storedAsSent
        case storedAnotherValue
        case storedAnotherTime
        /// The device already holds a newer version than the answer's, as after a pull.
        case olderThanTheDevicesCopy

        /// The version the clear names on its push.
        var expectedBase: Int64 {
            switch self {
            case .storedAsSent: 42
            case .storedAnotherValue, .storedAnotherTime: 0
            case .olderThanTheDevicesCopy: 50
            }
        }
    }

    /// A clear made while an earlier edit is in flight must name the version that edit made, or
    /// the server keeps the value the clear removes. The version advances only when the server
    /// stored what was sent, at the time it was sent, and only ever forward.
    @Test(arguments: InFlightAnswer.allCases)
    func aClearMadeWhileAnEditIsInFlightSendsTheVersionThatEditMade(answer: InFlightAnswer) async throws {
        var created = try await createTune(store, title: "v1")
        created.key = "D"
        let keyed = created
        try await store.write { writer in try writer.put(keyed, at: later(1)) }
        let store = store
        api.respondToPush = { changes in
            var cleared = keyed
            cleared.key = nil
            let sent = cleared
            try await store.write { writer in
                try writer.put(sent, at: later(5_000))
                if answer == .olderThanTheDevicesCopy {
                    try writer.db.execute(
                        sql: "UPDATE tunes SET server_seq = 50 WHERE id = ?", arguments: [keyed.id])
                }
            }
            return changes.map { change in
                var row = FakeSyncAPI.echo(change)
                row?["server_seq"] = .integer(42)
                switch answer {
                case .storedAnotherValue: row?["title"] = .string("Theirs")
                case .storedAnotherTime: row?["updated_at"] = .string(later(2).iso)
                case .storedAsSent, .olderThanTheDevicesCopy: break
                }
                return PushResult(table: change.table, id: change.id, status: .applied, row: row)
            }
        }
        let engine = engine()

        await engine.sync()

        let stored = try #require(try await store.read { db in try Tune.fetchOne(db, key: keyed.id) })
        #expect(stored.serverSeq == answer.expectedBase)
        #expect(stored.title == "v1")
        #expect(stored.key == nil)
        #expect(try await store.pendingChanges(limit: 10).map { $0.data?["key"] } == [.null])

        api.respondToPush = { changes in changes.map { PushResult(table: $0.table, id: $0.id, status: .applied) } }
        await engine.sync()
        let clear = try #require(api.pushes.last?.first { $0.id == keyed.id })
        #expect(clear.data?["key"] == .null)
        #expect(clear.baseServerSeq == answer.expectedBase)
    }

    @Test func keepsAnEntryWrittenWhileItsBatchWasInFlightAndPushesItNext() async throws {
        let tune = try await createTune(store, title: "v1")
        let store = store
        api.respondToPush = { changes in
            var edited = tune
            edited.title = "v2"
            let sent = edited
            try await store.write { writer in try writer.put(sent, at: later(5_000)) }
            return changes.map { PushResult(table: $0.table, id: $0.id, status: .applied, row: FakeSyncAPI.echo($0)) }
        }
        let engine = engine()

        await engine.sync()

        let pending = try await store.pendingChanges(limit: 10)
        #expect(pending.map { $0.data?["title"] } == [.string("v2")])

        api.respondToPush = { changes in changes.map { PushResult(table: $0.table, id: $0.id, status: .applied) } }
        await engine.sync()
        #expect(try await store.pendingChangeCount() == 0)
        #expect(api.pushes.count == 2)
    }

    @Test func overwritesTheLocalRowWithTheServersOnAStaleResult() async throws {
        let tune = try await createTune(store, title: "Mine")
        api.respondToPush = { changes in
            changes.map { change in
                change.id == tune.id
                    ? PushResult(
                        table: .tunes, id: tune.id, status: .stale,
                        row: serverTune(id: tune.id, title: "Theirs", serverSeq: 7))
                    : PushResult(table: change.table, id: change.id, status: .applied)
            }
        }
        let engine = engine()

        await engine.sync()

        let stored = try await store.read { db in try Tune.fetchOne(db, key: tune.id) }
        #expect(stored?.title == "Theirs")
        #expect(stored?.serverSeq == 7)
        #expect(try await store.pendingChangeCount() == 0)
    }

    @Test func endsOfflineWithoutARequestWhileTheDeviceIsOffline() async throws {
        try await createTune(store, title: "X")
        let offline = Toggle(true)
        let engine = engine(isOffline: { offline.isOn })

        await engine.sync()

        #expect(engine.status == .offline)
        #expect(api.pushes.isEmpty)
        #expect(api.pulls.isEmpty)
        #expect(sleeper.requested == [.seconds(1)])

        offline.isOn = false
        sleeper.fire()
        try await eventually { engine.status == .idle }
        #expect(api.pushes.count == 1)
        #expect(try await store.pendingChangeCount() == 0)
        engine.stop()
    }

    @Test func goesOfflineOnANetworkFailureAndRetriesWithBackoff() async throws {
        api.failure = URLError(.notConnectedToInternet)
        let engine = engine()

        await engine.sync()
        #expect(engine.status == .offline)

        api.failure = nil
        sleeper.fire()
        try await eventually { engine.status == .idle }
        #expect(sleeper.requested == [.seconds(1)])
    }

    @Test func backsOffThroughTheSequenceAndStartsOverAfterASuccess() async throws {
        api.failure = APIStatusError(status: 500)
        let engine = engine()

        await engine.sync()
        for count in 2...9 {
            sleeper.fire()
            try await eventually { sleeper.requested.count == count }
        }
        #expect(sleeper.requested == [1, 2, 4, 8, 16, 32, 60, 60, 60].map { .seconds($0) })
        #expect(engine.status == .error)

        api.failure = nil
        sleeper.fire()
        try await eventually { engine.status == .idle }

        api.failure = APIStatusError(status: 500)
        await engine.sync()
        #expect(sleeper.requested.last == .seconds(1))
        engine.stop()
    }

    @Test func reportsErrorForAServerFailureAndStopCancelsTheRetry() async throws {
        api.failure = APIStatusError(status: 500)
        let engine = engine()

        await engine.sync()
        #expect(engine.status == .error)
        #expect(sleeper.pendingCount == 1)

        engine.stop()
        api.failure = nil
        try await eventually { sleeper.pendingCount == 0 }
        #expect(engine.status == .error)
        #expect(api.pulls.isEmpty)
    }

    @Test func coalescesConcurrentSyncCalls() async throws {
        try await createTune(store, title: "X")
        let engine = engine()

        await withDiscardingTaskGroup { group in
            for _ in 0..<3 {
                group.addTask { await engine.sync() }
            }
        }

        #expect(api.pushes.count == 1)
        // One pull per full run: the coalesced calls drove exactly one more run after the first.
        #expect(api.pulls == [0, 0])
    }

    /// Another device can have changed a row after the pull that runs was answered.
    @Test func aPullThatRanAlreadyIsNotAPullFromNow() async throws {
        var releases: [CheckedContinuation<Void, Never>] = []
        api.onPull = { await withCheckedContinuation { releases.append($0) } }
        let engine = engine()
        let run = Task { await engine.sync() }
        try await eventually { releases.count == 1 }

        var hasPulled: Bool?
        let asking = Task { hasPulled = await engine.pullFromNow() }
        releases[0].resume()
        try await eventually { releases.count == 2 }
        #expect(hasPulled == nil)
        releases[1].resume()
        await asking.value
        #expect(hasPulled == true)
        await run.value
    }

    enum NoPull: CaseIterable { case pushFails, pullFails, offline, stopped, cancelled }

    @Test(arguments: NoPull.allCases)
    func aPullFromNowThatDoesNotEndIsReported(reason: NoPull) async throws {
        try await createTune(store, title: "X")
        var isPulling = false
        var release: CheckedContinuation<Void, Never>?
        switch reason {
        case .pushFails: api.respondToPush = { _ in throw APIStatusError(status: 500) }
        case .pullFails: api.onPull = { throw APIStatusError(status: 500) }
        case .cancelled:
            api.onPull = {
                isPulling = true
                await withCheckedContinuation { release = $0 }
            }
        case .offline, .stopped: break
        }
        let engine = engine(isOffline: { reason == .offline })
        if reason == .stopped { engine.stop() }

        let asking = Task { await engine.pullFromNow() }
        if reason == .cancelled {
            try await eventually { isPulling }
            asking.cancel()
        }
        #expect(await asking.value == false)
        release?.resume()
        await engine.stopAndWait()
    }

    @Test func stampsLastSyncedAtOnACleanRunAndKeepsItAcrossLaunches() async throws {
        let engine = engine()
        #expect(engine.lastSyncedAt == nil)

        await engine.sync()
        let first = try #require(engine.lastSyncedAt)
        await engine.sync()
        let second = try #require(engine.lastSyncedAt)
        #expect(second >= first)

        api.failure = APIStatusError(status: 500)
        await engine.sync()
        engine.stop()
        #expect(engine.lastSyncedAt == second)

        let relaunched = self.engine()
        try await eventually { relaunched.lastSyncedAt != nil }
        #expect(Timestamp(relaunched.lastSyncedAt!) == Timestamp(second))
    }

    @Test func armsNoRetryWhenStopLandsDuringAnInFlightFailure() async throws {
        try await createTune(store, title: "X")
        var release: CheckedContinuation<Void, Never>?
        api.respondToPush = { _ in
            await withCheckedContinuation { release = $0 }
            throw APIStatusError(status: 500)
        }
        let engine = engine()

        let run = Task { await engine.sync() }
        try await eventually { release != nil }
        engine.stop()
        release?.resume()
        await run.value

        #expect(engine.status == .error)
        #expect(sleeper.requested.isEmpty)
        #expect(api.pushes.count == 1)
        #expect(api.pulls.isEmpty)

        await engine.sync()
        #expect(api.pushes.count == 1)
    }

    @Test func stopAndWaitReturnsOnlyOnceTheRunInFlightIsDone() async throws {
        try await createTune(store, title: "X")
        var release: CheckedContinuation<Void, Never>?
        var pushAnswered = false
        let respond = api.respondToPush
        api.respondToPush = { changes in
            await withCheckedContinuation { release = $0 }
            pushAnswered = true
            return try await respond(changes)
        }
        let engine = engine()
        let run = Task { await engine.sync() }
        try await eventually { release != nil }

        var began = false
        var stoppedAfterThePush = false
        let stopping = Task {
            began = true
            await engine.stopAndWait()
            stoppedAfterThePush = pushAnswered
        }
        try await eventually { began }

        release?.resume()
        await stopping.value
        #expect(stoppedAfterThePush)
        #expect(api.pushes.count == 1)
        #expect(api.pulls.isEmpty)
        // The answer arrived after the stop, so the tune and its user tune stay queued.
        #expect(try await store.pendingChangeCount() == 2)
        #expect(engine.status == .idle)
        await run.value
    }

    @Test func aStoppedRunLeavesTheStatusItFound() async throws {
        try await createTune(store, title: "X")
        api.failure = APIStatusError(status: 500)
        let engine = engine()
        await engine.sync()
        #expect(engine.status == .error)

        api.failure = nil
        var release: CheckedContinuation<Void, Never>?
        let respond = api.respondToPush
        api.respondToPush = { changes in
            await withCheckedContinuation { release = $0 }
            return try await respond(changes)
        }
        let run = Task { await engine.sync() }
        try await eventually { release != nil }
        #expect(engine.status == .syncing)

        engine.stop()
        release?.resume()
        await run.value

        #expect(engine.status == .error)
    }

    @Test func aStopEndsAMultiBatchPushBeforeItsNextBatch() async throws {
        try await createTune(store, title: "X")
        var release: CheckedContinuation<Void, Never>?
        let respond = api.respondToPush
        api.respondToPush = { changes in
            await withCheckedContinuation { release = $0 }
            return try await respond(changes)
        }
        let engine = engine(batchSize: 1)
        let run = Task { await engine.sync() }
        try await eventually { release != nil }

        engine.stop()
        release?.resume()
        await run.value

        #expect(api.pushes.count == 1)
        #expect(api.pulls.isEmpty)
        #expect(api.storageCalls == 0)
        #expect(try await store.pendingChangeCount() == 2)
        #expect(engine.lastSyncedAt == nil)
        #expect(sleeper.requested.isEmpty)
    }

    @Test(arguments: [false, true])
    func dropsTheAccountThatArrivesAfterAStop(accountFails: Bool) async throws {
        let engine = engine()
        var synced = false
        engine.onSynced = { _ in synced = true }
        if accountFails { api.storageFailure = APIStatusError(status: 500) }
        // The account call comes after the pull; the pull's own request finds no pull yet.
        api.onRequest = { [unowned api] in if !api.pulls.isEmpty { engine.stop() } }

        await engine.sync()

        #expect(api.storageCalls == 1)
        #expect(try await store.meta(.storage, as: StorageUsage.self) == nil)
        #expect(try await store.meta(.lastSyncedAt, as: Timestamp.self) == nil)
        #expect(engine.lastSyncedAt == nil)
        #expect(!synced)
    }

    @Test func dropsAPulledPageThatArrivesAfterAStop() async throws {
        api.pullQueue = [
            PullPage(
                rows: [PulledRow(table: .tunes, row: serverTune(id: "a", serverSeq: 10))], nextSince: 10, hasMore: true)
        ]
        let engine = engine()
        api.onRequest = { engine.stop() }

        await engine.sync()

        #expect(api.pulls == [0])
        #expect(try await tuneCount() == 0)
        #expect(try await store.meta(.pullCursor, as: Int64.self) == nil)
    }

    @Test func dropsAnEventsPageThatArrivesAfterAStop() async throws {
        let play = PulledEvent(table: "play_events", row: serverPlay(id: "play-1", serverSeq: 4))
        api.eventsQueue = [.success(EventsPage(rows: [play], nextSince: 4, hasMore: true))]
        let engine = engine()
        api.onEvents = { engine.stop() }

        await engine.pullEvents()

        #expect(api.eventPulls == [0])
        #expect(try await store.read { db in try PlayEvent.fetchCount(db) } == 0)
        #expect(try await store.meta(.eventsCursor, as: Int64.self) == nil)
    }

    @Test func resumeReenablesSyncAfterAStop() async throws {
        let engine = engine()
        engine.stop()
        await engine.sync()
        #expect(api.pulls.isEmpty)

        engine.resume()
        await engine.sync()
        #expect(api.pulls.count == 1)
    }

    @Test func dropsARejectedChangeAndCountsItOnce() async throws {
        let tune = try await createTune(store, title: "X")
        api.respondToPush = { changes in
            changes.map { change in
                change.id == tune.id
                    ? PushResult(table: change.table, id: change.id, status: .invalid, reason: "title too long")
                    : PushResult(table: change.table, id: change.id, status: .applied)
            }
        }
        let engine = engine()

        await engine.sync()

        #expect(try await store.meta(.invalidChanges, as: Int.self) == 1)
        #expect(try await store.pendingChangeCount() == 0)
        #expect(engine.status == .idle)
    }

    @Test func doesNotCountADeleteTheServerNeverStoredAsALostChange() async throws {
        let tune = try await createTune(store, title: "X")
        try await store.write { writer in
            let userTunes = try UserTune.filter(Column("tune_id") == tune.id).fetchAll(writer.db)
            for userTune in userTunes {
                try writer.tombstone(UserTune.self, id: userTune.id, at: later(1))
            }
            try writer.tombstone(Tune.self, id: tune.id, at: later(1))
        }
        api.respondToPush = { changes in
            changes.map { PushResult(table: $0.table, id: $0.id, status: .invalid, reason: "not found") }
        }
        let engine = engine()

        await engine.sync()

        #expect(try await store.meta(.invalidChanges, as: Int.self) == nil)
        #expect(try await store.pendingChangeCount() == 0)
    }

    @Test(arguments: [401, 403])
    func reportsUnauthorizedWhenTheServerRejectsTheSession(status: Int) async throws {
        api.failure = APIStatusError(status: status)
        let engine = engine()

        await engine.sync()

        #expect(engine.status == .unauthorized)
        engine.stop()
    }

    @Test func reportsOnlyACleanRunAsSynced() async throws {
        let engine = engine()
        let synced = Counter()
        engine.onSynced = { _ in synced.count += 1 }

        api.failure = APIStatusError(status: 401)
        await engine.sync()
        #expect(synced.count == 0)

        api.failure = nil
        await engine.sync()
        #expect(synced.count == 1)
        engine.stop()
    }

    @Test func goesOfflineWithoutASessionToken() async throws {
        api.failure = NotSignedIn()
        let engine = engine()

        await engine.sync()

        #expect(engine.status == .offline)
        engine.stop()
    }

    @Test func refreshesBillingOnceAndThrowsTheAPIsError() async throws {
        let engine = engine()

        try await engine.refreshBilling()
        #expect(api.billingRefreshes == 1)

        api.failure = APIStatusError(status: 502)
        await #expect(throws: APIStatusError(status: 502)) { try await engine.refreshBilling() }
        #expect(api.billingRefreshes == 2)
    }

    @Test func sendsNoOneOffRequestWhileOffline() async throws {
        let engine = engine(isOffline: { true })
        let destination = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

        await #expect(throws: DeviceOffline.self) { try await engine.refreshBilling() }
        await #expect(throws: DeviceOffline.self) { try await engine.retry("rec") }
        await #expect(throws: DeviceOffline.self) { try await engine.fetchRecordingCopy("rec", to: destination) }
        await #expect(throws: DeviceOffline.self) { try await engine.fetchScanCopy("scan", to: destination) }

        #expect(api.billingRefreshes == 0)
        #expect(api.transfers.isEmpty)
    }

    @Test func stopsPushingWhenAFullBatchSettlesNothing() async throws {
        try await createTune(store, title: "X")
        api.respondToPush = { _ in [] }
        let engine = engine(batchSize: 1)

        await engine.sync()

        #expect(api.pushes.count == 1)
        #expect(try await store.pendingChangeCount() == 2)
    }

    @Test func pushesTheOutboxInBatchesInQueueOrderUntilItIsEmpty() async throws {
        let first = try await createTune(store, title: "X")
        let second = try await createTune(store, title: "Y", at: later(1))
        let engine = engine(batchSize: 2)

        await engine.sync()

        #expect(api.pushes.map(\.count) == [2, 2])
        #expect(api.pushes.map { $0[0].id } == [first.id, second.id])
        #expect(try await store.pendingChangeCount() == 0)
    }

    @Test func keepsTheStorageUsage() async throws {
        let engine = engine()

        await engine.sync()

        #expect(try await store.meta(.storage, as: StorageUsage.self) == api.usage)
    }

    @Test func keepsTheCountryCenter() async throws {
        api.countryCenter = Coordinate(lat: 51.2, lon: 10.4)
        let engine = engine()

        await engine.sync()

        #expect(try await store.meta(.countryCenter, as: Coordinate?.self) == Coordinate(lat: 51.2, lon: 10.4))
    }

    @Test func finishesCleanWhenOnlyTheStorageUsageFail() async throws {
        api.storageFailure = APIStatusError(status: 500)
        let engine = engine()

        await engine.sync()

        #expect(engine.status == .idle)
        #expect(engine.lastSyncedAt != nil)
        #expect(try await store.meta(.storage, as: StorageUsage.self) == nil)
    }

    @Test func reportsWhetherTheRunStoredTheStorageUsage() async throws {
        let engine = engine()
        var stored: [Bool] = []
        engine.onSynced = { stored.append($0) }

        api.storageFailure = APIStatusError(status: 500)
        await engine.sync()
        api.storageFailure = nil
        await engine.sync()

        #expect(stored == [false, true])
        engine.stop()
    }

    @Test func failsTheRunWhenTheStorageUsageAreRefused() async throws {
        api.storageFailure = APIStatusError(status: 401)
        let engine = engine()

        await engine.sync()

        #expect(engine.status == .unauthorized)
        #expect(engine.lastSyncedAt == nil)
        engine.stop()
    }

    @Test func searchesWhileOnlineWithTheQueryProvidersAndCountry() async throws {
        let group = SearchGroup(provider: "tidal", status: .results, results: [], searchURL: "https://tidal.com/s")
        api.searchGroups = [group]
        let engine = engine()

        #expect(await engine.searchRecordings(q: "Tam Lin", providers: ["tidal"], country: "IE") == .ok([group]))
        #expect(api.searches == [FakeSyncAPI.Search(q: "Tam Lin", providers: ["tidal"], country: "IE")])
    }

    @Test func answersOfflineWithoutAskingTheServer() async throws {
        let engine = engine(isOffline: { true })

        #expect(await engine.searchRecordings(q: "x", providers: ["tidal"], country: "US") == .offline)
        #expect(api.searches.isEmpty)
    }

    @Test func tellsARateLimitFromAnyOtherFailedSearch() async throws {
        let engine = engine()

        api.failure = APIStatusError(status: 429)
        #expect(
            await engine.searchRecordings(q: "x", providers: ["tidal"], country: "US")
                == .rateLimited(retryAfter: SyncEngine.defaultRetryAfterSeconds))

        api.failure = APIStatusError(status: 429, retryAfterSeconds: 7)
        #expect(
            await engine.searchRecordings(q: "x", providers: ["tidal"], country: "US") == .rateLimited(retryAfter: 7))

        api.failure = APIStatusError(status: 500)
        #expect(await engine.searchRecordings(q: "x", providers: ["tidal"], country: "US") == .failed)

        api.failure = URLError(.timedOut)
        #expect(await engine.searchRecordings(q: "x", providers: ["tidal"], country: "US") == .failed)
    }

    @Test func runsTheTransferLoopOnceAfterEachSync() async throws {
        let transfers = Counter()
        let engine = SyncEngine(
            store: store, api: api, uploads: FakeUploadTransport(), isOffline: { false },
            batchSize: SyncEngine.pushBatchSize, sleep: sleeper.sleep,
            transferPass: { transfers.count += 1 })

        await engine.sync()
        try await eventually { transfers.count == 1 }
        await engine.sync()
        try await eventually { transfers.count == 2 }

        #expect(transfers.count == 2)
        #expect(engine.transferStatus == .idle)
    }

    @Test func aRunWhileTheAppIsNotActiveHoldsBackgroundTimeUntilItsTransfersEnd() async throws {
        let holds = HoldLog()
        let heldDuringTransfer = Counter()
        let engine = SyncEngine(
            store: store, api: api, uploads: FakeUploadTransport(), isOffline: { false },
            batchSize: SyncEngine.pushBatchSize, sleep: sleeper.sleep, holdBackgroundTime: { holds.take($0) },
            transferPass: { heldDuringTransfer.count = holds.held })
        engine.setActive(false)

        await engine.sync()

        try await eventually { holds.ended == 1 }
        #expect(heldDuringTransfer.count == 1)
        #expect(holds.names == [SyncEngine.backgroundTimeName])
        engine.stop()
    }

    @Test func aRunWhileTheAppIsActiveHoldsNoBackgroundTime() async throws {
        let holds = HoldLog()
        let transfers = Counter()
        let engine = SyncEngine(
            store: store, api: api, uploads: FakeUploadTransport(), isOffline: { false },
            batchSize: SyncEngine.pushBatchSize, sleep: sleeper.sleep, holdBackgroundTime: { holds.take($0) },
            transferPass: { transfers.count += 1 })
        engine.setActive(true)

        await engine.sync()

        try await eventually { transfers.count == 1 }
        #expect(holds.names.isEmpty)
        engine.stop()
    }

    @Test func leavingTheForegroundMidRunHoldsBackgroundTimeUntilTheRunEnds() async throws {
        let holds = HoldLog()
        let gate = Gate()
        let engine = SyncEngine(
            store: store, api: api, uploads: FakeUploadTransport(), isOffline: { false },
            batchSize: SyncEngine.pushBatchSize, sleep: sleeper.sleep, holdBackgroundTime: { holds.take($0) },
            transferPass: { await gate.wait() })
        engine.setActive(true)
        let transfer = Task { await engine.transfer() }
        try await eventually { gate.isWaiting }

        engine.setActive(false)
        #expect(holds.held == 1)

        gate.open()
        await transfer.value
        #expect(holds.ended == 1)
        #expect(holds.names.count == 1)
        engine.stop()
    }

    @Test func keepsARunCleanWhenTheLastSyncTimeCannotBeSaved() async throws {
        try await store.write { writer in
            try writer.db.execute(
                sql: """
                    CREATE TRIGGER refuse_last_synced BEFORE INSERT ON meta WHEN NEW.key = 'last_synced_at'
                    BEGIN SELECT RAISE(ABORT, 'refused'); END
                    """)
        }
        let engine = engine()

        await engine.sync()

        #expect(engine.status == .idle)
        #expect(engine.lastSyncedAt != nil)
    }

    // MARK: Plan

    func putRecording(_ id: String, createdAt: Timestamp = noon, splitFromID: String? = nil) async throws {
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: id, createdAt: createdAt, tuneID: nil, source: "microphone", addedAt: noon,
                    state: "pending_upload", splitFromID: splitFromID), at: noon)
        }
    }

    func localOnlyRows() async throws -> Set<String> {
        try await store.read { db in try StoreWriter.localOnlyRows(in: db) }
    }

    @Test func aFreePlanWithNoRoomLeavesALocalOnlyRecordingOutButSendsItsDelete() async throws {
        try await storeEntitlement(store, source: nil, freeRecordingLimit: 0)
        let tune = try await createTune(store, title: "X")
        try await putRecording("r1")
        try await store.write { writer in try writer.addLocalOnlyRows(["r1"]) }
        let engine = engine()

        await engine.sync()

        #expect(api.pushes.count == 1)
        #expect(api.pushes[0].contains { $0.id == tune.id })
        #expect(api.pushes[0].contains { $0.id == "r1" } == false)
        #expect(try await store.pendingChanges(limit: 10).map(\.rowID) == ["r1"])

        try await store.write { writer in try writer.tombstone(Recording.self, id: "r1", at: later(1_000)) }
        await engine.sync()

        #expect(api.pushes.count == 2)
        #expect(api.pushes[1].map(\.id) == ["r1"])
        #expect(api.pushes[1].first?.op == .delete)
        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await localOnlyRows().isEmpty)
    }

    @Test func aPremiumPlanJudgedByTheEnginesClockSendsALocalOnlyRecording() async throws {
        // Ended by the real clock, but not by the engine's.
        try await storeEntitlement(store, source: "trial", expiresAt: later(3_600_000))
        try await putRecording("r1")
        try await store.write { writer in try writer.addLocalOnlyRows(["r1"]) }
        api.respondToPush = { changes in changes.map { PushResult(table: $0.table, id: $0.id, status: .applied) } }
        let engine = engine(now: { noon.date })

        await engine.sync()

        #expect(api.pushes.first?.map(\.id) == ["r1"])
        #expect(engine.status == .idle)
        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await localOnlyRows().isEmpty)
    }

    @Test func aLocalOnlyRecordingsDeleteTheServerNeverStoredStillReleasesIt() async throws {
        try await storeEntitlement(store, source: nil)
        try await putRecording("r1")
        try await store.write { writer in
            try writer.addLocalOnlyRows(["r1"])
            try writer.tombstone(Recording.self, id: "r1", at: later(1_000))
        }
        api.respondToPush = { changes in
            changes.map { PushResult(table: $0.table, id: $0.id, status: .invalid, reason: "not found") }
        }

        await engine().sync()

        #expect(api.pushes.first?.map(\.op) == [.delete])
        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await localOnlyRows().isEmpty)
    }

    @Test func localOnlyRecordingsFillingWholeBatchesDoNotStarveTheEditsBehindThem() async throws {
        for id in ["r1", "r2", "r3"] { try await putRecording(id) }
        let tune = try await createTune(store, title: "X")
        api.respondToPush = { changes in
            changes.map { change in
                change.table == .recordings
                    ? PushResult(table: change.table, id: change.id, status: .invalid, reason: premiumRequiredReason)
                    : PushResult(table: change.table, id: change.id, status: .applied)
            }
        }
        let engine = engine(batchSize: 2)

        await engine.sync()

        let sent = api.pushes.flatMap { $0.map(\.id) }
        #expect(sent.contains(tune.id))
        #expect(sent.filter { ["r1", "r2", "r3"].contains($0) } == ["r1", "r2", "r3"])
        #expect(engine.status == .idle)
        #expect(Set(try await store.pendingChanges(limit: 10).map(\.rowID)) == ["r1", "r2", "r3"])
        #expect(try await localOnlyRows() == ["r1", "r2", "r3"])
    }

    func putLoop(_ id: String, on recordingID: String) async throws {
        try await store.write { writer in
            try writer.put(
                RecordingLoop(id: id, createdAt: noon, recordingID: recordingID, startMs: 0, endMs: 1_000, color: 0),
                at: noon)
        }
    }

    @Test func aLocalOnlyRecordingsLoopStaysQueuedWithItAndGoesOutOnceReleased() async throws {
        try await putRecording("r1")
        try await putLoop("l1", on: "r1")
        api.respondToPush = { changes in
            changes.map { change in
                PushResult(
                    table: change.table, id: change.id, status: .invalid,
                    reason: change.table == .recordings ? premiumRequiredReason : missingRecordingReason)
            }
        }
        let engine = engine()

        await engine.sync()

        #expect(api.pushes.map { $0.map(\.id) } == [["r1", "l1"]])
        #expect(Set(try await store.pendingChanges(limit: 10).map(\.rowID)) == ["r1", "l1"])
        #expect(try await store.meta(.invalidChanges, as: Int.self) == nil)
        #expect(try await store.read { db in try RecordingLoop.fetchCount(db) } == 1)

        api.respondToPush = { changes in changes.map { PushResult(table: $0.table, id: $0.id, status: .applied) } }
        await engine.sync()

        #expect(api.pushes.last.map { Set($0.map(\.id)) } == ["r1", "l1"])
        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await localOnlyRows().isEmpty)
    }

    @Test func aFreePlanWithNoRoomLeavesALocalOnlyRecordingsLoopOut() async throws {
        try await storeEntitlement(store, source: nil, freeRecordingLimit: 0)
        let tune = try await createTune(store, title: "X")
        try await putRecording("r1")
        try await putLoop("l1", on: "r1")
        try await store.write { writer in try writer.addLocalOnlyRows(["r1"]) }

        await engine().sync()

        let sent = api.pushes.flatMap { $0.map(\.id) }
        #expect(sent.contains(tune.id))
        #expect(sent.contains("r1") == false)
        #expect(sent.contains("l1") == false)
        #expect(Set(try await store.pendingChanges(limit: 10).map(\.rowID)) == ["r1", "l1"])
    }

    func recordPractice(_ id: String, on recordingID: String) async throws {
        try await store.write { writer in
            try writer.record(
                PracticeSession(
                    id: id, createdAt: noon, recordingID: recordingID, startedAt: noon, durationMs: 60_000,
                    speedPercent: 100, pitchCents: 0))
        }
    }

    /// Refuses every recording for the free plan and every row that names one as missing it.
    func refuseRecordingsAndTheirRows() {
        api.respondToPush = { changes in
            changes.map { change in
                PushResult(
                    table: change.table, id: change.id, status: .invalid,
                    reason: change.table == .recordings ? premiumRequiredReason : missingRecordingReason)
            }
        }
    }

    @Test func aLocalOnlyRecordingsPlayAndPracticeStayQueuedWithItAndGoOutOnceReleased() async throws {
        try await putRecording("r1")
        try await recordPlay(store, id: "e1")
        try await recordPractice("s1", on: "r1")
        refuseRecordingsAndTheirRows()
        let engine = engine()

        await engine.sync()

        #expect(Set(try await store.pendingChanges(limit: 10).map(\.rowID)) == ["r1", "e1", "s1"])
        #expect(try await store.read { db in try PlayEvent.fetchCount(db) + PracticeSession.fetchCount(db) } == 2)

        api.respondToPush = { changes in changes.map { PushResult(table: $0.table, id: $0.id, status: .applied) } }
        await engine.sync()

        #expect(api.pushes.last.map { Set($0.map(\.id)) } == ["r1", "e1", "s1"])
        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await localOnlyRows().isEmpty)
    }

    @Test func aRowMissingARecordingThatIsNotLocalOnlySettles() async throws {
        try await recordPlay(store, id: "e1")
        try await putLoop("l1", on: "r1")
        refuseRecordingsAndTheirRows()

        await engine().sync()

        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await store.read { db in try PlayEvent.fetchCount(db) } == 0)
        #expect(try await store.meta(.invalidChanges, as: Int.self) == 1)
    }

    @Test func aLocalOnlyRecordingsDeleteReleasesItsRowsInTheSameBatch() async throws {
        try await putRecording("r1")
        try await recordPlay(store, id: "e1")
        try await store.write { writer in
            try writer.addLocalOnlyRows(["r1"])
            try writer.tombstone(Recording.self, id: "r1", at: later(1_000))
        }
        api.respondToPush = { changes in
            changes.map { change in
                change.table == .recordings
                    ? PushResult(table: change.table, id: change.id, status: .applied)
                    : PushResult(table: change.table, id: change.id, status: .invalid, reason: missingRecordingReason)
            }
        }

        await engine().sync()

        #expect(api.pushes.map { Set($0.map(\.id)) } == [["r1", "e1"]])
        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await localOnlyRows().isEmpty)
    }

    /// A cascade turns a held recording's queued upsert into a delete, which goes out while the
    /// recording is still held.
    @Test(arguments: [nil, "comp"])
    func aLocalOnlyRecordingTombstonedByACascadeLetsItsRowsSettle(source: String?) async throws {
        try await storeEntitlement(store, source: source)
        try await putRecording("r1")
        try await recordPlay(store, id: "e1")
        try await store.write { writer in
            try writer.addLocalOnlyRows(["r1"])
            try writer.tombstone(Recording.self, id: "r1", at: later(1_000), enqueueDelete: false)
        }
        refuseRecordingsAndTheirRows()

        await engine().sync()

        #expect(try await localOnlyRows().isEmpty)
        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await store.read { db in try PlayEvent.fetchCount(db) } == 0)
    }

    @Test func aPushWhoseResultsAreAllKeptLocalEnds() async throws {
        try await putRecording("r1")
        api.respondToPush = { changes in
            changes.map {
                PushResult(table: $0.table, id: $0.id, status: .invalid, reason: premiumRequiredReason)
            }
        }
        let engine = engine(batchSize: 1)

        await engine.sync()

        #expect(api.pushes.count == 1)
        #expect(engine.status == .idle)
        #expect(try await store.pendingChanges(limit: 10).map(\.rowID) == ["r1"])
        #expect(try await localOnlyRows() == ["r1"])
    }

    /// What a free plan with five places holds, and what one run of single-change pushes does.
    struct SendingRoomCase: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let accepted: Int
        /// The new recordings in queue order, each with its place in creation order.
        let queued: [(id: String, age: Int64)]
        var deletesAccepted = false
        let held: [String]
        var refused: Set<String> = []
        let sent: [String]
        let stillHeld: Set<String>
    }

    @Test(arguments: [
        SendingRoomCase(
            testDescription: "a delete queued here opens room", accepted: 5, queued: [("held", 11)],
            deletesAccepted: true, held: ["held"], sent: ["held", "r1"], stillHeld: []),
        SendingRoomCase(
            testDescription: "a new recording sent earlier takes the place", accepted: 4,
            queued: [("new", 12), ("held", 11)], held: ["held"], sent: ["new"], stillHeld: ["held"]),
        SendingRoomCase(
            testDescription: "one refused again is sent once and no newer one passes it", accepted: 4,
            queued: [("held", 11), ("newer", 12)], held: ["held", "newer"], refused: ["held"], sent: ["held"],
            stillHeld: ["held", "newer"]),
    ])
    func aFreePlanSendsTheHeldRecordingsThatFit(room: SendingRoomCase) async throws {
        try await storeEntitlement(store, source: nil)
        try await storeAcceptedRecordings(store, count: room.accepted)
        for (id, age) in room.queued { try await putRecording(id, createdAt: later(age)) }
        try await store.write { writer in
            try writer.addLocalOnlyRows(room.held)
            if room.deletesAccepted { try writer.tombstone(Recording.self, id: "r1") }
        }
        api.respondToPush = { changes in
            changes.map { room.refused.contains($0.id) ? FakeSyncAPI.refusedForPlan($0) : FakeSyncAPI.applied($0) }
        }

        await engine(batchSize: 1).sync()

        #expect(api.pushes.flatMap { $0.map(\.id) } == room.sent)
        #expect(try await localOnlyRows() == room.stillHeld)
    }

    /// Fills a free plan's five places, holds a recording past them, and queues `pages` for the next
    /// pull.
    func holdRecording(splitFromID: String? = nil, pulling pages: [PullPage]) async throws {
        try await storeEntitlement(store, source: nil)
        try await storeAcceptedRecordings(store, count: 5)
        try await putRecording("held", createdAt: later(11), splitFromID: splitFromID)
        try await store.write { writer in try writer.addLocalOnlyRows(["held"]) }
        api.pullQueue = pages
    }

    /// The purchase flow asks for one sync, which pushes before its pull brings the grant.
    @Test(
        arguments: [
            (source: "comp", splitFromID: nil), (source: "apple", splitFromID: "r1"),
        ] as [(String, String?)])
    func aPulledGrantThatFreesAHeldRecordingStartsOneMoreRun(source: String, splitFromID: String?) async throws {
        try await holdRecording(splitFromID: splitFromID, pulling: [pulledPage(pulledEntitlement(source: source))])
        let edited = try await createTune(store, title: "X")
        var pullsBeforePush: [Int] = []
        api.respondToPush = { [api] changes in
            pullsBeforePush.append(api.pulls.count)
            return changes.map(FakeSyncAPI.applied)
        }

        await engine().sync()

        #expect(api.pushes.map { $0.contains { $0.id == edited.id } } == [true, false])
        #expect(api.pushes.map { $0.contains { $0.id == "held" } } == [false, true])
        #expect(pullsBeforePush == [0, 1])
        #expect(api.pulls == [0, 10])
        #expect(try await localOnlyRows().isEmpty)
    }

    @Test func aHeldRecordingRefusedAgainStartsNoOtherRun() async throws {
        try await holdRecording(pulling: [pulledPage(pulledEntitlement(source: "comp"))])
        let engine = engine()
        api.respondToPush = { [api, weak engine] changes in
            // Ends runs that would otherwise follow each other forever, so the counts below fail.
            if api.pushes.count > 3 { engine?.stop() }
            return changes.map(FakeSyncAPI.refusedForPlan)
        }

        await engine.sync()

        // The pull frees it, and the run that follows sends it and ends.
        #expect(api.pushes.map { $0.map(\.id) } == [["held"]])
        #expect(api.pulls == [0, 10])

        // Refused in this run too, it could be sent before the pull as well as after it.
        api.pullQueue = [pulledPage(pulledRecordingDelete(id: "r1"), nextSince: 11)]
        await engine.sync()

        #expect(api.pushes.count == 2)
        #expect(api.pulls == [0, 10, 10])
        #expect(try await localOnlyRows() == ["held"])
    }

    /// A held piece waits for Premium, so the rows are still judged after the pull.
    @Test(arguments: [nil, "refused"])
    func aPullThatFreesNoHeldRecordingStartsNoOtherRun(heldDuringPull: String?) async throws {
        try await holdRecording(
            splitFromID: "r2", pulling: [pulledPage(pulledRecordingDelete(id: "r1"))])
        api.onPull = { [api] in
            guard let heldDuringPull, api.pulls.isEmpty else { return }
            try await putRecording(heldDuringPull, createdAt: later(12))
            try await store.write { writer in try writer.addLocalOnlyRows([heldDuringPull]) }
        }

        await engine().sync()

        #expect(api.pushes.isEmpty)
        #expect(api.pulls == [0])
    }
}

struct ClassifyFailureTests {
    @Test func aPlanRefusalIsNotAnAuthFailure() {
        let premium = APIStatusError(status: 403, problemType: premiumRequiredProblem)
        #expect(isPlanRefusal(premium))
        #expect(isPlanRefusal(APIStatusError(status: 403)) == false)
        #expect(isPlanRefusal(APIStatusError(status: 413, problemType: quotaProblem)) == false)
        #expect(isAuthFailure(premium) == false)
        #expect(isAuthFailure(APIStatusError(status: 403)))
        #expect(classifyFailure(premium, isOffline: false) == .error)
        #expect(syncFailureReason(premium) == .other)
    }

    @Test func namesThePlanRefusalsAsTheServerDoes() {
        #expect(premiumRequiredProblem == "urn:crosstune:premium-required")
        #expect(premiumRequiredReason == "premium required")
        #expect(missingRecordingReason == "recording_id does not reference one of your recordings")
    }

    @Test func mapsFailuresToStatuses() {
        #expect(classifyFailure(APIStatusError(status: 500), isOffline: true) == .offline)
        #expect(classifyFailure(NotSignedIn(), isOffline: false) == .offline)
        #expect(classifyFailure(URLError(.cannotFindHost), isOffline: false) == .offline)
        #expect(classifyFailure(CocoaError(.featureUnsupported), isOffline: false) == .error)
        #expect(classifyFailure(APIStatusError(status: 401), isOffline: false) == .unauthorized)
        #expect(classifyFailure(APIStatusError(status: 403), isOffline: false) == .unauthorized)
        #expect(classifyFailure(APIStatusError(status: 500), isOffline: false) == .error)
    }

    @Test func mapsTransferFailuresToStatuses() {
        #expect(classifyTransferFailure(APIStatusError(status: 500), isOffline: true) == .offline)
        #expect(classifyTransferFailure(NotSignedIn(), isOffline: false) == .offline)
        #expect(classifyTransferFailure(URLError(.cannotFindHost), isOffline: false) == .error)
        #expect(classifyTransferFailure(APIStatusError(status: 500), isOffline: false) == .error)
    }
}

extension SyncEngineTests {
    /// A user tune edit the server refuses because another device deleted its tune: the push
    /// sends the tune once, holds the edit back until the tune's result, and then ends, whether
    /// the tune comes back or not.
    @Test(arguments: [true, false])
    func sendsATuneAUserTuneEditCanBringBackAheadOfTheEdit(tuneComesBack: Bool) async throws {
        let tune = try await createTune(store, title: "Cooley's")
        let userTuneID = try #require(
            try await store.pendingChanges(limit: 10).first { $0.tableName == .userTunes }?.rowID)
        try await store.write { writer in
            try OutboxEntry.filter(OutboxEntry.CodingKeys.tableName == SyncTable.tunes.rawValue).deleteAll(writer.db)
        }
        var tunePushed = false
        api.respondToPush = { changes in
            changes.map { change in
                switch change.table {
                case .tunes:
                    tunePushed = true
                    if tuneComesBack {
                        return PushResult(
                            table: .tunes, id: change.id, status: .applied, row: FakeSyncAPI.echo(change), revived: true
                        )
                    }
                    var deleted = serverTune(id: change.id, serverSeq: 7)
                    deleted["deleted_at"] = .string(noon.iso)
                    return PushResult(table: .tunes, id: change.id, status: .stale, row: deleted)
                default:
                    return tunePushed && tuneComesBack
                        ? PushResult(table: change.table, id: change.id, status: .applied)
                        : PushResult(table: change.table, id: change.id, status: .stale, revivableTuneID: tune.id)
                }
            }
        }

        await engine(batchSize: 1).sync()

        #expect(api.pushes.map { $0.map(\.id) } == [[userTuneID], [tune.id], [userTuneID]])
        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await store.read { db in try StoreWriter.revivalHeldTuneIDs(in: db) }.isEmpty)
    }

    /// The server's tune cascade keeps each dependent's own updated_at, so the musician's list
    /// entry edit, older than the tune's delete but newer than the entry's stored stamp, goes
    /// out unchanged behind the tune and its user tune and applies once they are back.
    @Test func sendsTheMusiciansOwnListEntryEditUnchangedThroughARevival() async throws {
        let tune = Tune(createdAt: noon, title: "Cooley's")
        let userTune = UserTune(createdAt: noon, tuneID: tune.id, status: "known")
        let list = TuneList(createdAt: noon, name: "Reels")
        let item = ListItem(createdAt: noon, listID: list.id, userTuneID: userTune.id)
        try await store.write { writer in
            for row in [tune, userTune] as [any SyncedRecord] { try row.insert(writer.db) }
            try list.insert(writer.db)
            try item.insert(writer.db)
        }
        let listEntryEditedAt = later(1_000)
        let reviveAt = later(3_000)
        try await store.write { writer in
            try writer.put(tune, at: reviveAt)
            try writer.put(userTune, at: reviveAt)
            var moved = item
            moved.position = 4
            try writer.put(moved, at: listEntryEditedAt)
        }
        var tuneLive = false
        var userTuneLive = false
        api.respondToPush = { changes in
            changes.map { change in
                switch change.table {
                case .tunes:
                    tuneLive = true
                    return PushResult(
                        table: .tunes, id: change.id, status: .applied, row: FakeSyncAPI.echo(change), revived: true)
                case .userTunes where !tuneLive:
                    return PushResult(table: .userTunes, id: change.id, status: .stale, revivableTuneID: tune.id)
                case .listItems where !userTuneLive:
                    var deleted = FakeSyncAPI.echo(change) ?? [:]
                    deleted["deleted_at"] = .string(later(2_000).iso)
                    return PushResult(table: .listItems, id: change.id, status: .stale, row: deleted)
                default:
                    if change.table == .userTunes { userTuneLive = true }
                    return PushResult(
                        table: change.table, id: change.id, status: .applied, row: FakeSyncAPI.echo(change))
                }
            }
        }

        await engine(batchSize: 1).sync()

        let sent = api.pushes.flatMap { $0 }
        #expect(sent.prefix(3).map(\.id) == [tune.id, userTune.id, item.id])
        let listEntryChange = try #require(sent.first { $0.table == .listItems })
        #expect(listEntryChange.updatedAt == listEntryEditedAt && !listEntryChange.isRevivalResend)
        #expect(sent.filter { $0.table == .listItems }.count == 1)
        #expect(try await store.pendingChangeCount() == 0)
        let stored = try await store.read { db in try ListItem.fetchOne(db, key: item.id) }
        #expect(stored?.deletedAt == nil && stored?.position == 4)
    }
}
