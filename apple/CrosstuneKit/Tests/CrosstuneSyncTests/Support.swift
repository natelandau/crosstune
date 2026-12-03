import CrosstuneAPI
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import OpenAPIRuntime
import Testing

@testable import CrosstuneSync

/// Puts a tune and its user tune in one transaction, as creating a tune does, so the outbox
/// holds one entry for each in that order.
@discardableResult
func createTune(_ store: CrosstuneStore, title: String, at time: Timestamp = noon) async throws -> Tune {
    let tune = Tune(createdAt: time, title: title)
    let userTune = UserTune(createdAt: time, tuneID: tune.id, status: "known")
    try await store.write { writer in
        try writer.put(tune, at: time)
        try writer.put(userTune, at: time)
    }
    return tune
}

/// Records a play as the player does: the row and its queued insert in one transaction.
@discardableResult
func recordPlay(_ store: CrosstuneStore, id: String = newID(), at time: Timestamp = noon) async throws -> PlayEvent {
    let play = PlayEvent(
        id: id, createdAt: time, context: "row", startedAt: time, listenedMs: 12_000, recordingID: "r1")
    try await store.write { writer in try writer.record(play) }
    return play
}

/// Records a scan view as the viewer does: the row and its queued insert in one transaction.
@discardableResult
func recordScanView(_ store: CrosstuneStore, id: String = newID(), at time: Timestamp = noon) async throws
    -> ScanView
{
    let view = ScanView(
        id: id, createdAt: time, tuneID: "t1", context: "list", listID: "list-1", startedAt: time, viewedMs: 4_000)
    try await store.write { writer in try writer.record(view) }
    return view
}

/// A play as the events endpoint sends it.
func serverPlay(id: String, serverSeq: Int64) -> JSONObject {
    [
        "id": .string(id),
        "server_seq": .integer(serverSeq),
        "created_at": .string(noon.iso),
        "context": .string("list"),
        "started_at": .string(noon.iso),
        "listened_ms": .integer(30_000),
        "recording_id": .null,
        "link_id": .string("link-1"),
        "list_id": .string("list-1"),
        "tune_id": .string("tune-1"),
    ]
}

func serverTune(id: String, title: String = "Server Tune", serverSeq: Int64) -> JSONObject {
    [
        "id": .string(id),
        "created_at": .string(noon.iso),
        "updated_at": .string(noon.iso),
        "deleted_at": .null,
        "server_seq": .integer(serverSeq),
        "owner_user_id": .string("server-user"),
        "title": .string(title),
        "modes": .array([]),
    ]
}

/// A deleted recording as a pull sends it.
func pulledRecordingDelete(id: String) -> PulledRow {
    PulledRow(
        table: .recordings,
        row: [
            "id": .string(id), "created_at": .string(noon.iso), "updated_at": .string(later(1_000).iso),
            "deleted_at": .string(later(1_000).iso), "server_seq": .integer(10), "source": .string("microphone"),
            "added_at": .string(noon.iso), "state": .string("ready"), "position": .integer(0),
            "isolate_effect": .string("mute"), "isolate_low_hz": .integer(300),
        ])
}

/// The row of ``storeEntitlement(_:source:expiresAt:serverSeq:freeRecordingLimit:)`` as a pull sends
/// it, with a live Premium grant from `source`.
func pulledEntitlement(source: String) -> PulledRow {
    PulledRow(
        table: .entitlements,
        row: [
            "id": .string("entitlement-1"), "created_at": .string(noon.iso), "updated_at": .string(later(1_000).iso),
            "deleted_at": .null, "server_seq": .integer(10), "premium_source": .string(source),
            "premium_expires_at": .null, "auto_renews": .bool(source != "comp"),
            "premium_quota_bytes": .integer(10_000),
        ])
}

/// One pulled page that holds `row` alone.
func pulledPage(_ row: PulledRow, nextSince: Int64 = 10) -> PullPage {
    PullPage(rows: [row], nextSince: nextSince, hasMore: false)
}

