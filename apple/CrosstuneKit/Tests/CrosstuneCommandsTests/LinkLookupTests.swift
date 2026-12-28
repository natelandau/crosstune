import CrosstuneCommands
import Foundation
import Synchronization
import Testing

/// Answers a lookup's requests by host, so tests running at once never share an answer.
final class StubLinkSite: URLProtocol, @unchecked Sendable {
    enum Answer: Sendable {
        case failure
        /// Never answers.
        case stall
        /// Sends one byte at a time, and never finishes.
        case trickle
        /// Sends `body` in chunks, one at a time, until all are sent or the lookup stops reading.
        case page(Data)
        case status(Int)
        /// Sends `head`, then filler in chunks, and never finishes, so a lookup ends only by
        /// stopping its read.
        case endlessPage(head: Data)
    }

    private struct State {
        var answers: [String: Answer] = [:]
        var requested: [String: [URLRequest]] = [:]
    }

    private static let state = Mutex(State())
    private static let chunk = 64 * 1024
    private let stopped = Mutex(false)

    /// A session whose requests wait for data without a limit. That limit is always real time, and the
    /// other tests can hold every thread for longer than any that a lookup sets.
    static func session(host: String, answer: Answer) -> URLSession {
        state.withLock { $0.answers[host] = answer }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = .greatestFiniteMagnitude
        configuration.protocolClasses = [StubLinkSite.self]
        return URLSession(configuration: configuration)
    }

    static func requests(to host: String) -> [URLRequest] { state.withLock { $0.requested[host] ?? [] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host() ?? ""
        let answer = Self.state.withLock { state in
            state.requested[host, default: []].append(request)
            return state.answers[host] ?? .failure
        }
        switch answer {
        case .failure:
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
        case .stall:
            break
        case .trickle:
            guard let url = request.url,
                let response = HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"])
            else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            trickle()
        case .page(let body):
            guard let url = request.url,
                let response = HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"])
            else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            send(body, from: 0)
        case .status(let status):
            guard let url = request.url,
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
            else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .endlessPage(let head):
            guard let url = request.url,
                let response = HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"])
            else { return }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: head)
            fill()
        }
    }

    private func send(_ body: Data, from offset: Int) {
        guard !stopped.withLock({ $0 }) else { return }
        guard offset < body.count else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let end = min(offset + Self.chunk, body.count)
        client?.urlProtocol(self, didLoad: body.subdata(in: offset..<end))
        // A pause between chunks gives the lookup the chance to stop reading.
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(5)) {
            self.send(body, from: end)
        }
    }

    private func fill() {
        guard !stopped.withLock({ $0 }) else { return }
        client?.urlProtocol(self, didLoad: Data(repeating: UInt8(ascii: "a"), count: Self.chunk))
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(5)) { self.fill() }
    }

    private func trickle() {
        guard !stopped.withLock({ $0 }) else { return }
        client?.urlProtocol(self, didLoad: Data("<".utf8))
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(10)) { self.trickle() }
    }

    override func stopLoading() {
        stopped.withLock { $0 = true }
    }
}

/// A clock that moves only when a test moves it, so a deadline passes when the test says, not after
/// real time that a loaded machine stretches.
final class ManualClock: Clock {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    private struct Sleeper {
        let deadline: Instant
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct State {
        var now = Instant(offset: .zero)
        var sleepers: [UUID: Sleeper] = [:]
        var cancelled: Set<UUID> = []
    }

    private let state = Mutex(State())
    /// The deadline of each sleep, as it starts, so a test can wait for the sleep instead of for time.
    let deadlines: AsyncStream<Instant>
    private let deadlinesSink: AsyncStream<Instant>.Continuation

    init() {
        (deadlines, deadlinesSink) = AsyncStream.makeStream()
    }

