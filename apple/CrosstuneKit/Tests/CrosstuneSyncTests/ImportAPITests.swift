import CrosstuneAPI
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing

@testable import CrosstuneSync

/// An answer of the fake API: a status with a body, or an error in place of an answer.
private struct Answer: Sendable {
    var status = 200
    var body = "{}"
    var retryAfter: String?
    var error: (any Error & Sendable)?
    /// Comes in place of the body, once the status is there.
    var bodyError: URLError?

    static func problem(_ status: Int, _ members: String = "", retryAfter: String? = nil) -> Answer {
        let body = #"{"title": "x", "status": \#(status), "detail": "x"\#(members.isEmpty ? "" : ", \(members)")}"#
        return Answer(status: status, body: body, retryAfter: retryAfter)
    }

    static func readFailure(_ status: Int, _ failure: String) -> Answer {
        problem(status, #""read_failure": "\#(failure)""#)
    }

    static func limit(_ limit: String, retryAfter: String? = "7") -> Answer {
        problem(429, #""limit": "\#(limit)""#, retryAfter: retryAfter)
    }

    static func allowance(used: Int = 0, limit: Int? = 3, pages: Int = 0, perMonth: Int? = 100) -> Answer {
        Answer(body: allowanceJSON(used: used, limit: limit, pages: pages, perMonth: perMonth))
    }

    static func read(tunes: String = "", used: Int = 0, limit: Int? = 3, perMonth: Int? = 100) -> Answer {
        let allowance = allowanceJSON(used: used, limit: limit, pages: 0, perMonth: perMonth)
        return Answer(body: #"{"tunes": [\#(tunes)], "allowance": \#(allowance)}"#)
    }

    private static func allowanceJSON(used: Int, limit: Int?, pages: Int, perMonth: Int?) -> String {
        """
        {"used": \(used), "limit": \(limit.map(String.init) ?? "null"), "photo_pages_this_month": \(pages),
        "photo_pages_per_month": \(perMonth.map(String.init) ?? "null"), "month_resets_on": "2027-01-01"}
        """
    }
}

/// Answers GET with the allowance, and every other request with the next answer. A request with
/// no answer left gets a 500.
private final class FakeImportServer: ClientTransport {
    private struct State {
        var answers: [Answer]
        var sent: [(request: HTTPRequest, body: JSONValue)] = []
        var whileAnswering: (@Sendable () async -> Void)?
        var whileGivingAllowance: (@Sendable () async -> Void)?
    }

    private let state: Mutex<State>
    private let allowance: Answer

    init(allowance: Answer = .allowance(), _ answers: Answer...) {
        self.allowance = allowance
        state = Mutex(State(answers: answers))
    }

    /// Every request except the ones for the allowance.
    var sent: [(request: HTTPRequest, body: JSONValue)] { state.withLock { $0.sent } }

    /// Runs `work` one time, while the next request waits for its answer.
    func whileAnswering(_ work: @escaping @Sendable () async -> Void) {
        state.withLock { $0.whileAnswering = work }
    }

    /// Runs `work` while each request for the allowance waits for its answer.
    func whileGivingAllowance(_ work: @escaping @Sendable () async -> Void) {
        state.withLock { $0.whileGivingAllowance = work }
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard let body else {
            await state.withLock(\.whileGivingAllowance)?()
            return try respond(allowance)
        }
        let json = try await JSONDecoder().decode(JSONValue.self, from: Data(collecting: body, upTo: 1_000_000))
        let (answer, work) = state.withLock { state in
            state.sent.append((request, json))
            defer { state.whileAnswering = nil }
            return (state.answers.isEmpty ? .problem(500) : state.answers.removeFirst(), state.whileAnswering)
        }
        await work?()
        return try respond(answer)
    }

    private func respond(_ answer: Answer) throws -> (HTTPResponse, HTTPBody?) {
        if let error = answer.error { throw error }
        var response = HTTPResponse(status: .init(code: answer.status))
        response.headerFields[.contentType] = answer.status == 200 ? "application/json" : "application/problem+json"
        response.headerFields[.retryAfter] = answer.retryAfter
        if let error = answer.bodyError {
            let lost = AsyncThrowingStream<ArraySlice<UInt8>, any Error> { $0.finish(throwing: error) }
            return (response, HTTPBody(lost, length: .unknown))
        }
        return (response, HTTPBody(answer.body))
    }
}

/// Keeps the waits it is asked for, and returns at once.
private final class RecordedSleep: Sendable {
    private let state = Mutex<[Duration]>([])
    private let whileWaiting = Mutex<(@Sendable () -> Void)?>(nil)
    var waits: [Duration] { state.withLock { $0 } }
    /// Runs `work` during each wait.
    func whileWaiting(_ work: @escaping @Sendable () -> Void) { whileWaiting.withLock { $0 = work } }
    func sleep(_ duration: Duration) async throws {
        state.withLock { $0.append(duration) }
        whileWaiting.withLock { $0 }?()
    }
}

private struct OneUserTokens: TokenProvider {
    var whileFetching: @Sendable () -> Void = {}

    func token(refresh: Bool) async throws -> String? {
        whileFetching()
        return sessionToken("user_a")
    }
}

/// The stored answer about AI, which the person can change at any time.
private final class StoredAnswer: Sendable {
    private let isYes = Mutex(true)
    func set(_ isYes: Bool) { self.isYes.withLock { $0 = isYes } }
    func isAllowed() async -> Bool { isYes.withLock { $0 } }
}

extension ImportService {
    fileprivate func readPhoto(_ jpeg: Data, page: Int) async throws -> ReadResult {
        try await readPhoto(jpeg, page: page, isAllowed: { true })
    }

    fileprivate func readText(_ text: String) async throws -> ReadResult {
        try await readText(text, isAllowed: { true })
    }
}

private let photo = Data([0xFF, 0xD8, 0xFF])
private let link = "https://tidal.com/playlist/0a1b2c3d-4e5f-6789-abcd-ef0123456789"

@Suite(.timeLimit(.minutes(1))) struct ImportAPITests {
    private let suite = TemporaryDefaults("import-api")
    private let sleep = RecordedSleep()

    private func deviceReads(now: @escaping @Sendable () -> Date = { Date() }) -> DeviceReadCount {
        DeviceReadCount(defaults: suite.defaults, now: now)
    }

    private func withoutAccount(
        _ server: FakeImportServer, reads: DeviceReadCount? = nil, isPremium: Bool = false, isOffline: Bool = false
    ) -> PublicImportAPI {
        let client = Client.crosstunePublic(
            origin: URL(string: "https://api.example.test")!, clientVersion: "9.9", sendsOnce: true, transport: server)
        return PublicImportAPI(
            client: client, readClient: client, installID: { "6F1D3C52-9B0A-4E55-8E8B-1A2B3C4D5E6F" },
            deviceReads: reads ?? deviceReads(), isPremium: { isPremium }, isOffline: { isOffline },
            sleep: sleep.sleep)
    }

    private func withAccount(
        _ server: FakeImportServer, reads: DeviceReadCount? = nil, tokens: OneUserTokens = OneUserTokens()
    ) -> AccountImportAPI {
        let client = Client.crosstune(
            origin: URL(string: "https://api.example.test")!, userID: "user_a", tokens: tokens,
            clientVersion: "9.9", onUnauthorized: {}, onAccountDeleted: {}, sendsOnce: true, transport: server)
        return AccountImportAPI(
            client: client, readClient: client, userID: "user_a", deviceReads: reads ?? deviceReads(),
            isOffline: { false }, sleep: sleep.sleep)
    }

    // MARK: The count on the device

    @Test func withoutAnAccountAReadPastTheFreeLimitIsNotSent() async throws {
        let server = FakeImportServer(.read(), .read(), .read(), .read())
        let service = withoutAccount(server)

        _ = try await service.readPhoto(photo, page: 1)
        _ = try await service.readText("Cluck Old Hen")
        let last = try await service.readPhoto(photo, page: 2)

        #expect(last.allowance.used == 3)
        await #expect(throws: ImportFailure.freeLimit) { try await service.readPhoto(photo, page: 3) }
        #expect(server.sent.count == 3)
        // The count outlasts the service, as it outlasts a launch
        #expect(try await withoutAccount(server).allowance().used == 3)
    }

    @Test(arguments: [
        (Answer.read(), 1),
        (.readFailure(502, "refused"), 1),
        (.readFailure(502, "unreadable"), 1),
        (Answer(body: "not JSON"), 1),
        (.readFailure(502, "unavailable"), 0),
        (.readFailure(504, "timed_out"), 0),
        (.readFailure(503, "not_configured"), 0),
        (.problem(500), 0),
        (.limit("day"), 0),
        (Answer(error: URLError(.networkConnectionLost)), 0),
    ])
    private func countsAReadThatTheAIAnswered(answer: Answer, used: Int) async {
        let reads = deviceReads()

        _ = try? await withoutAccount(FakeImportServer(answer), reads: reads).readPhoto(photo, page: 1)

        #expect(reads.used == used)
    }

    @Test func withOneFreeReadLeftOneOfTwoReadsAtOnceIsSent() async throws {
        let server = FakeImportServer(allowance: .allowance(limit: 1), .read(limit: 1), .read(limit: 1))
        let service = withoutAccount(server)
        server.whileAnswering {
            await #expect(throws: ImportFailure.freeLimit) { try await service.readText("Cluck Old Hen") }
        }

        _ = try await service.readPhoto(photo, page: 1)

        #expect(server.sent.count == 1)
    }

    /// The API counts a read as it starts, and the allowance of the device means the same. What is
    /// stored, and sent to an account, holds only the reads that ended.
    @Test(arguments: [false, true])
    func theAllowanceCountsAReadUnderWay(isPremium: Bool) async throws {
        let reads = deviceReads()
        let server = FakeImportServer(.readFailure(504, "timed_out"))
        let service = withoutAccount(server, reads: reads, isPremium: isPremium)
        server.whileAnswering {
            let allowance = try? await service.allowance()
            #expect(allowance?.used == (isPremium ? 0 : 1))
            #expect(allowance?.photoPagesThisMonth == 1)
            #expect(reads.used == 0)
            #expect(reads.unsentReads(for: "user_a") == nil)
        }

        await #expect(throws: ImportFailure.timedOut) { try await service.readPhoto(photo, page: 1) }
        let after = try await service.allowance()
        #expect(after.used == 0)
        #expect(after.photoPagesThisMonth == 0)
    }

    @Test func aReadWithNoLimitsToCheckIsNotSent() async {
        let server = FakeImportServer(allowance: .problem(500), .read())

        await #expect(throws: ImportFailure.other) {
            try await withoutAccount(server).readPhoto(photo, page: 1)
        }
        #expect(server.sent.isEmpty)
    }

    @Test func premiumWithoutAnAccountHasOnlyAMonthlyPhotoLimit() async throws {
        let today = Mutex(try Date("2026-12-31T23:59:00Z", strategy: .iso8601))
        let reads = deviceReads(now: { today.withLock { $0 } })
        let server = FakeImportServer(
            allowance: .allowance(limit: 0, perMonth: 1), .read(limit: 0, perMonth: 1), .read(limit: 0, perMonth: 1),
            .read(limit: 0, perMonth: 1))
        let service = withoutAccount(server, reads: reads, isPremium: true)

        let first = try await service.readPhoto(photo, page: 1)
        #expect(first.allowance.limit == nil)
        #expect(first.allowance.photoPagesThisMonth == 1)
        await #expect(throws: ImportFailure.monthlyLimit) { try await service.readPhoto(photo, page: 2) }
        _ = try await service.readText("Cluck Old Hen")

        try today.withLock { $0 = try Date("2027-01-01T00:00:00Z", strategy: .iso8601) }
        _ = try await service.readPhoto(photo, page: 2)
        #expect(server.sent.count == 3)
        #expect(reads.used == 0)
    }

    @Test func aPageThatEndsInTheNextMonthKeepsTheCountOfThatMonth() async throws {
        let today = Mutex(try Date("2026-12-31T23:59:00Z", strategy: .iso8601))
        let reads = deviceReads(now: { today.withLock { $0 } })
        let server = FakeImportServer(.read(), .read())
        let service = withoutAccount(server, reads: reads, isPremium: true)
        let newYear = try Date("2027-01-01T00:00:00Z", strategy: .iso8601)
        server.whileAnswering {
            today.withLock { $0 = newYear }
            await #expect(throws: Never.self) { try await service.readPhoto(photo, page: 2) }
        }

        _ = try await service.readPhoto(photo, page: 1)

        #expect(try await service.allowance().photoPagesThisMonth == 1)
    }

    // MARK: Sending the count to the account

    @Test func signInSendsTheDeviceCountOnce() async throws {
        let reads = deviceReads()
        _ = try await withoutAccount(FakeImportServer(.read()), reads: reads).readPhoto(photo, page: 1)
        let server = FakeImportServer(.problem(500), .allowance(used: 1), .read(used: 2))
        let service = withAccount(server, reads: reads)

        await #expect(throws: ImportFailure.other) { try await service.sendDeviceReads() }
        async let first: Void = service.sendDeviceReads()
        async let second: Void = service.sendDeviceReads()
        _ = try await (first, second)
        _ = try await service.readPhoto(photo, page: 1)
        try await withAccount(server, reads: reads).sendDeviceReads()

        #expect(server.sent.map(\.request.method) == [.put, .put, .post])
        #expect(server.sent.first?.body == .object(["used": .integer(1)]))
    }

    @Test func theReadsOfAnAccountStayUsedAfterSignOut() async throws {
        let reads = deviceReads()
        let account = FakeImportServer(.read(used: 3))
        _ = try await withAccount(account, reads: reads).readPhoto(photo, page: 1)
        let server = FakeImportServer(.read())

        await #expect(throws: ImportFailure.freeLimit) {
            try await withoutAccount(server, reads: reads).readPhoto(photo, page: 1)
        }
        #expect(server.sent.isEmpty)
    }

    /// The API counts a read as it starts, and takes it back when the AI gives no answer.
    @Test func anotherReadUnderWayDoesNotCountUntilItEnds() async throws {
        let reads = deviceReads()
        reads.accountHas(1, userID: "user_a")
        let server = FakeImportServer(
            allowance: .allowance(used: 2), .readFailure(504, "timed_out"), .read(used: 3), .read(used: 3))
        let service = withAccount(server, reads: reads)
        server.whileAnswering {
            await #expect(throws: Never.self) { try await service.readPhoto(photo, page: 2) }
        }

        await #expect(throws: ImportFailure.timedOut) { try await service.readPhoto(photo, page: 1) }
        _ = try await service.allowance()
        #expect(reads.used == 2)
        _ = try await service.readPhoto(photo, page: 1)

        #expect(server.sent.map(\.request.method) == [.post, .post, .post])
        #expect(reads.used == 3)

        // After sign-out, the next read on the device is one the account does not have
        let signedOut = FakeImportServer(allowance: .allowance(limit: 5), .read(limit: 5))
        _ = try await withoutAccount(signedOut, reads: reads).readPhoto(photo, page: 1)
        #expect(reads.unsentReads(for: "user_a") == 4)
    }

    @Test func anAllowanceLoadedDuringAReadDoesNotCountIt() async {
        let reads = deviceReads()
        reads.accountHas(1, userID: "user_a")
        let server = FakeImportServer(allowance: .allowance(used: 2), .readFailure(504, "timed_out"))
        let service = withAccount(server, reads: reads)
        server.whileAnswering { await #expect(throws: Never.self) { try await service.allowance() } }

        await #expect(throws: ImportFailure.timedOut) { try await service.readPhoto(photo, page: 1) }

        #expect(reads.used == 1)
    }

    @Test(arguments: [
        (Answer.readFailure(502, "refused"), ImportFailure.refused),
        (.readFailure(502, "unreadable"), .unreadable),
        (.limit("free"), .freeLimit),
        (Answer(body: "not JSON"), .unreadable),
    ])
    private func aFailedReadThatTheAccountCountsStaysUsedAfterSignOut(answer: Answer, failure: ImportFailure) async {
        let reads = deviceReads()
        let server = FakeImportServer(allowance: .allowance(used: 3), answer)

        await #expect(throws: failure) { try await withAccount(server, reads: reads).readPhoto(photo, page: 1) }

        #expect(reads.used == 3)
    }

    @Test func aCancelledReadDoesNotWaitForTheDeviceCount() async {
        let reads = deviceReads()
        _ = try? await withoutAccount(FakeImportServer(.read()), reads: reads).readPhoto(photo, page: 1)
        let server = FakeImportServer(.problem(500))
        let service = withAccount(server, reads: reads)
        let (sending, started) = AsyncStream<Void>.makeStream()
        let hasEnded = Mutex(false)
        server.whileAnswering {
            started.finish()
            await #expect(throws: Never.self) { try await eventually { hasEnded.withLock { $0 } } }
        }

        let read = Task {
            defer { hasEnded.withLock { $0 = true } }
            return try await service.readPhoto(photo, page: 1)
        }
        for await _ in sending {}
        read.cancel()

        await #expect(throws: CancellationError.self) { try await read.value }
    }

    // MARK: Failures

    @Test(arguments: [
        (Answer.readFailure(502, "refused"), ImportFailure.refused),
        (.readFailure(504, "timed_out"), .timedOut),
        (.readFailure(503, "not_configured"), .notConfigured),
        (.readFailure(502, "unreadable"), .unreadable),
        (Answer(body: "not JSON"), .unreadable),
        (.readFailure(502, "a_new_failure"), .other),
        (.problem(503), .other),
        (.problem(426), .offline),
        (.limit("free"), .freeLimit),
        (.limit("day"), .dailyLimit),
        (.limit("month"), .monthlyLimit),
        (.limit("a_new_limit"), .other),
        (.problem(429, retryAfter: "1"), .other),
        (Answer(status: 502, body: "<html>"), .other),
        (Answer(status: 413), .other),
        (Answer(error: URLError(.timedOut)), .noResponse(isTimeout: true)),
        (Answer(error: URLError(.notConnectedToInternet)), .offline),
        (Answer(error: URLError(.cannotConnectToHost)), .noResponse(isTimeout: false)),
        (Answer(error: URLError(.networkConnectionLost)), .noResponse(isTimeout: false)),
        (Answer(status: 502, bodyError: URLError(.networkConnectionLost)), .other),
        (Answer(status: 504, bodyError: URLError(.timedOut)), .timedOut),
        (Answer(bodyError: URLError(.networkConnectionLost)), .unreadable),
    ])
    private func aFailedReadSaysWhyAndIsNotSentAgain(answer: Answer, failure: ImportFailure) async {
        let (accountServer, publicServer) = (FakeImportServer(answer, .read()), FakeImportServer(answer, .read()))

        await #expect(throws: failure) { try await withAccount(accountServer).readPhoto(photo, page: 1) }
        await #expect(throws: failure) { try await withoutAccount(publicServer).readPhoto(photo, page: 1) }

        #expect(accountServer.sent.count == 1)
        #expect(publicServer.sent.count == 1)
        #expect(sleep.waits.isEmpty)
    }

    @Test(arguments: [
        (Answer.problem(404), ImportFailure.privatePlaylist),
        (.problem(503), .notConfigured),
        (.problem(502), .other),
        (.problem(504), .timedOut),
    ])
    private func aFailedPlaylistSaysWhyAndIsNotSentAgain(answer: Answer, failure: ImportFailure) async {
        let (accountServer, publicServer) = (FakeImportServer(answer, answer), FakeImportServer(answer, answer))

        await #expect(throws: failure) { try await withAccount(accountServer).playlist(link, position: nil) }
        await #expect(throws: failure) { try await withoutAccount(publicServer).playlist(link, position: nil) }

        #expect(accountServer.sent.count == 1)
        #expect(publicServer.sent.count == 1)
        #expect(sleep.waits.isEmpty)
    }

    @Test func offlineSendsNothing() async {
        let server = FakeImportServer(.read())

        await #expect(throws: ImportFailure.offline) {
            try await withoutAccount(server, isOffline: true).readText("Cluck Old Hen")
        }
        #expect(server.sent.isEmpty)
    }

    @Test func aCancelledReadIsNoFailureAndDoesNotCount() async {
        let reads = deviceReads()
        let server = FakeImportServer(Answer(error: URLError(.cancelled)))
        let service = withoutAccount(server, reads: reads)
        server.whileAnswering { withUnsafeCurrentTask { $0?.cancel() } }

        let read = Task { try await service.readPhoto(photo, page: 1) }

        await #expect(throws: CancellationError.self) { try await read.value }
        #expect(reads.used == 0)
    }

    // MARK: The person's answer about AI

    enum Sent: CaseIterable { case photo, text }

    private func read(_ sent: Sent, with service: any ImportService, _ answer: StoredAnswer) async throws {
        switch sent {
        case .photo: _ = try await service.readPhoto(photo, page: 1, isAllowed: answer.isAllowed)
        case .text: _ = try await service.readText("Cluck Old Hen", isAllowed: answer.isAllowed)
        }
    }

    /// A busy answer uses no read, and neither does the send that then does not happen.
    @Test(arguments: Sent.allCases, [false, true])
    func nothingIsSentAgainOnceAIIsTurnedOffDuringTheWait(sent: Sent, hasAccount: Bool) async throws {
        let reads = deviceReads()
        let answer = StoredAnswer()
        let server = FakeImportServer(allowance: .allowance(limit: 1), .limit("wait"), .read(used: 1, limit: 1))
        let service: any ImportService =
            hasAccount ? withAccount(server, reads: reads) : withoutAccount(server, reads: reads)
        sleep.whileWaiting { answer.set(false) }

        await #expect(throws: ImportFailure.notAllowed) { try await read(sent, with: service, answer) }
        #expect(server.sent.count == 1)
        #expect(reads.used == 0)

        // The one free read is still there.
        answer.set(true)
        try await read(sent, with: service, answer)
        #expect(server.sent.count == 2)
        #expect(reads.used == 1)
    }

    /// The requests that a read can wait for before it goes out.
    enum EarlierRequest: CaseIterable { case deviceCount, sessionToken, limits }

    @Test(arguments: EarlierRequest.allCases)
    func nothingIsSentOnceAIIsTurnedOffDuringAnEarlierRequest(earlier: EarlierRequest) async throws {
        let reads = deviceReads()
        let answer = StoredAnswer()
        let service: any ImportService
        let server: FakeImportServer
        switch earlier {
        case .deviceCount:
            _ = try await withoutAccount(FakeImportServer(.read()), reads: reads).readPhoto(photo, page: 1)
            server = FakeImportServer(.allowance(used: 1), .read())
            server.whileAnswering { answer.set(false) }
            service = withAccount(server, reads: reads)
        case .sessionToken:
            server = FakeImportServer(.read())
            service = withAccount(server, reads: reads, tokens: OneUserTokens { answer.set(false) })
        case .limits:
            server = FakeImportServer(.read())
            server.whileGivingAllowance { answer.set(false) }
            service = withoutAccount(server, reads: reads)
        }

        await #expect(throws: ImportFailure.notAllowed) { try await read(.photo, with: service, answer) }

        #expect(server.sent.contains { $0.request.method == .post } == false)
    }

    // MARK: Waiting

    @Test func waitsAsLongAsTheAPISaysAndSendsAgain() async throws {
        let server = FakeImportServer(.limit("wait", retryAfter: "7"), .limit("wait", retryAfter: nil), .read())

        _ = try await withAccount(server).readPhoto(photo, page: 1)

        #expect(sleep.waits == [.seconds(7), .seconds(SyncEngine.defaultRetryAfterSeconds)])
        #expect(server.sent.count == 3)
    }

    @Test(arguments: [false, true])
    func stopsWaitingAfterAFewTries(hasAccount: Bool) async {
        let busy = Answer.limit("wait")
        let server = FakeImportServer(busy, busy, busy, busy, busy, busy, busy, busy)
        let service: any ImportService = hasAccount ? withAccount(server) : withoutAccount(server)

        await #expect(throws: ImportFailure.other) { try await service.playlist(link, position: nil) }

        #expect(server.sent.count == sleep.waits.count + 1)
        #expect((1..<7).contains(sleep.waits.count))
    }

    /// A busy music service can ask for many minutes.
    @Test func aLongWaitEndsTheRequestAtOnce() async {
        let server = FakeImportServer(.limit("wait", retryAfter: "60"), .limit("wait", retryAfter: "61"), .read())

        await #expect(throws: ImportFailure.other) { try await withAccount(server).playlist(link, position: nil) }

        #expect(sleep.waits == [.seconds(60)])
        #expect(server.sent.count == 2)
    }

    // MARK: What the API found

    @Test func aPhotoGivesTunesOnItsPageAndKeepsValuesItDoesNotKnow() async throws {
        let tune = """
            {"title": "Cluck Old Hen", "key": "A", "modes": ["modal", "phrygian"], "tuning": "AEAE",
            "status": "retired", "genre": "Old-time", "tune_type": "Reel", "learned_from_names": ["Ann"],
            "performer": null, "url": null, "hard_to_read": true,
            "position": {"left": 0.1, "top": 0.2, "right": 0.3, "bottom": 0.4}, "not_imported": ["Key H"]}
            """
        let server = FakeImportServer(.read(tunes: tune))

        let result = try await withoutAccount(server).readPhoto(photo, page: 2)

        #expect(
            result.tunes == [
                FoundTune(
                    title: "Cluck Old Hen", key: "A", modes: ["modal"], looseTuning: "AEAE", genre: "Old-time",
                    tuneType: "Reel", learnedFromNames: ["Ann"], hardToRead: true, page: 2,
                    position: PagePosition(left: 0.1, top: 0.2, right: 0.3, bottom: 0.4),
                    notImported: ["Key H", "Mode phrygian", "Status retired"])
            ])
        let sent = try #require(server.sent.first)
        #expect(sent.body == .object(["image_base64": .string(photo.base64EncodedString())]))
        #expect(sent.request.headerFields[HTTPField.Name("X-Install-ID")!] == "6F1D3C52-9B0A-4E55-8E8B-1A2B3C4D5E6F")
    }