/// A server that answers from memory, recording every request.
@MainActor
final class FakeSyncAPI: SyncAPI {
    var pushes: [[Change]] = []
    var pulls: [Int64] = []
    var storageCalls = 0
    /// The country center the account call answers with.
    var countryCenter: Coordinate?
    /// Thrown by every call while set.
    var failure: (any Error)?
    /// Thrown by the storage call alone while set.
    var storageFailure: (any Error)?
    var pullQueue: [PullPage] = []
    var usage = StorageUsage(usedBytes: 10, quotaBytes: 1_000, maxFileBytes: 100)
    var respondToPush: @MainActor ([Change]) async throws -> [PushResult] = { changes in
        changes.map { PushResult(table: $0.table, id: $0.id, status: .applied, row: FakeSyncAPI.echo($0)) }
    }
    /// Called at the start of every push, pull, and storage call.
    var onRequest: @MainActor () -> Void = {}

    /// The push and events requests in the order they started and, for events, finished.
    var log: [String] = []

    func push(_ changes: [Change]) async throws -> [PushResult] {
        log.append("push")
        onRequest()
        if let failure { throw failure }
        pushes.append(changes)
        return try await respondToPush(changes)
    }

    /// Called in every pull, before it is answered.
    var onPull: @MainActor () async throws -> Void = {}

    func pull(since: Int64) async throws -> PullPage {
        onRequest()
        try await onPull()
        if let failure { throw failure }
        pulls.append(since)
        return pullQueue.isEmpty ? PullPage(rows: [], nextSince: since, hasMore: false) : pullQueue.removeFirst()
    }

    /// The `since` of every events request, in order.
    var eventPulls: [Int64] = []
    /// Each events request takes the next answer; an empty queue answers with no rows.
    var eventsQueue: [Result<EventsPage, any Error>] = []
    /// Called at the start of every events request, before it is answered.
    var onEvents: @MainActor () async -> Void = {}

    func events(since: Int64) async throws -> EventsPage {
        log.append("events-start")
        defer { log.append("events-end") }
        await onEvents()
        if let failure { throw failure }
        eventPulls.append(since)
        return try eventsQueue.isEmpty
            ? EventsPage(rows: [], nextSince: since, hasMore: false) : eventsQueue.removeFirst().get()
    }

    /// Every billing refresh, including those that failed.
    var billingRefreshes = 0

    func refreshBilling() async throws {
        billingRefreshes += 1
        if let failure { throw failure }
    }

    func account() async throws -> AccountSummary {
        onRequest()
        if let failure { throw failure }
        storageCalls += 1
        if let storageFailure { throw storageFailure }
        return AccountSummary(storage: usage, countryCenter: countryCenter)
    }

    func resolveLink(url: String) async throws -> ResolvedLink {
        if let failure { throw failure }
        return ResolvedLink(provider: "other", url: url, title: "Resolved")
    }

    /// One search request as the engine sent it.
    struct Search: Equatable {
        var q: String
        var providers: [String]
        var country: String
    }

    var searches: [Search] = []
    /// The groups every search answers with.
    var searchGroups: [SearchGroup] = []

    func searchRecordings(q: String, providers: [String], country: String) async throws -> SearchResponse {
        searches.append(Search(q: q, providers: providers, country: country))
        if let failure { throw failure }
        return SearchResponse(groups: searchGroups)
    }

    func reversePlace(lat: Double, lon: Double) async throws -> ReversedPlace? {
        if let failure { throw failure }
        return nil
    }

    // MARK: Transfers

