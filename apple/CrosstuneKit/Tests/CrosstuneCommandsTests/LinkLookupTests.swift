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
        /// Sends one byte at a time, often enough that no request times out, and never finishes.
        case trickle
        /// Sends `body` in chunks, one at a time, until all are sent or the lookup stops reading.
        case page(Data)
    }

    private struct State {
        var answers: [String: Answer] = [:]
        var requested: [String: [URLRequest]] = [:]
        var bytesSent: [String: Int] = [:]
    }

    private static let state = Mutex(State())
    private static let chunk = 64 * 1024
    private let stopped = Mutex(false)

    static func session(host: String, answer: Answer) -> URLSession {
        state.withLock { $0.answers[host] = answer }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubLinkSite.self]
        return URLSession(configuration: configuration)
    }

    static func requests(to host: String) -> [URLRequest] { state.withLock { $0.requested[host] ?? [] } }
    static func bytesSent(to host: String) -> Int { state.withLock { $0.bytesSent[host] ?? 0 } }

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
            send(body, from: 0, host: host)
        }
    }

    private func send(_ body: Data, from offset: Int, host: String) {
        guard !stopped.withLock({ $0 }) else { return }
        guard offset < body.count else {
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let end = min(offset + Self.chunk, body.count)
        Self.state.withLock { $0.bytesSent[host, default: 0] = end }
        client?.urlProtocol(self, didLoad: body.subdata(in: offset..<end))
        // A pause between chunks gives the lookup the chance to stop reading.
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(5)) {
            self.send(body, from: end, host: host)
        }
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

struct LinkLookupTests {
    @Test func unreachableSiteGivesUntitledLink() async {
        let raw = "https://unreachable.example/a?utm_source=x&b=1#top"
        let lookup = LinkLookup(session: StubLinkSite.session(host: "unreachable.example", answer: .failure))

        let link = await lookup.resolve(raw)

        #expect(link == unresolvedLink(raw))
        #expect(link.url == "https://unreachable.example/a?b=1")
    }

    @Test func stalledSiteGivesUpAtTheDeadline() async {
        let lookup = LinkLookup(
            session: StubLinkSite.session(host: "stalled.example", answer: .stall), timeout: .milliseconds(50))
        let clock = ContinuousClock()
        let start = clock.now

        let link = await lookup.resolve("https://stalled.example/page")

        #expect(link == unresolvedLink("https://stalled.example/page"))
        #expect(clock.now - start < .milliseconds(150) + .seconds(1))
    }

    @Test func tricklingSiteGivesUpAtTheDeadline() async {
        let lookup = LinkLookup(
            session: StubLinkSite.session(host: "trickling.example", answer: .trickle), timeout: .milliseconds(50))
        let clock = ContinuousClock()
        let start = clock.now

        let link = await lookup.resolve("https://trickling.example/page")

        #expect(link == unresolvedLink("https://trickling.example/page"))
        #expect(clock.now - start < .milliseconds(150) + .seconds(1))
    }

    @Test func readsAtMostThePageCap() async {
        let head = Data("<html><head><title>Bonaparte's Retreat</title></head><body>".utf8)
        let page = head + Data(repeating: UInt8(ascii: "a"), count: 2_000_000 - head.count)
        let lookup = LinkLookup(session: StubLinkSite.session(host: "large.example", answer: .page(page)))

        let link = await lookup.resolve("https://large.example/tune")

        #expect(link.title == "Bonaparte's Retreat")
        #expect(StubLinkSite.bytesSent(to: "large.example") < page.count)
    }

    @Test func answerOverTheJSONCapGivesUntitledLink() async {
        let title = Data(#"{"title": "Bonaparte's Retreat", "pad": ""#.utf8)
        let answer = title + Data(repeating: UInt8(ascii: "a"), count: 300_000) + Data(#""}"#.utf8)
        let lookup = LinkLookup(session: StubLinkSite.session(host: "www.youtube.com", answer: .page(answer)))

        let link = await lookup.resolve("https://youtu.be/dQw4w9WgXcQ")

        #expect(link == unresolvedLink("https://youtu.be/dQw4w9WgXcQ"))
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

    // The API's parser reads a title's markup as text since Python 3.13.6; the shared cases
    // leave this out while a development machine may still run an earlier 3.13.
    @Test func titleMarkupIsReadAsText() throws {
        let link = unresolvedLink("https://example.com/tune")

        let read = try readMetadata(link, body: .page("<title>Rock &amp; <b>Roll</b> < Reel</title>"))

        #expect(read.title == "Rock & <b>Roll</b> < Reel")
    }
}
