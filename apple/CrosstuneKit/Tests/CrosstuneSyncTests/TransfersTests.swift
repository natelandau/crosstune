import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDiagnostics
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneSync

@MainActor
@Suite(.timeLimit(.minutes(1))) struct TransfersTests {
    let root = TemporaryRoot()
    let store: CrosstuneStore
    let api = FakeSyncAPI()
    let transport = FakeUploadTransport()
    let sleeper = ManualSleeper()

    init() throws {
        store = try root.open()
    }

    func engine(
        isOffline: @escaping @MainActor () -> Bool = { false }, analytics: AnalyticsClient = .noop,
        diagnostics: DiagnosticsClient = .noop
    ) -> SyncEngine {
        SyncEngine(
            store: store, api: api, uploads: transport, isOffline: isOffline, sleep: sleeper.sleep,
            analytics: analytics,
            diagnostics: diagnostics)
    }

    /// A finished capture whose recording row the server already has: a file in the audio
    /// folder, its `captured` file row, and a `pending_upload` recording with nothing queued.
    @discardableResult
    func captured(
        _ id: String, audio: String = "captured audio", state: LocalFileState = .captured,
        recordingState: String = "pending_upload", serverSeq: Int64 = 1, attempts: Int = 0,
        nextAttemptAt: Timestamp? = nil, queued: Bool = false
    ) async throws -> URL {
        let name = "\(id).m4a"
        let url = store.audioFolder.appending(path: name)
        try Data(audio.utf8).write(to: url)
        try await store.write { writer in
            try RecordingFile(
                id: id, localState: state, fileName: name, contentType: "audio/mp4; codecs=mp4a.40.2",
                bytes: Int64(audio.utf8.count), localDurationMs: 4_000, uploadAttempts: attempts,
                nextAttemptAt: nextAttemptAt
            ).insert(writer.db)
            try writer.put(
                Recording(
                    id: id, createdAt: noon, serverSeq: serverSeq, tuneID: nil, source: "microphone", addedAt: noon,
                    state: recordingState))
            if !queued { try OutboxEntry.deleteAll(writer.db) }
        }
        return url
    }

    /// A recording the server has transcoded, with no audio on this device unless `file` says.
    /// `playbackRev` matches `FakeSyncAPI`'s own default signed revision, so a download this test
    /// does not otherwise configure lands as current, not stale.
    func ready(
        _ id: String, file: RecordingFile? = nil, playbackRev: String? = "rev1", peaksRev: String? = nil
    ) async throws {
        try await store.write { writer in
            try Recording(
                id: id, createdAt: noon, tuneID: nil, source: "microphone", addedAt: noon, state: "ready",
                playbackMime: "audio/mp4", playbackRev: playbackRev, peaksRev: peaksRev
            ).insert(writer.db)
            try file?.insert(writer.db)
        }
    }

    func file(_ id: String) async throws -> RecordingFile? {
        try await store.read { db in try RecordingFile.fetchOne(db, key: id) }
    }

    func recording(_ id: String) async throws -> Recording? {
        try await store.read { db in try Recording.fetchOne(db, key: id) }
    }

    func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    // MARK: Upload

    @Test func aPassHandsTheFileOffWithoutWaiting() async throws {
        let audio = try await captured("r1", audio: "twelve bytes")
        let engine = engine()

        await engine.transfer()

        #expect(api.transfers == ["slot r1"])
        #expect(api.slotRequests["r1"]?.bytes == 12)
        #expect(api.slotRequests["r1"]?.contentType == "audio/mp4")
        #expect(transport.startedPuts == ["r1"])
        let put = try #require(transport.puts.first)
        #expect(put.file == audio)
        #expect(put.contentType == "audio/mp4")
        #expect(put.tag == UploadTaskTag(recordingID: "r1", userID: store.userID, step: .put, url: put.tag.url))
        let file = try #require(try await file("r1"))
        #expect(file.localState == .uploading)
        #expect(file.handoff?.url == put.tag.url)
        #expect(file.handoff?.confirmToken == "token-r1")
        #expect(file.handoff?.contentType == "audio/mp4")
        #expect(engine.transferStatus == .idle)
        engine.stop()
    }

    @Test func aRunningHandoffGetsNoNewSlot() async throws {
        let handoff = liveHandoff("r1")
        try await insertHandedOffFile(store, "r1", handoff: handoff)
        transport.running = [UploadTaskTag(recordingID: "r1", userID: store.userID, step: .put, url: handoff.url)]

        await engine().transfer()

        #expect(api.transfers.isEmpty)
        #expect(transport.startedPuts.isEmpty)
        #expect(try await file("r1")?.handoff == handoff)
    }

    @Test func aStoppedHandoffStartsAgain() async throws {
        let handoff = liveHandoff("r1", attempts: 1)
        try await insertHandedOffFile(store, "r1", handoff: handoff)

        await engine().transfer()

        #expect(api.transfers.isEmpty)
        #expect(transport.startedPuts == ["r1"])
        #expect(transport.puts.first?.tag.url == handoff.url)
        #expect(try await file("r1")?.handoff == handoff)
    }

    @Test func aHandoffInItsBackoffWaits() async throws {
        try await insertHandedOffFile(
            store, "r1", handoff: liveHandoff("r1", attempts: 1),
            nextAttemptAt: Timestamp(milliseconds: Timestamp.now.milliseconds + 60_000))

        await engine().transfer()

        #expect(api.transfers.isEmpty)
        #expect(transport.startedPuts.isEmpty)
    }

    @Test func aLandedHandoffIsConfirmedDirectly() async throws {
        try await insertHandedOffFile(store, "r1", handoff: liveHandoff("r1", putLanded: true))

        await engine().transfer()

        #expect(api.transfers == ["token-confirm r1 token-r1"])
        #expect(transport.startedPuts.isEmpty)
        #expect(transport.startedConfirms.isEmpty)
        let file = try #require(try await file("r1"))
        #expect(file.localState == .uploaded)
        #expect(file.handoff == nil)
    }

    @Test func aLandedHandoffWhoseConfirmFailsQueuesABackgroundConfirm() async throws {
        api.transferFailures["token-confirm r1 token-r1"] = URLError(.networkConnectionLost)
        try await insertHandedOffFile(store, "r1", handoff: liveHandoff("r1", putLanded: true))

        await engine().transfer()

        #expect(transport.startedPuts.isEmpty)
        #expect(transport.startedConfirms == ["r1"])
        #expect(transport.confirms.first?.token == "token-r1")
        #expect(transport.confirms.first?.tag.step == .confirm)
        let handoff = try #require(try await file("r1")?.handoff)
        // The queued confirm's answer counts the try.
        #expect(handoff.attempts == 0)
        #expect(handoff.lastFailure == .network)
    }

    @Test func aConfirmOutageCostsOneAttemptPerPass() async throws {
        api.transferFailures["token-confirm r1 token-r1"] = URLError(.networkConnectionLost)
        try await insertHandedOffFile(store, "r1", handoff: liveHandoff("r1", putLanded: true))
        let transfers = Transfers(store: store, api: api, checkStopped: {}, uploads: transport)

        for pass in 1...2 {
            _ = try await transfers.uploadPass()
            let queued = try #require(transport.confirms.last)
            transport.running = []
            try await transfers.handle(UploadEvent(tag: queued.tag, outcome: .networkError))
            #expect(try await file("r1")?.handoff?.attempts == pass)
            // Ends the backoff, as its timer would.
            try await store.write { writer in try writer.updateFile("r1") { $0.nextAttemptAt = nil } }
        }

        #expect(transport.startedConfirms == ["r1", "r1"])
    }

    @Test(arguments: [
        (liveHandoff("r1", attempts: 1, lastFailure: .uploadStatus(500)), true),
        (liveHandoff("r1", attempts: 1, putLanded: true, lastFailure: .confirmStatus(503)), true),
        (liveHandoff("r1", attempts: 1, lastFailure: .network), false),
        (liveHandoff("r1", attempts: UploadHandoff.takeBackAttempts, lastFailure: .uploadStatus(500)), true),
    ])
    func aHandoffWhoseLastAttemptFailedFailsThePass(handoff: UploadHandoff, reportable: Bool) async throws {
        try await insertHandedOffFile(
            store, "r1", handoff: handoff, nextAttemptAt: Timestamp(milliseconds: Timestamp.now.milliseconds + 60_000))
        let transfers = Transfers(store: store, api: api, checkStopped: {}, uploads: transport)

        let result = try await transfers.uploadPass()

        let error = try #require(result.firstError)
        // A network failure is one diagnostics never hears of, as when offline.
        #expect(isReportableFailure(error) == reportable)
    }

    @Test func aHandoffWhosePutKeepsFailingShowsTheTransfersFailed() async throws {
        try await captured("r1")
        let engine = engine()
        await engine.transfer()
        let put = try #require(transport.puts.first)

        await transport.finish(put.tag, .status(500))
        await engine.transfer()

        #expect(engine.transferStatus == .error)
        engine.stop()
    }

    @Test func aLandedHandoffWhoseConfirmIsRefusedIsTakenBack() async throws {
        api.transferFailures["token-confirm r1 token-r1"] = APIStatusError(status: 404, detail: "Not found.")
        try await insertHandedOffFile(store, "r1", handoff: liveHandoff("r1", putLanded: true))

        await engine().transfer()

        #expect(api.transfers == ["token-confirm r1 token-r1"])
        #expect(transport.startedConfirms.isEmpty)
        let file = try #require(try await file("r1"))
        #expect(file.localState == .captured)
        #expect(file.handoff == nil)
        #expect(file.error == "Not found.")
        #expect(file.nextAttemptAt != nil)
    }

    @Test func anExpiredHandoffTakesANewSlot() async throws {
        let expired = liveHandoff("r1", expiresAt: Timestamp(milliseconds: Timestamp.now.milliseconds - 1_000))
        try await insertHandedOffFile(store, "r1", handoff: expired, uploadAttempts: 2)

        await engine().transfer()

        #expect(api.transfers == ["slot r1"])
        #expect(transport.startedPuts == ["r1"])
        let file = try #require(try await file("r1"))
        #expect(file.localState == .uploading)
        #expect(file.handoff != nil)
        #expect(file.handoff != expired)
        #expect(file.uploadAttempts == 2)
    }

    @Test func anExpiredHandoffWithARunningTaskStartsNoSecondUpload() async throws {
        let expired = liveHandoff("r1", expiresAt: Timestamp(milliseconds: Timestamp.now.milliseconds - 1_000))
        try await insertHandedOffFile(store, "r1", handoff: expired)
        transport.running = [UploadTaskTag(recordingID: "r1", userID: store.userID, step: .put, url: expired.url)]

        await engine().transfer()

        #expect(transport.startedPuts == ["r1"])
        #expect(transport.overlappingStarts.isEmpty)
    }

    @Test(arguments: [
        liveHandoff("r1", refused: true, refusedStatus: 409), liveHandoff("r1", refused: true, refusedStatus: 404),
        liveHandoff("r1", attempts: UploadHandoff.takeBackAttempts),
        liveHandoff("r1", expiresAt: Timestamp(milliseconds: 0), attempts: UploadHandoff.takeBackAttempts),
        liveHandoff("r1", expiresAt: Timestamp(milliseconds: 0), refused: true, refusedStatus: 409),
    ])
    func aHandoffTakenBackBacksOffBeforeANewSlot(handoff: UploadHandoff) async throws {
        try await insertHandedOffFile(store, "r1", handoff: handoff, uploadAttempts: 2, error: "Refused.")
        let before = Timestamp.now

        await engine().transfer()

        #expect(api.transfers.isEmpty)
        #expect(transport.startedPuts.isEmpty)
        let file = try #require(try await file("r1"))
        #expect(file.localState == .captured)
        #expect(file.handoff == nil)
        #expect(file.uploadAttempts == 3)
        #expect(file.error == "Refused.")
        // Two failures before this one: 30 seconds doubled twice.
        #expect(try #require(file.nextAttemptAt).milliseconds >= before.milliseconds + 120_000)
    }

    @Test(arguments: [
        (Timestamp(Date().addingTimeInterval(3600)), "The upload does not match its size."),
        (Timestamp(milliseconds: 0), "The upload does not match its size."),
        (Timestamp(Date().addingTimeInterval(3600)), APIStatusError(status: 413).message),
    ])
    func aHandoffRefusedForItsSizeFailsTheFile(expiresAt: Timestamp, message: String) async throws {
        let sink = RecordingAnalyticsSink()
        try await insertHandedOffFile(
            store, "r1", handoff: liveHandoff("r1", expiresAt: expiresAt, refused: true, refusedStatus: 413),
            error: message)

        await engine(analytics: sink.client).transfer()

        #expect(api.transfers.isEmpty)
        let file = try #require(try await file("r1"))
        #expect(file.localState == .failedUpload)
        #expect(file.handoff == nil)
        #expect(file.error == message)
        #expect(sink.captures.map(\.name) == ["upload_failed"])
    }

    @Test func aHandoffWithItsAudioGoneIsTakenBack() async throws {
        try await insertHandedOffFile(store, "r1", handoff: liveHandoff("r1"))
        try FileManager.default.removeItem(at: store.audioFolder.appending(path: "r1.m4a"))

        await engine().transfer()

        #expect(transport.startedPuts.isEmpty)
        let file = try #require(try await file("r1"))
        #expect(file.localState == .failedUpload)
        #expect(file.handoff == nil)
    }

    @Test func aSlotGrantAfterAStopSavesNoHandoff() async throws {
        try await captured("r1")
        let engine = engine()
        api.onTransfer = { entry in
            if entry == "slot r1" { engine.stop() }
        }

        await engine.transfer()

        #expect(api.transfers == ["slot r1"])
        #expect(transport.startedPuts.isEmpty)
        #expect(try await file("r1")?.handoff == nil)
    }

    @Test func holdsARecordingOverThreeHoursUntilItIsSplit() async throws {
        try await captured("r1")
        try await captured("r2")
        try await store.write { writer in
            try writer.db.execute(sql: "UPDATE recording_files SET local_duration_ms = 10800001 WHERE id = 'r1'")
        }
        let engine = engine()

        await engine.transfer()

        #expect(api.transfers == ["slot r2"])
        #expect(transport.startedPuts == ["r2"])
        #expect(try await file("r1")?.localState == .captured)
    }

    @Test func holdsAnUnsplitRecordingOverThePerFileLimit() async throws {
        try await captured("r1", audio: "0123456789")
        try await captured("r2", audio: "01234")
        try await store.setMeta(.storage, to: StorageUsage(usedBytes: 0, quotaBytes: 1_000, maxFileBytes: 5))
        let engine = engine()

        await engine.transfer()

        #expect(api.transfers == ["slot r2"])
        #expect(transport.startedPuts == ["r2"])
        #expect(try await file("r1")?.localState == .captured)
    }

    @Test func uploadsARecordingWithNoKnownLength() async throws {
        try await captured("r1")
        try await store.write { writer in
            try writer.db.execute(sql: "UPDATE recording_files SET local_duration_ms = NULL WHERE id = 'r1'")
        }

        await engine().transfer()

        #expect(api.transfers == ["slot r1"])
        #expect(transport.startedPuts == ["r1"])
    }

    @Test func skipsAnImportRecordingThatHasNoFile() async throws {
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "imp", createdAt: noon, tuneID: nil, source: "import", origin: "slippery_hill",
                    originURL: "https://slippery-hill.com/recording/42", addedAt: noon))
        }
        let engine = engine()

        await engine.transfer()

        #expect(api.transfers.isEmpty)
        #expect(try await file("imp") == nil)
        #expect(engine.transferStatus == .idle)
    }

    @Test(arguments: [0, 1] as [Int64])
    func waitsUntilTheRecordingRowHasBeenPushed(serverSeq: Int64) async throws {
        try await captured("r1", serverSeq: serverSeq, queued: true)

        await engine().transfer()

        #expect(api.transfers.isEmpty)
        #expect(try await file("r1")?.localState == .captured)
    }

    @Test func marksAFileWhoseRecordingIsPastPendingAsUploaded() async throws {
        try await captured("r1", recordingState: "processing")

        await engine().transfer()

        #expect(api.transfers.isEmpty)
        #expect(try await file("r1")?.localState == .uploaded)
    }

    @Test func blocksAQuotaRefusalAndKeepsTheFile() async throws {
        let audio = try await captured("r1")
        api.transferFailures["slot r1"] = APIStatusError(
            status: 413, problemType: quotaProblem, detail: "This recording would pass your storage quota.")
        let engine = engine()

        await engine.transfer()

        let file = try #require(try await file("r1"))
        #expect(file.localState == .blockedQuota)
        #expect(file.error == "This recording would pass your storage quota.")
        #expect(exists(audio))
        #expect(engine.transferStatus == .idle)
    }

    @Test(arguments: [413, 422])
    func failsARefusalOfTheRequestItselfForGood(status: Int) async throws {
        try await captured("r1")
        try await captured("r2")
        api.transferFailures["slot r1"] = APIStatusError(status: status, detail: "The file is too large.")
        let engine = engine()

        await engine.transfer()

        let file = try #require(try await file("r1"))
        #expect(file.localState == .failedUpload)
        #expect(file.error == "The file is too large.")
        #expect(file.uploadAttempts == 0)
        #expect(try await self.file("r2")?.localState == .uploading)
        #expect(engine.transferStatus == .idle)
    }

    @Test func queuesTheRecordingAgainAndBacksOffWhenTheSlotRequestFindsNoRow() async throws {
        try await captured("r1")
        api.transferFailures["slot r1"] = APIStatusError(status: 404)

        await engine().transfer()

        let file = try #require(try await file("r1"))
        #expect(file.localState == .captured)
        #expect(file.uploadAttempts == 1)
        #expect(try #require(file.nextAttemptAt) > .now)
        let queued = try await store.pendingChanges(limit: 10)
        #expect(queued.map(\.rowID) == ["r1"])
        #expect(queued.first?.tableName == .recordings)
    }

    @Test func aRecordingRefusedOnPushFailsItsUploadAndARetrySendsItAgain() async throws {
        let sink = RecordingAnalyticsSink()
        let audio = try await captured("r1", serverSeq: 0, queued: true)
        api.respondToPush = { changes in
            changes.map { PushResult(table: $0.table, id: $0.id, status: .invalid, reason: "bad") }
        }
        let engine = engine(analytics: sink.client)

        await engine.sync()
        await engine.transfer()

        #expect(api.transfers.isEmpty)
        #expect(try await file("r1")?.localState == .failedUpload)
        #expect(exists(audio))
        #expect(try await store.pendingChangeCount() == 0)
        #expect(sink.captures.map(\.name) == ["upload_failed"])

        try await Commands(store: store).retryUpload("r1")
        api.respondToPush = { $0.map(FakeSyncAPI.applied) }
        await engine.sync()
        await engine.transfer()

        #expect(api.transfers == ["slot r1"])
        #expect(transport.startedPuts == ["r1"])
        engine.stop()
    }

    @Test func takesASlotConflictAsAlreadyUploaded() async throws {
        try await captured("r1")
        api.transferFailures["slot r1"] = APIStatusError(status: 409)

        await engine().transfer()

        #expect(api.transfers == ["slot r1"])
        #expect(try await file("r1")?.localState == .uploaded)
    }

    @Test func backsOffATransientFailureAndKeepsItsReason() async throws {
        try await captured("r1", attempts: 2)
        api.transferFailures["slot r1"] = APIStatusError(status: 500)
        let engine = engine()
        let before = Timestamp.now

        await engine.transfer()

        let after = Timestamp.now
        let file = try #require(try await file("r1"))
        #expect(file.localState == .captured)
        #expect(file.uploadAttempts == 3)
        #expect(file.error == "API request failed with status 500")
        let next = try #require(file.nextAttemptAt).milliseconds
        // Two failures before this one: 30 seconds doubled twice.
        #expect(next >= before.milliseconds + 120_000 && next <= after.milliseconds + 120_000)
        #expect(engine.transferStatus == .error)
        engine.stop()
    }

    @Test func doublesTheBackoffUpToHalfAnHour() {
        #expect(uploadBackoff(attempts: 0) == .seconds(30))
        #expect(uploadBackoff(attempts: 1) == .seconds(60))
        #expect(uploadBackoff(attempts: 5) == .seconds(960))
        #expect(uploadBackoff(attempts: 6) == .seconds(1_800))
        #expect(uploadBackoff(attempts: 200) == .seconds(1_800))
    }

    @Test func skipsAFileStillInItsBackoff() async throws {
        try await captured(
            "r1", attempts: 1, nextAttemptAt: Timestamp(milliseconds: Timestamp.now.milliseconds + 60_000))

        await engine().transfer()

        #expect(api.transfers.isEmpty)
    }

    @Test func keepsTheTryCountOnceARetriedFileIsHandedOff() async throws {
        try await captured("r1", attempts: 3, nextAttemptAt: Timestamp(milliseconds: 0))

        await engine().transfer()

        let file = try #require(try await file("r1"))
        #expect(file.localState == .uploading)
        #expect(file.handoff != nil)
        #expect(file.uploadAttempts == 3)
        #expect(file.nextAttemptAt == nil)
        #expect(file.error == nil)
    }

    @Test func retriesAFileLeftUploading() async throws {
        try await captured("r1", state: .uploading)

        await engine().transfer()

        #expect(api.transfers == ["slot r1"])
        #expect(transport.startedPuts == ["r1"])
    }

    @Test func holdsTheFirstTransientErrorAndStillSendsTheRest() async throws {
        try await captured("r1")
        try await captured("r2")
        api.transferFailures["slot r1"] = APIStatusError(status: 503)
        let engine = engine()

        await engine.transfer()

        #expect(try await file("r2")?.localState == .uploading)
        #expect(engine.transferStatus == .error)
        engine.stop()
    }

    @Test func anAuthFailureEndsThePass() async throws {
        try await captured("r1")
        try await captured("r2")
        api.transferFailures["slot r1"] = APIStatusError(status: 401)
        api.transferFailures["slot r2"] = APIStatusError(status: 401)
        let engine = engine()

        await engine.transfer()

        #expect(api.transfers.count == 1)
        engine.stop()
    }

    @Test func skipsABlockedFileUntilTheUsageShowRoom() async throws {
        try await captured("r1", audio: "0123456789", state: .blockedQuota)
        try await store.setMeta(.storage, to: StorageUsage(usedBytes: 95, quotaBytes: 100, maxFileBytes: 50))
        let engine = engine()

        await engine.transfer()
        #expect(api.transfers.isEmpty)

        try await store.setMeta(.storage, to: StorageUsage(usedBytes: 50, quotaBytes: 100, maxFileBytes: 50))
        await engine.transfer()
        #expect(api.transfers == ["slot r1"])
    }

    @Test func aStopMidPassSendsNoFurtherRequest() async throws {
        try await captured("r1")
        try await captured("r2")
        let engine = engine()
        api.onTransfer = { entry in
            if entry.hasPrefix("slot") { engine.stop() }
        }

        await engine.transfer()

        #expect(api.transfers.count == 1)
        #expect(api.transfers.first?.hasPrefix("slot") == true)
        // Left for the next pass, which retries a file left uploading.
        let states = try await store.read { db in try RecordingFile.fetchAll(db).map(\.localState) }
        #expect(states.contains(.uploaded) == false)
    }

    @Test func aStoppedPassSendsNoSlotOrDownloadRequest() async throws {
        try await captured("r1")
        try await ready("d1")
        try await store.setMeta(.keepOffline, to: true)
        let stopped = Transfers(store: store, api: api, checkStopped: { throw RunStopped() }, uploads: transport)

        await #expect(throws: RunStopped.self) { _ = try await stopped.uploadPass() }
        await #expect(throws: RunStopped.self) {
            try await stopped.downloadPass(
                fetch: { id in try await stopped.downloadOne(id) },
                fetchPeaksFor: { id in try await stopped.fetchPeaks(id) })
        }

        #expect(api.transfers.isEmpty)
    }

    @Test func failsAFileMissingFromDiskInsteadOfRetryingIt() async throws {
        let audio = try await captured("r1")
        try FileManager.default.removeItem(at: audio)
        let engine = engine()

        await engine.transfer()

        #expect(api.transfers.isEmpty)
        let file = try #require(try await file("r1"))
        #expect(file.localState == .failedUpload)
        #expect(file.error == missingAudio)
        #expect(file.uploadAttempts == 0)
        #expect(engine.transferStatus == .idle)
    }

    @Test func sendsNothingWhileOffline() async throws {
        try await captured("r1")
        let engine = engine(isOffline: { true })

        await engine.transfer()

        #expect(api.transfers.isEmpty)
        #expect(engine.transferStatus == .offline)
        engine.stop()
    }

    // MARK: Tombstones

    @Test func dropsTheFileOfAnUploadedRecordingDeletedElsewhere() async throws {
        let audio = try await captured("r1", state: .uploaded, recordingState: "ready")
        try await store.write { writer in
            try writer.applyPullPage(rows: [(.recordings, Self.tombstone("r1"))], nextSince: 5)
        }

        await engine().transfer()

        #expect(try await file("r1") == nil)
        #expect(exists(audio) == false)
    }

    @Test func keepsTheFileOfASplitParentDeletedElsewhereWhileAPieceWaits() async throws {
        let audio = try await captured("r1", state: .uploaded, recordingState: "ready")
        let waiting = Recording(
            id: "p1", tuneID: nil, source: "microphone", state: "processing", splitFromID: "r1",
            createdBySplitID: "s1")
        try await store.write { writer in
            try writer.put(waiting)
            try writer.applyPullPage(rows: [(.recordings, Self.tombstone("r1"))], nextSince: 5)
        }

        await engine().transfer()
        #expect(try await file("r1") != nil)
        #expect(exists(audio))

        var cut = waiting
        cut.state = "ready"
        try await store.write { [cut] writer in try writer.put(cut) }
        await engine().transfer()
        #expect(try await file("r1") == nil)
        #expect(exists(audio) == false)
    }

    @Test func restoresARecordingDeletedElsewhereBeforeItsAudioUploaded() async throws {
        let audio = try await captured("r1", state: .failedUpload)
        try await store.write { writer in
            try writer.applyPullPage(rows: [(.recordings, Self.tombstone("r1"))], nextSince: 5)
        }
        api.transferFailures["slot r1"] = APIStatusError(status: 500)
        let engine = engine()

        await engine.transfer()

        let row = try #require(try await recording("r1"))
        #expect(row.deletedAt == nil)
        #expect(row.tuneID == nil)
        #expect(try await file("r1")?.localState == .captured)
        #expect(exists(audio))
        #expect(try await store.pendingChanges(limit: 10).map(\.rowID) == ["r1"])
        engine.stop()
    }

    @Test func keepsADeleteFromElsewhereWhenTheAudioIsMissing() async throws {
        let audio = try await captured("r1", state: .failedUpload)
        try FileManager.default.removeItem(at: audio)
        try await store.write { writer in
            try writer.applyPullPage(rows: [(.recordings, Self.tombstone("r1"))], nextSince: 5)
        }

        await engine().transfer()

        #expect(try await recording("r1")?.deletedAt != nil)
        #expect(try await file("r1") == nil)
        #expect(try await store.pendingChanges(limit: 10).isEmpty)
    }

    @Test func aRefusedRecordingDeleteKeepsAudioNotYetUploaded() async throws {
        let audio = try await captured("r1")
        try await Commands(store: store).deleteRecording("r1", at: later(1_000))
        let sent = try await store.pendingChanges(limit: 10)
        let engine = engine()

        await engine.transfer()
        #expect(try await file("r1")?.localState == .captured)
        #expect(exists(audio))
        #expect(try await recording("r1")?.deletedAt != nil)
        #expect(try await store.pendingChanges(limit: 10).map(\.op) == [.delete])
        #expect(api.transfers.isEmpty)

        // A newer edit from another device keeps the recording on the server.
        var kept = Self.tombstone("r1")
        kept["updated_at"] = .string(later(2_000).iso)
        kept["deleted_at"] = .null
        kept["state"] = .string("pending_upload")
        let refusal = PushResult(table: .recordings, id: "r1", status: .stale, row: kept)
        try await store.writeDroppingFiles { writer in
            try writer.applyPushResults(sent: sent, results: [refusal])
        }
        #expect(try await store.unsentWork() == .recordings, "the live recording's audio is unsent")
        await engine.transfer()

        #expect(try await recording("r1")?.deletedAt == nil)
        #expect(api.transfers == ["slot r1"])
        #expect(transport.puts.first?.file == audio)
        engine.stop()
    }

    @Test func aConfirmedRecordingDeleteDropsAudioNotYetUploaded() async throws {
        let audio = try await captured("r1")
        try await Commands(store: store).deleteRecording("r1", at: later(1_000))
        let sent = try await store.pendingChanges(limit: 10)

        try await store.writeDroppingFiles { writer in
            try writer.applyPushResults(
                sent: sent, results: [PushResult(table: .recordings, id: "r1", status: .applied)])
        }
        #expect(try await store.unsentWork() == nil, "a confirmed delete holds up no sign-out")

        await engine().transfer()

        #expect(try await file("r1") == nil)
        #expect(exists(audio) == false)
        #expect(try await recording("r1")?.deletedAt != nil)
    }

    @Test func aDeleteStopsTheBackgroundUploadOfAudioNotYetUploaded() async throws {
        let handoff = liveHandoff("r1")
        try await insertHandedOffFile(store, "r1", handoff: handoff)
        transport.running = [UploadTaskTag(recordingID: "r1", userID: store.userID, step: .put, url: handoff.url)]

        try await Commands(store: store).deleteRecording("r1", at: later(1_000))

        let file = try #require(try await file("r1"))
        #expect(file.handoff == nil)
        #expect(file.localState == .captured)

        await engine().transfer()
        #expect(transport.running.isEmpty)
        #expect(transport.startedPuts.isEmpty)
    }

    @Test func deletingARecordingDeletedElsewhereLeavesItToTheNextPass() async throws {
        let audio = try await captured("r1", state: .failedUpload)
        try await store.write { writer in
            try writer.applyPullPage(rows: [(.recordings, Self.tombstone("r1"))], nextSince: 5)
        }
        try await Commands(store: store).deleteRecording("r1", at: later(120_000))
        api.transferFailures["slot r1"] = APIStatusError(status: 500)
        let engine = engine()

        await engine.transfer()

        // Restored unfiled as any recording deleted elsewhere before its audio uploaded.
        #expect(try await recording("r1")?.deletedAt == nil)
        #expect(try await file("r1")?.localState == .captured)
        #expect(exists(audio))
        engine.stop()
    }

    @Test func dropsAFileWithNoRecordingRow() async throws {
        let url = store.audioFolder.appending(path: "orphan.m4a")
        try Data("x".utf8).write(to: url)
        try await store.write { writer in
            try RecordingFile(id: "orphan", localState: .downloaded, fileName: "orphan.m4a").insert(writer.db)
        }

        await engine().transfer()

        #expect(try await file("orphan") == nil)
        #expect(exists(url) == false)
    }

    @Test func leavesACaptureInProgressAlone() async throws {
        try await store.write { writer in
            try RecordingFile(id: "c1", localState: .capturing, fileName: "c1.aac").insert(writer.db)
        }

        await engine().transfer()

        #expect(try await file("c1")?.localState == .capturing)
    }

    @Test func findsOnlyFinishedFilesWhoseRecordingIsGone() async throws {
        try await captured("live", state: .uploaded, recordingState: "ready")
        try await captured("deleted", state: .uploaded, recordingState: "ready")
        try await store.write { writer in
            try writer.applyPullPage(rows: [(.recordings, Self.tombstone("deleted"))], nextSince: 5)
            try RecordingFile(id: "rowless", localState: .downloaded, fileName: "rowless.m4a").insert(writer.db)
            try RecordingFile(id: "capture", localState: .capturing, fileName: "capture.aac").insert(writer.db)
        }

        let found = try await store.read { db in try Transfers.orphanedFiles(db).map(\.id).sorted() }

        #expect(found == ["deleted", "rowless"])
    }

    nonisolated static func tombstone(_ id: String) -> JSONObject {
        [
            "id": .string(id), "created_at": .string(noon.iso), "updated_at": .string(later(60_000).iso),
            "deleted_at": .string(later(60_000).iso), "server_seq": .integer(5), "source": .string("microphone"),
            "added_at": .string(noon.iso), "recorded_at": .string(noon.iso), "recorded_precision": .string("time"),
            "position": .integer(0), "state": .string("ready"),
        ]
    }

    // MARK: Plan

    @Test func anAcceptedRecordingUploadsAfterPremiumEnds() async throws {
        try await storeEntitlement(store, source: "comp", expiresAt: noon)
        try await captured("r1")

        await engine().transfer()

        #expect(api.transfers == ["slot r1"])
        #expect(transport.startedPuts == ["r1"])
    }

    @Test func aPlanRefusalOfASlotLeavesTheFileAsItWasAndTheRestStillGo() async throws {
        let sink = RecordingAnalyticsSink()
        try await store.setMeta(.keepOffline, to: true)
        try await captured("r1", attempts: 1)
        try await captured("r2")
        try await ready("d1")
        try await store.write { writer in try writer.updateFile("r1") { $0.error = "earlier" } }
        api.transferFailures["slot r1"] = APIStatusError(
            status: 403, problemType: premiumRequiredProblem, detail: "Premium required.")
        let engine = engine(analytics: sink.client)
        let before = try #require(try await file("r1"))

        await engine.transfer()

        #expect(api.transfers == ["slot r1", "slot r2", "url d1", "get d1"])
        #expect(try await file("r1") == before)
        #expect(try await file("r2")?.localState == .uploading)
        #expect(engine.transferStatus == .idle)
        #expect(engine.status != .unauthorized)
        #expect(sink.captures.isEmpty)
    }

    @Test func keepOfflineDownloadsWhileFree() async throws {
        try await storeEntitlement(store, source: nil)
        try await store.setMeta(.keepOffline, to: true)
        try await ready("d1")

        await engine().transfer()

        #expect(api.transfers == ["url d1", "get d1"])
        #expect(try await file("d1")?.localState == .downloaded)
    }

    // MARK: Download

    @Test func keepOfflineDownloadsEveryReadyRecordingWithoutAFile() async throws {
        try await store.setMeta(.keepOffline, to: true)
        try await ready("d1")
        try await captured("mine", state: .uploaded, recordingState: "ready")

        await engine().transfer()

        #expect(api.transfers == ["url d1", "get d1"])
        let file = try #require(try await file("d1"))
        #expect(file.localState == .downloaded)
        #expect(file.contentType == "audio/mp4")
        #expect(file.bytes == Int64(api.objectData.count))
        let url = store.audioFolder.appending(path: try #require(file.fileName))
        #expect(try Data(contentsOf: url) == api.objectData)
        #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func leavesCapturedAudioInTheBackup() async throws {
        let audio = try await captured("r1")

        await engine().transfer()

        #expect(try audio.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == false)
    }

    @Test func downloadsNothingAheadWhileKeepOfflineIsOff() async throws {
        try await ready("d1")

        await engine().transfer()

        #expect(api.transfers.isEmpty)
    }

    @Test func oneRecordingsFailedDownloadDoesNotStopTheRest() async throws {
        try await store.setMeta(.keepOffline, to: true)
        try await ready("d1", file: RecordingFile(id: "d1", localState: .uploaded))
        try await ready("d2")
        api.transferFailures["get d1"] = TransferError(status: 403)

        await engine().transfer()

        let failed = try #require(try await file("d1"))
        #expect(failed.localState == .uploaded)
        #expect(failed.error == TransferError(status: 403).message)
        #expect(failed.fileName == nil)
        #expect(try await file("d2")?.localState == .downloaded)
    }

    @Test func aFailedDownloadWaitsOutItsBackoffBeforeTheNextPassRetries() async throws {
        try await store.setMeta(.keepOffline, to: true)
        try await ready("d1")
        api.transferFailures["url d1"] = TransferError(status: 500)
        var now = ContinuousClock.now
        let engine = engine()
        engine.downloadRetries.now = { now }

        await engine.transfer()
        api.transferFailures = [:]
        await engine.transfer()
        #expect(api.transfers.count(where: { $0 == "url d1" }) == 1)

        now = now.advanced(by: uploadBackoff(attempts: 0))
        await engine.transfer()
        #expect(api.transfers.count(where: { $0 == "url d1" }) == 2)
        #expect(try await file("d1")?.localState == .downloaded)
    }

    @Test func noConnectionEndsTheDownloadPass() async throws {
        try await store.setMeta(.keepOffline, to: true)
        let ids = (1...(downloadConcurrency + 2)).map { "d\($0)" }
        for id in ids {
            try await ready(id)
            api.transferFailures["url \(id)"] = URLError(.notConnectedToInternet)
        }
        let engine = engine()

        await engine.transfer()

        // Only the downloads already under way when the first failed ever asked.
        #expect(api.transfers.count <= downloadConcurrency)
        #expect(engine.transferStatus == .error)
        engine.stop()
    }

    @Test func keepOfflineDownloadsOnlyAFewRecordingsAtOnce() async throws {
        try await store.setMeta(.keepOffline, to: true)
        let ids = (1...(downloadConcurrency + 2)).map { "d\($0)" }
        for id in ids { try await ready(id) }
        let held = HeldTransfers()
        api.onTransfer = { entry in
            if entry.hasPrefix("get ") { await held.hold() }
        }
        let engine = engine()
        let urls = { self.api.transfers.count(where: { $0.hasPrefix("url ") }) }

        let pass = Task { await engine.transfer() }
        try await eventually { held.count == downloadConcurrency }
        #expect(urls() == downloadConcurrency)

        held.releaseOne()
        try await eventually { held.count == downloadConcurrency }
        #expect(urls() == downloadConcurrency + 1)

        held.releaseAll()
        await pass.value
        for id in ids {
            #expect(try await file(id)?.localState == .downloaded)
        }
    }

    @Test func keepOfflineFetchesNothingForARecordingWhoseCopyIsCurrent() async throws {
        try await store.setMeta(.keepOffline, to: true)
        try await ready(
            "d1",
            file: RecordingFile(
                id: "d1", localState: .downloaded, fileName: "d1-rev1.m4a", blobRev: "rev1",
                peaksFileName: "d1-p1.peaks", peaksRev: "p1"),
            peaksRev: "p1")
        try Data("audio".utf8).write(to: store.audioFolder.appending(path: "d1-rev1.m4a"))

        await engine().transfer()

        #expect(api.transfers.isEmpty)
    }

    @Test func recoversARowStuckDownloading() async throws {
        try await store.setMeta(.keepOffline, to: true)
        try await ready("d1", file: RecordingFile(id: "d1", localState: .downloading))

        await engine().transfer()

        #expect(try await file("d1")?.localState == .downloaded)
    }

    @Test func downloadReturnsTheLocalFileWithoutARequest() async throws {
        let audio = try await captured("r1", state: .uploaded, recordingState: "ready")

        let url = await engine().download("r1")

        #expect(url == audio)
        #expect(api.transfers.isEmpty)
    }

    @Test func downloadFetchesAReadyRecording() async throws {
        try await ready("d1")

        let url = try #require(await engine().download("d1"))

        #expect(try Data(contentsOf: url) == api.objectData)
        #expect(api.transfers == ["url d1", "get d1"])
    }

    @Test func downloadReturnsNilForARecordingNotReady() async throws {
        try await captured("r1", state: .uploaded, recordingState: "processing")
        try FileManager.default.removeItem(at: store.audioFolder.appending(path: "r1.m4a"))

        #expect(await engine().download("r1") == nil)
        #expect(api.transfers.isEmpty)
    }

    @Test func downloadWhileOfflineReturnsOnlyALocalFile() async throws {
        try await ready("d1")

        #expect(await engine(isOffline: { true }).download("d1") == nil)
        #expect(api.transfers.isEmpty)
    }

    @Test func aFailedDownloadOfANeverFetchedRecordingLeavesNoFileRow() async throws {
        try await ready("d1")
        api.transferFailures["get d1"] = TransferError(status: 500)

        #expect(await engine().download("d1") == nil)
        #expect(try await file("d1") == nil)
        let leftovers = try FileManager.default.contentsOfDirectory(
            atPath: store.audioFolder.path(percentEncoded: false))
        #expect(leftovers.isEmpty)
    }

    @Test func runsOneFetchForTwoDownloadsOfTheSameRecording() async throws {
        try await ready("d1")
        let engine = engine()
        let gate = Gate()
        api.onTransfer = { entry in
            if entry == "get d1" { await gate.wait() }
        }

        async let first = engine.download("d1")
        try await eventually { gate.isWaiting }
        #expect(engine.downloading == ["d1"])
        async let second = engine.download("d1")
        try await eventually { engine.joinedFetches == 1 }
        gate.open()
        let urls = await [first, second]

        #expect(urls[0] != nil && urls[0] == urls[1])
        #expect(api.transfers == ["url d1", "get d1"])
        #expect(engine.downloading.isEmpty)
    }

    @Test func aStopMidDownloadSendsNoFurtherRequest() async throws {
        try await ready("d1")
        let engine = engine()
        api.onTransfer = { entry in
            if entry == "url d1" { engine.stop() }
        }

        #expect(await engine.download("d1") == nil)
        #expect(api.transfers == ["url d1"])
    }

    @Test func aDownloadAfterAStopSendsNothing() async throws {
        let stamp = later(1)
        try await ready("d1", file: RecordingFile(id: "d1", localState: .uploaded, updatedAt: stamp))
        let engine = engine()
        engine.stop()

        #expect(await engine.download("d1") == nil)

        #expect(api.transfers.isEmpty)
        #expect(try await file("d1")?.updatedAt == stamp)
    }

    @Test func aStoppedDownloadWritesNothing() async throws {
        let stamp = later(1)
        try await ready("d1", file: RecordingFile(id: "d1", localState: .uploaded, updatedAt: stamp))
        let stopped = Transfers(store: store, api: api, checkStopped: { throw RunStopped() }, uploads: transport)

        await #expect(throws: RunStopped.self) { _ = try await stopped.downloadOne("d1") }

        let file = try #require(try await file("d1"))
        #expect(file.localState == .uploaded)
        #expect(file.updatedAt == stamp)
    }

    @Test func aStopWhileMarkingADownloadSendsNoRequest() async throws {
        try await ready("d1")
        let checks = Counter()
        // Lets the check before the first write pass, as a stop that lands during that write.
        let transfers = Transfers(
            store: store, api: api,
            checkStopped: {
                checks.count += 1
                if checks.count > 1 { throw RunStopped() }
            }, uploads: transport)

        await #expect(throws: RunStopped.self) { _ = try await transfers.downloadOne("d1") }

        #expect(api.transfers.isEmpty)
    }

    @Test func stopAndWaitWaitsForADownloadInFlight() async throws {
        try await ready("d1")
        let engine = engine()
        let gate = Gate()
        api.onTransfer = { entry in
            if entry == "get d1" { await gate.wait() }
        }
        let download = Task { await engine.download("d1") }
        try await eventually { gate.isWaiting }

        var began = false
        var opened = false
        var finishedAfterTheDownload = false
        let stopping = Task {
            began = true
            await engine.stopAndWait()
            finishedAfterTheDownload = opened
        }
        try await eventually { began }

        opened = true
        gate.open()
        await stopping.value
        #expect(finishedAfterTheDownload)
        _ = await download.value
    }

    // MARK: Stale files and peaks

    @Test func aCapturedFileIsNeverStaleEvenAfterATrimRevisionArrives() async throws {
        let audio = try await captured("r1", state: .uploaded, recordingState: "ready")
        try await store.write { writer in
            guard var row = try Recording.fetchOne(writer.db, key: "r1") else { return }
            row.playbackRev = "trimmed1"
            try row.update(writer.db)
        }

        let url = await engine().download("r1")

        #expect(url == audio)
        #expect(api.transfers.isEmpty)
    }

    /// What an export takes as the recording's audio on disk: never a copy a trim left stale.
    @Test(arguments: [("new", true), ("old", false)])
    func currentLocalAudioSkipsAStaleCopy(blobRev: String, isCurrent: Bool) async throws {
        try await ready(
            "d1", file: RecordingFile(id: "d1", localState: .downloaded, fileName: "d1.m4a", blobRev: blobRev),
            playbackRev: "new")
        let url = store.audioFolder.appending(path: "d1.m4a")
        try Data("audio".utf8).write(to: url)
        let row = try #require(try await recording("d1"))

        #expect(store.currentLocalAudio(row, file: try await file("d1")) == (isCurrent ? url : nil))
    }

    @Test func aStaleFileIsRefetchedAndStoresTheSignedRevisionEvenWhenTheRowSaysAnother() async throws {
        try await ready(
            "d1", file: RecordingFile(id: "d1", localState: .downloaded, fileName: "d1.m4a", blobRev: "old"),
            playbackRev: "new")
        try Data("stale audio".utf8).write(to: store.audioFolder.appending(path: "d1.m4a"))
        // The row already shows "new", but a trim landed again after the row's own pull: the
        // signed response, not the row, is what the downloaded bytes must be tagged with.
        api.downloadRevs["d1"] = (rev: "newer-than-row", startMs: 750)

        let url = try #require(await engine().download("d1"))

        #expect(api.transfers == ["url d1", "get d1"])
        #expect(try Data(contentsOf: url) == api.objectData)
        let file = try #require(try await file("d1"))
        #expect(file.blobRev == "newer-than-row")
        #expect(file.blobStartMs == 750)
        #expect(file.fileName == "d1-newer-than-row.m4a")
    }

    @Test func aStaleReDownloadLeavesTheOldFileUntouchedUntilTheRowSwitchesThenRemovesIt() async throws {
        try await ready(
            "d1", file: RecordingFile(id: "d1", localState: .downloaded, fileName: "d1.m4a", blobRev: "old"),
            playbackRev: "new")
        let oldURL = store.audioFolder.appending(path: "d1.m4a")
        try Data("stale audio".utf8).write(to: oldURL)
        api.downloadRevs["d1"] = (rev: "new", startMs: 0)
        api.onTransfer = { entry in
            guard entry == "get d1" else { return }
            // Mid-download: the old file is still at its own path, with its own bytes, since the
            // new one is written beside it and the row has not switched yet.
            #expect(FileManager.default.fileExists(atPath: oldURL.path(percentEncoded: false)))
            #expect((try? Data(contentsOf: oldURL)) == Data("stale audio".utf8))
        }

        let url = try #require(await engine().download("d1"))

        #expect(url.lastPathComponent == "d1-new.m4a")
        #expect(try Data(contentsOf: url) == api.objectData)
        #expect(FileManager.default.fileExists(atPath: oldURL.path(percentEncoded: false)) == false)
        #expect(try await file("d1")?.fileName == "d1-new.m4a")
    }

    @Test func keepOfflineRefetchesAStaleFile() async throws {
        try await store.setMeta(.keepOffline, to: true)
        try await ready(
            "d1", file: RecordingFile(id: "d1", localState: .downloaded, fileName: "d1.m4a", blobRev: "old"),
            playbackRev: "new")
        try Data("stale audio".utf8).write(to: store.audioFolder.appending(path: "d1.m4a"))

        await engine().transfer()

        #expect(api.transfers == ["url d1", "get d1"])
        let file = try #require(try await file("d1"))
        #expect(file.blobRev == "rev1")
        #expect(file.fileName == "d1-rev1.m4a")
        #expect(try Data(contentsOf: store.audioFolder.appending(path: "d1-rev1.m4a")) == api.objectData)
        let oldPath = store.audioFolder.appending(path: "d1.m4a").path(percentEncoded: false)
        #expect(FileManager.default.fileExists(atPath: oldPath) == false)
    }

    @Test func aRowWithNoPeaksRevisionNeverFetchesPeaks() async throws {
        try await store.setMeta(.keepOffline, to: true)
        try await ready("d1", peaksRev: nil)

        await engine().transfer()

        #expect(api.transfers.contains { $0.hasPrefix("peaks") } == false)
        #expect(try await file("d1")?.peaksRev == nil)
    }

    @Test func keepOfflineFetchesPeaksForEveryReadyRecording() async throws {
        try await store.setMeta(.keepOffline, to: true)
        try await ready("d1", peaksRev: "p1")
        api.peaksRevs["d1"] = "p1"

        await engine().transfer()

        #expect(api.transfers.filter { $0.hasPrefix("peaks") } == ["peaks-url d1", "peaks-get d1"])
        #expect(try await file("d1")?.peaksRev == "p1")
        #expect(try await file("d1")?.peaksFileName == "d1-p1.peaks")
    }

    @Test func fetchesPeaksOncePerRevision() async throws {
        try await ready("d1", peaksRev: "p1")
        api.peaksRevs["d1"] = "p1"
        let engine = engine()

        let first = try #require(await engine.peaks("d1"))

        #expect(first == api.peaksData)
        #expect(api.transfers == ["peaks-url d1", "peaks-get d1"])

        let second = await engine.peaks("d1")

        #expect(second == api.peaksData)
        // No further request: this device's copy already matches the signed revision.
        #expect(api.transfers == ["peaks-url d1", "peaks-get d1"])
    }

    @Test func runsOneFetchForTwoPeaksRequestsOfTheSameRecording() async throws {
        try await ready("d1", peaksRev: "p1")
        api.peaksRevs["d1"] = "p1"
        let engine = engine()
        let gate = Gate()
        api.onTransfer = { entry in
            if entry == "peaks-get d1" { await gate.wait() }
        }

        async let first = engine.peaks("d1")
        try await eventually { gate.isWaiting }
        async let second = engine.peaks("d1")
        try await eventually { engine.joinedFetches == 1 }
        gate.open()
        let results = await [first, second]

        #expect(results[0] != nil && results[0] == results[1])
        #expect(api.transfers == ["peaks-url d1", "peaks-get d1"])
    }

    @Test func offlinePeaksReturnsTheLocalCopyWithoutAskingTheServer() async throws {
        let localPeaksURL = store.audioFolder.appending(path: "d1.peaks")
        try Data("local peaks".utf8).write(to: localPeaksURL)
        try await ready(
            "d1", file: RecordingFile(id: "d1", localState: .uploaded, peaksFileName: "d1.peaks"), peaksRev: "p1")

        let data = await engine(isOffline: { true }).peaks("d1")

        #expect(data == Data("local peaks".utf8))
        #expect(api.transfers.isEmpty)
    }

    @Test func localPeaksAreReplacedWhenTheServersArrive() async throws {
        let localPeaksURL = store.audioFolder.appending(path: "d1.peaks")
        try Data("local capture peaks".utf8).write(to: localPeaksURL)
        try await ready(
            "d1", file: RecordingFile(id: "d1", localState: .uploaded, peaksFileName: "d1.peaks"), peaksRev: "p1")
        api.peaksRevs["d1"] = "p1"

        let data = await engine().peaks("d1")

        #expect(data == api.peaksData)
        #expect(FileManager.default.fileExists(atPath: localPeaksURL.path(percentEncoded: false)) == false)
        let file = try #require(try await file("d1"))
        #expect(file.peaksFileName == "d1-p1.peaks")
        #expect(file.peaksRev == "p1")
    }

    @Test func aPeaksFailureDoesNotFailTheDownload() async throws {
        try await ready("d1", peaksRev: "p1")
        api.transferFailures["peaks-url d1"] = TransferError(status: 500)

        let url = try #require(await engine().download("d1"))

        #expect(try Data(contentsOf: url) == api.objectData)
        #expect(try await file("d1")?.peaksRev == nil)
    }

    @Test func offlineReturnsAStaleFileAsIs() async throws {
        try await ready(
            "d1", file: RecordingFile(id: "d1", localState: .downloaded, fileName: "d1.m4a", blobRev: "old"),
            playbackRev: "new")
        try Data("stale audio".utf8).write(to: store.audioFolder.appending(path: "d1.m4a"))

        let url = await engine(isOffline: { true }).download("d1")

        #expect(url == store.audioFolder.appending(path: "d1.m4a"))
        #expect(api.transfers.isEmpty)
    }

    // MARK: Retry

    @Test func retryAsksTheServerThenSyncs() async throws {
        let engine = engine()

        try await engine.retry("r1")

        #expect(api.transfers == ["retry r1"])
        try await eventually { api.pulls.count == 1 }
    }

    @Test func retryAfterAStopSendsNothing() async throws {
        let engine = engine()
        engine.stop()

        await #expect(throws: RunStopped.self) { try await engine.retry("r1") }

        #expect(api.transfers.isEmpty)
    }

    @Test func aRefusedRetryThrows() async throws {
        api.transferFailures["retry r1"] = APIStatusError(status: 409)

        await #expect(throws: APIStatusError(status: 409)) {
            try await engine().retry("r1")
        }
    }
}

/// Holds a request until the test opens it.
@MainActor
final class Gate {
    private var held: CheckedContinuation<Void, Never>?

    var isWaiting: Bool { held != nil }

    func wait() async {
        await withCheckedContinuation { held = $0 }
    }

    func open() {
        held?.resume()
        held = nil
    }
}

/// Holds every request the test routes here until the test lets it go.
@MainActor
final class HeldTransfers {
    private var held: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    var count: Int { held.count }

    func hold() async {
        guard !isOpen else { return }
        await withCheckedContinuation { held.append($0) }
    }

    func releaseOne() {
        held.removeFirst().resume()
    }

    /// Lets every held request go, and every later one pass at once.
    func releaseAll() {
        isOpen = true
        for waiter in held { waiter.resume() }
        held = []
    }
}