    /// Every transfer request in order, as `slot r1`, `token-confirm r1 token-r1`, `url r1`, `get r1`,
    /// or `retry r1`.
    var transfers: [String] = []
    /// The size and type each slot request declared, by recording.
    var slotRequests: [String: (bytes: Int64, contentType: String)] = [:]
    /// What each PUT sent, by recording: the file's bytes and its type.
    var putBodies: [String: (data: Data, contentType: String)] = [:]
    /// Thrown by a transfer request, by its log entry (`slot r1`), while set.
    var transferFailures: [String: any Error] = [:]
    /// The bytes an audio GET writes.
    var objectData = Data("downloaded audio".utf8)
    /// The bytes a peaks GET writes.
    var peaksData = Data("downloaded peaks".utf8)
    /// The revision and start each recording's download is signed for, `rev1`/0 unless set.
    var downloadRevs: [String: (rev: String, startMs: Int64)] = [:]
    /// The revision each recording's peaks are signed for, `rev1` unless set.
    var peaksRevs: [String: String] = [:]
    /// Called with each transfer request's log entry before it is answered.
    var onTransfer: @MainActor (String) async -> Void = { _ in }

    private func transfer(_ entry: String) async throws {
        await onTransfer(entry)
        transfers.append(entry)
        if let failure = transferFailures[entry] { throw failure }
    }

    private static func recordingID(in url: URL) -> String { url.lastPathComponent }

    func requestUploadSlot(recordingID: String, bytes: Int64, contentType: String) async throws -> UploadSlot {
        slotRequests[recordingID] = (bytes, contentType)
        try await transfer("slot \(recordingID)")
        return UploadSlot(
            url: URL(string: "https://bucket.test/put/\(recordingID)")!, confirmToken: "token-\(recordingID)",
            expiresAt: Timestamp(Date().addingTimeInterval(3600)))
    }

    func confirmUpload(recordingID: String, token: String) async throws {
        try await transfer("token-confirm \(recordingID) \(token)")
    }

    func downloadURL(recordingID: String) async throws -> DownloadURL {
        try await transfer("url \(recordingID)")
        let signed = downloadRevs[recordingID] ?? (rev: "rev1", startMs: 0)
        return DownloadURL(
            url: URL(string: "https://bucket.test/get/\(recordingID)")!, playbackRev: signed.rev,
            playbackStartMs: signed.startMs)
    }

    func peaksURL(recordingID: String) async throws -> PeaksURL {
        try await transfer("peaks-url \(recordingID)")
        return PeaksURL(
            url: URL(string: "https://bucket.test/peaks/\(recordingID)")!,
            peaksRev: peaksRevs[recordingID] ?? "rev1")
    }

    func retryRecording(recordingID: String) async throws {
        try await transfer("retry \(recordingID)")
    }

    /// The size each scan slot request declared, by scan.
    var scanSlotBytes: [String: Int64] = [:]

    func scanUploadSlot(scanID: String, bytes: Int64) async throws -> SignedURL {
        scanSlotBytes[scanID] = bytes
        try await transfer("scan-slot \(scanID)")
        return SignedURL(url: URL(string: "https://bucket.test/put/\(scanID)")!)
    }

    func scanUploaded(scanID: String) async throws {
        try await transfer("scan-confirm \(scanID)")
    }

    func scanDownload(scanID: String) async throws -> SignedURL {
        try await transfer("scan-url \(scanID)")
        return SignedURL(url: URL(string: "https://bucket.test/get/\(scanID)")!)
    }

    func putObject(_ url: URL, file: URL, contentType: String) async throws {
        let id = Self.recordingID(in: url)
        try await transfer("put \(id)")
        putBodies[id] = (try Data(contentsOf: file), contentType)
    }

    func getObject(_ url: URL, to destination: URL) async throws {
        let isPeaks = url.path().hasPrefix("/peaks/")
        try await transfer(isPeaks ? "peaks-get \(Self.recordingID(in: url))" : "get \(Self.recordingID(in: url))")
        try (isPeaks ? peaksData : objectData).write(to: destination)
    }

    /// The result of a change the server stored. A recording's row carries the state the server sets.
    static func applied(_ change: Change) -> PushResult {
        var row = echo(change)
        if change.table == .recordings { row?["state"] = .string("pending_upload") }
        return PushResult(table: change.table, id: change.id, status: .applied, row: row)
    }