    var now: Instant { state.withLock { $0.now } }
    var minimumResolution: Duration { .zero }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let outcome: Result<Void, any Error>? = state.withLock { state in
                    if state.cancelled.remove(id) != nil { return .failure(CancellationError()) }
                    if deadline <= state.now { return .success(()) }
                    state.sleepers[id] = Sleeper(deadline: deadline, continuation: continuation)
                    return nil
                }
                deadlinesSink.yield(deadline)
                if let outcome { continuation.resume(with: outcome) }
            }
        } onCancel: {
            let sleeper = state.withLock { state in
                let sleeper = state.sleepers.removeValue(forKey: id)
                if sleeper == nil { state.cancelled.insert(id) }
                return sleeper
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves the clock forward and wakes every sleep whose deadline it reaches.
    func advance(by duration: Duration) {
        let due = state.withLock { state in
            state.now = state.now.advanced(by: duration)
            let now = state.now
            let due = state.sleepers.filter { $0.value.deadline <= now }
            for id in due.keys { state.sleepers.removeValue(forKey: id) }
            return Array(due.values)
        }
        for sleeper in due { sleeper.continuation.resume() }
    }
}

@Suite(.timeLimit(.minutes(1))) struct LinkLookupTests {
    @Test func unreachableSiteGivesUntitledLink() async {
        let raw = "https://unreachable.example/a?utm_source=x&b=1#top"
        let lookup = LinkLookup(session: StubLinkSite.session(host: "unreachable.example", answer: .failure))

        let link = await lookup.resolve(raw)

        #expect(link == unresolvedLink(raw))
        #expect(link.url == "https://unreachable.example/a?b=1")
    }

    /// An import stops asking a service that does not work, and only such a one.
    @Test(arguments: [
        ("status404.example", StubLinkSite.Answer.status(404), true), ("status401.example", .status(401), true),
        ("status403.example", .status(403), true), ("status429.example", .status(429), false),
        ("status503.example", .status(503), false), ("failure.example", .failure, false),
        // Apple's lookup says so when it gets too many requests.
        ("itunes.apple.com", .status(403), false),
    ])
    func tellsALinkWithNoTitleFromAServiceThatDoesNotWork(
        host: String, answer: StubLinkSite.Answer, isAnswer: Bool
    ) async {
        let raw =
            host == "itunes.apple.com"
            ? "https://music.apple.com/us/song/the-silver-spear/1440833090" : "https://\(host)/tune"
        let lookup = LinkLookup(session: StubLinkSite.session(host: host, answer: answer), clock: ManualClock())

        let link = try? await lookup.lookUp(raw)

        #expect(link == (isAnswer ? unresolvedLink(raw) : nil))
    }

    @Test(arguments: [
        ("stalled.example", StubLinkSite.Answer.stall), ("trickling.example", StubLinkSite.Answer.trickle),
    ])
    func siteThatNeverFinishesGivesUpAtTheDeadline(host: String, answer: StubLinkSite.Answer) async {
        let clock = ManualClock()
        let lookup = LinkLookup(
            session: StubLinkSite.session(host: host, answer: answer), limit: .milliseconds(150), clock: clock)
        var deadlines = clock.deadlines.makeAsyncIterator()

        async let link = lookup.resolve("https://\(host)/page")
        let deadline = await deadlines.next()
        clock.advance(by: .milliseconds(150))

        #expect(deadline == clock.now)
        #expect(await link == unresolvedLink("https://\(host)/page"))
    }

    @Test func readsAtMostThePageCap() async {
        let head = Data("<html><head><title>Bonaparte's Retreat</title></head><body>".utf8)
        let lookup = LinkLookup(
            session: StubLinkSite.session(host: "large.example", answer: .endlessPage(head: head)),
            clock: ManualClock())

        let link = await lookup.resolve("https://large.example/tune")

        // The page never ends, so a title means the lookup stopped reading at its cap.
        #expect(link.title == "Bonaparte's Retreat")
    }

    /// The smaller answer shows that only the size takes the title away.
    @Test func answerOverTheJSONCapGivesUntitledLink() async {
        for (size, title) in [(200_000, "Bonaparte's Retreat"), (300_000, nil)] as [(Int, String?)] {
            let start = Data(#"{"title": "Bonaparte's Retreat", "pad": ""#.utf8)
            let answer = start + Data(repeating: UInt8(ascii: "a"), count: size) + Data(#""}"#.utf8)
            let lookup = LinkLookup(
                session: StubLinkSite.session(host: "www.youtube.com", answer: .page(answer)), clock: ManualClock())

            let link = await lookup.resolve("https://youtu.be/dQw4w9WgXcQ")

            #expect(link.title == title, "an answer of \(size) bytes")
        }
    }

    @Test func requestsOnlyHTTPSAddresses() async {
        let lookup = LinkLookup(session: StubLinkSite.session(host: "plain.example", answer: .page(Data())))

        let link = await lookup.resolve("ftp://plain.example/tune")

        #expect(link == unresolvedLink("ftp://plain.example/tune"))
        #expect(StubLinkSite.requests(to: "plain.example").isEmpty)
    }

    @Test func slipperyHillFileLinkSendsNoRequest() async {
        let raw = "https://www.slippery-hill.com/system/files/recordings/a.mp3"
        let lookup = LinkLookup(session: StubLinkSite.session(host: "www.slippery-hill.com", answer: .failure))

        let link = await lookup.resolve(raw)

        #expect(link.providerRef == "recordings/a.mp3")
        #expect(StubLinkSite.requests(to: "www.slippery-hill.com").isEmpty)
    }

    @Test func asksForAPageAsHTML() async {
        let lookup = LinkLookup(
            session: StubLinkSite.session(host: "accept.example", answer: .page(Data("<title>T</title>".utf8))))

        _ = await lookup.resolve("https://accept.example/tune")

        #expect(StubLinkSite.requests(to: "accept.example").first?.value(forHTTPHeaderField: "Accept") == "text/html")
    }
}
