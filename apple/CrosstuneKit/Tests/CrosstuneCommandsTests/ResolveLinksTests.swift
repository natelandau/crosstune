import CrosstuneCommands
import Foundation
import Synchronization
import Testing

@Suite(.timeLimit(.minutes(1)))
struct ResolveLinksTests {
    private struct ServiceDown: Error {}

    /// The links that a test looked up.
    private final class Requested: Sendable {
        private let list = Mutex<[String]>([])
        var urls: [String] { list.withLock { $0 } }
        func add(_ url: String) { list.withLock { $0.append(url) } }
    }

    private func tune(_ title: String = "", _ links: String...) -> FoundTune {
        FoundTune(title: title, links: links.map { FoundLink(url: $0) })
    }

    private func link(_ url: String, title: String?, track: String? = nil, performer: String? = nil) -> ResolvedLink {
        ResolvedLink(provider: "other", url: url, title: title, trackTitle: track, performer: performer)
    }

    @Test("resolveLinks keeps the written title")
    func resolveLinksKeepsTheWrittenTitle() async {
        let requested = Requested()
        let tunes = [tune("Written", "https://a.example/1"), tune("", "https://a.example/2")]
        let resolved = await resolveLinks(tunes) { url in
            requested.add(url)
            return link(url, title: "Looked Up")
        } onProgress: { _ in
        }
        #expect(resolved.map(\.title) == ["Written", "Looked Up"])
        #expect(resolved.first == tunes.first)
        #expect(requested.urls == ["https://a.example/2"])
    }

    @Test func aTuneTakesTheNameAndPerformerOfItsFirstKnownLink() async {
        let answers = [
            "https://a.example/none": link("a", title: nil),
            "https://a.example/track": link(
                "a", title: "Sally Ann (Live) - Ann", track: "Sally Ann (Live)", performer: "Ann"),
            "https://a.example/page": link("a", title: "Lost Girl - Remastered 2015"),
        ]
        let tunes = [
            tune("", "https://a.example/none", "https://a.example/track"), tune("", "https://a.example/page"),
            tune("", "https://a.example/none"),
        ]
        let resolved = await resolveLinks(tunes) {
            answers[$0] ?? link($0, title: nil)
        } onProgress: { _ in
        }
        #expect(resolved.map(\.title) == ["Sally Ann", "Lost Girl", ""])
        #expect(resolved.map(\.performer) == ["Ann", nil, nil])
        #expect(resolved.first?.links.map(\.title) == [nil, "Sally Ann (Live) - Ann"])
    }

    /// Every tune still goes to the review, which says how many it left out.
    @Test func looksUpOnlyTheTunesThatOneImportAdds() async {
        let tunes = (0..<502).map { tune("", "https://a.example/\($0)") } + [tune("", "https://a.example/0")]
        #expect(linksToLookUp(tunes).count == 500)
        #expect(linksToLookUp([tunes[0], tunes[0]]).count == 1)
        let progress = Mutex<[LinkLookupProgress]>([])
        let resolved = await resolveLinks(tunes) {
            link($0, title: "T")
        } onProgress: { step in
            progress.withLock { $0.append(step) }
        }
        #expect(resolved.count == 503)
        #expect(resolved.count { $0.title == "T" } == 501)
        #expect(progress.withLock(\.first) == LinkLookupProgress(done: 0, total: 500))
        #expect(progress.withLock(\.last) == LinkLookupProgress(done: 500, total: 500))
    }

    @Test func atMostFiveLookupsRunAtOnce() async {
        let running = Mutex((now: 0, most: 0))
        _ = await resolveLinks((0..<30).map { tune("", "https://a.example/\($0)") }) { url in
            running.withLock { count in
                count.now += 1
                count.most = max(count.most, count.now)
            }
            // Gives every other lookup the time to start.
            for _ in 0..<100 { await Task.yield() }
            running.withLock { $0.now -= 1 }
            return link(url, title: "T")
        } onProgress: { _ in
        }
        #expect((2...5).contains(running.withLock(\.most)))
    }

    @Test func aServiceThatFailsTenTimesInARowIsSkipped() async {
        let requested = Requested()
        let tunes =
            (0..<60).map { tune("", "https://down.example/\($0)") }
            + (0..<12).map { tune("", "https://up.example/\($0)") }
        let resolved = await resolveLinks(tunes) { url in
            requested.add(url)
            if url.contains("down") { throw ServiceDown() }
            return link(url, title: "T")
        } onProgress: { _ in
        }
        #expect(resolved.count { $0.title == "T" } == 12)
        // Up to five are under way when the last failure comes.
        #expect((10...14).contains(requested.urls.count { $0.contains("down") }))
    }

    /// A link that a service knows nothing about is no failure of the service.
    @Test func linksWithNoTitleDoNotStopTheirService() async {
        let requested = Requested()
        _ = await resolveLinks((0..<30).map { tune("", "https://up.example/\($0)") }) { url in
            requested.add(url)
            return link(url, title: nil)
        } onProgress: { _ in
        }
        #expect(requested.urls.count == 30)
    }

    @Test func theLookupsEndAfterThirtySecondsWithNoAnswer() async {
        let clock = ManualClock()
        var deadlines = clock.deadlines.makeAsyncIterator()
        let (answers, answer) = AsyncStream.makeStream(of: Void.self)
        let (counted, count) = AsyncStream.makeStream(of: Int.self)
        async let resolved = resolveLinks(
            [tune("", "https://a.example/answers"), tune("", "https://b.example/stalls")], clock: clock
        ) { url in
            if url.contains("stalls") {
                // Ends only when it is cancelled.
                try await Task.sleep(for: .seconds(3600))
            }
            for await _ in answers { break }
            return link(url, title: "T")
        } onProgress: {
            count.yield($0.done)
        }

        #expect(await deadlines.next()?.offset == .seconds(30))
        clock.advance(by: .seconds(20))
        answer.yield()
        for await done in counted where done == 1 { break }
        // The answer at 20 seconds moves the end to 50.
        clock.advance(by: .seconds(10))
        #expect(await deadlines.next()?.offset == .seconds(50))
        clock.advance(by: .seconds(20))
        #expect(await resolved.map(\.title) == ["T", ""])
    }
}