    /// The result of a recording or scan the server refuses for the account's plan.
    static func refusedForPlan(_ change: Change) -> PushResult {
        PushResult(table: change.table, id: change.id, status: .invalid, reason: premiumRequiredReason)
    }

    /// The row the server stores for an upsert, as push returns it.
    static func echo(_ change: Change) -> JSONObject? {
        guard change.op == .upsert, var row = change.data else { return nil }
        row["id"] = .string(change.id)
        row["updated_at"] = .string(change.updatedAt.iso)
        row["deleted_at"] = .null
        row["server_seq"] = .integer(1)
        return row
    }
}

/// A sleeper the test releases by hand, recording every delay asked for.
@MainActor
final class ManualSleeper {
    private(set) var requested: [Duration] = []
    private var waiting: [(id: Int, duration: Duration, continuation: CheckedContinuation<Void, any Error>)] = []
    private var nextID = 0

    var pendingCount: Int { waiting.count }
    /// The delays still being waited out, oldest first.
    var pendingDurations: [Duration] { waiting.map(\.duration) }

    nonisolated var sleep: Sleeper {
        { [self] duration in try await wait(duration) }
    }

    /// Ends the oldest pending wait.
    func fire() {
        guard !waiting.isEmpty else { return }
        waiting.removeFirst().continuation.resume()
    }

    /// Ends the oldest pending wait for `duration`.
    func fire(_ duration: Duration) {
        guard let index = waiting.firstIndex(where: { $0.duration == duration }) else { return }
        waiting.remove(at: index).continuation.resume()
    }

    private func wait(_ duration: Duration) async throws {
        let id = nextID
        nextID += 1
        requested.append(duration)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting.append((id, duration, continuation))
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    private func cancel(_ id: Int) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}

/// A flag a test flips while the engine holds a closure reading it.
@MainActor
final class Toggle {
    var isOn: Bool

    init(_ isOn: Bool) {
        self.isOn = isOn
    }
}

/// A clock a test moves by hand.
@MainActor
final class TestClock {
    var now: Date

    init(_ now: Date) {
        self.now = now
    }
}

/// Counts calls from a closure the engine holds.
@MainActor
final class Counter {
    var count = 0
}

struct FixedTokens: TokenProvider {
    let value: String?

    func token(refresh: Bool) async throws -> String? { value }
}

/// A live API whose generated client sends every request through `transport`, signed in with
/// `token`.
func liveSyncAPI(
    _ transport: some ClientTransport, token: String? = sessionToken("user_a"), session: URLSession = .shared,
    storageOrigin: URL? = nil, tokenTransport: (any ClientTransport)? = nil
) -> LiveSyncAPI {
    LiveSyncAPI(
        client: Client(
            serverURL: URL(string: "https://api.example.test")!,
            configuration: .crosstune,
            transport: transport,
            middlewares: [AuthMiddleware(userID: "user_a", tokens: FixedTokens(value: token), clientVersion: "test")]
        ),
        tokenClient: .tokenConfirm(
            origin: URL(string: "https://api.example.test")!, transport: tokenTransport ?? transport),
        session: session, storageOrigin: storageOrigin)
}

/// An upload transport that records every task it is asked to start and finishes them only when
/// the test calls ``finish(_:)``.
@MainActor
final class FakeUploadTransport: RecordingUploadTransport {
    struct Put: Hashable {
        let tag: UploadTaskTag
        let file: URL
        let contentType: String
    }

    struct Confirm: Hashable {
        let tag: UploadTaskTag
        let token: String
    }

    private let router = UploadEventRouter()
    private(set) var puts: [Put] = []
    private(set) var confirms: [Confirm] = []
    /// The tags of the tasks still running, as the session would list them.
    var running: [UploadTaskTag] = []
    /// The recording of every task started while another task of the same recording was still
    /// running, which uploads one file twice at once.
    private(set) var overlappingStarts: [String] = []

    /// The recording of every PUT started, in order.
    var startedPuts: [String] { puts.map(\.tag.recordingID) }
    /// The recording of every confirm started, in order.
    var startedConfirms: [String] { confirms.map(\.tag.recordingID) }