    /// A tuning is read as a cell of a table is, so a sign that stands for no value gives none. The
    /// title stays as the AI gave it.
    @Test(arguments: [("?", nil), ("-", nil), (" ", nil), (" **AEAE** ", "AEAE"), ("GDGD", "GDGD")])
    func aTuningOfOnlySignsIsNoTuning(written: String, tuning: String?) async throws {
        let tune = """
            {"title": "**Untitled** ?", "key": null, "modes": [], "tuning": "\(written)", "status": null,
            "genre": null, "tune_type": null, "learned_from_names": [], "performer": null, "url": null,
            "hard_to_read": false, "position": null, "not_imported": []}
            """

        let result = try await withoutAccount(FakeImportServer(.read(tunes: tune))).readPhoto(photo, page: 1)

        let found = try #require(result.tunes.first)
        #expect(found.looseTuning == tuning)
        #expect(found.title == "**Untitled** ?")
    }

    @Test func aTrackHasACleanTitleAndItsLinkKeepsTheTitleOfTheService() async throws {
        let track = """
            {"title": "Cluck Old Hen (Live)", "key": null, "modes": [], "tuning": null, "status": null, "genre": null,
            "tune_type": null, "learned_from_names": [], "performer": "Ann", "url": "https://tidal.com/track/1",
            "hard_to_read": false, "position": null, "not_imported": []}
            """
        let server = FakeImportServer(
            Answer(body: #"{"name": null, "tracks": [\#(track)], "next_position": "abc"}"#))

        let part = try await withAccount(server).playlist(link, position: "xyz")

        let tune = FoundTune(
            title: "Cluck Old Hen", performer: "Ann",
            links: [FoundLink(url: "https://tidal.com/track/1", title: "Cluck Old Hen (Live)")])
        #expect(part == PlaylistPart(name: nil, tunes: [tune], nextPosition: "abc"))
        #expect(server.sent.first?.body == .object(["url": .string(link), "position": .string("xyz")]))
    }
}