    func startPut(_ tag: UploadTaskTag, file: URL, contentType: String) {
        puts.append(Put(tag: tag, file: file, contentType: contentType))
        start(tag)
    }

    func startConfirm(_ tag: UploadTaskTag, token: String) {
        confirms.append(Confirm(tag: tag, token: token))
        start(tag)
    }

    private func start(_ tag: UploadTaskTag) {
        if running.contains(where: { $0.userID == tag.userID && $0.recordingID == tag.recordingID }) {
            overlappingStarts.append(tag.recordingID)
        }
        running.append(tag)
    }

    func runningRecordingIDs(userID: String) async -> Set<String> {
        Set(running.filter { $0.userID == userID }.map(\.recordingID))
            .union(router.unhandledRecordingIDs(userID: userID))
    }

    func cancel(recordingIDs: Set<String>, userID: String) async {
        running.removeAll { $0.userID == userID && recordingIDs.contains($0.recordingID) }
    }

    func cancelAll(userID: String) async {
        running.removeAll { $0.userID == userID }
    }

    func cancelAll(exceptUserIDs userIDs: Set<String>) async {
        running.removeAll { !userIDs.contains($0.userID) }
    }

    func attach(
        userID: String, handler: @escaping @MainActor (UploadEvent) async -> Void
    ) -> UploadHandlerAttachment {
        router.attach(userID: userID, handler: handler)
    }

    func detach(_ attachment: UploadHandlerAttachment) {
        router.detach(attachment)
    }

    /// Finish the running task with `tag`, routed as the session routes it, and wait until it is
    /// handled when a handler is attached.
    func finish(_ tag: UploadTaskTag, _ outcome: StepOutcome) async {
        if let index = running.firstIndex(of: tag) { running.remove(at: index) }
        await router.deliver(UploadEvent(tag: tag, outcome: outcome))
    }

    /// Wait until every event that has a handler is handled, as after a handler attaches.
    func waitForHandledEvents() async {
        await router.waitForHandledEvents()
    }
}

/// A hand-off to `FakeSyncAPI`'s signed URL and token for `id`, its slot good for an hour from
/// now unless `expiresAt` says otherwise.
func liveHandoff(
    _ id: String, expiresAt: Timestamp = Timestamp(Date().addingTimeInterval(3600)), attempts: Int = 0,
    refused: Bool = false, refusedStatus: Int? = nil, putLanded: Bool = false,
    lastFailure: UploadHandoff.AttemptFailure? = nil
) -> UploadHandoff {
    UploadHandoff(
        url: URL(string: "https://bucket.test/put/\(id)")!, confirmToken: "token-\(id)", contentType: "audio/mp4",
        expiresAt: expiresAt, attempts: attempts, refused: refused, refusedStatus: refusedStatus,
        putLanded: putLanded, lastFailure: lastFailure)
}

/// A recording the server has, its audio in the audio folder and its file row uploading under
/// `handoff`, with nothing queued.
func insertHandedOffFile(
    _ store: CrosstuneStore, _ id: String, handoff: UploadHandoff, uploadAttempts: Int = 0,
    nextAttemptAt: Timestamp? = nil, error: String? = nil
) async throws {
    let name = "\(id).m4a"
    try Data("handed off audio".utf8).write(to: store.audioFolder.appending(path: name))
    try await store.write { writer in
        try RecordingFile(
            id: id, localState: .uploading, fileName: name, contentType: "audio/mp4", bytes: 16,
            localDurationMs: 4_000, error: error, uploadAttempts: uploadAttempts, nextAttemptAt: nextAttemptAt,
            handoff: handoff
        ).insert(writer.db)
        try writer.put(
            Recording(
                id: id, createdAt: noon, serverSeq: 1, tuneID: nil, source: "microphone", addedAt: noon,
                state: "pending_upload"))
        try OutboxEntry.deleteAll(writer.db)
    }
}
