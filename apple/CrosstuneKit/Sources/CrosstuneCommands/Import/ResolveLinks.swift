import CrosstuneVocabulary
import Foundation
import os

private let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "link-lookup")

/// How many of an import's links have been looked up.
public struct LinkLookupProgress: Equatable, Sendable {
    public let done: Int
    public let total: Int

    public init(done: Int, total: Int) {
        self.done = done
        self.total = total
    }
}

/// How many lookups run at once.
private let lookupsAtOnce = 5
/// A service that fails for this many links in a row is likely down, so the rest of its links are
/// not looked up.
private let mostFailuresInARow = 10
/// How long the lookups go on when no service answers. There is no limit while any does.
private let longestSilence = Duration.seconds(30)

/// The different links that could name a tune and are not in `answered`: those of the tunes with no
/// title that one import can add.
public func linksToLookUp(_ tunes: [FoundTune], answered: [String: ResolvedLink] = [:]) -> [String] {
    var seen: Set<String> = []
    return tunes.prefix(importTuneLimit)
        .filter(takesNameOfLink)
        .flatMap(\.links)
        .filter { $0.url.unicodeScalars.count <= Vocabulary.Limits.Link.url && answered[$0.url] == nil }
        .map(\.url)
        .filter { seen.insert($0).inserted }
}

/// Whether the tune has no title and no link has named it. One with a named link lost that name to
/// the person, who cleared it.
private func takesNameOfLink(_ tune: FoundTune) -> Bool {
    tune.title.isEmpty && tune.links.allSatisfy { $0.title == nil }
}

/// Names each tune that has no title by its first link that a service knows, and gives the links
/// their titles. A title that the person wrote is never replaced, and a tune whose links have no
/// name keeps none.
///
/// - Parameters:
///   - answered: What services answered before for some of the links, which are not looked up again.
///   - clock: Times the end of the lookups when no service answers. A test passes a clock it moves by
///     hand.
///   - lookUp: Looks one link up, and throws only when its service does not work.
/// - Throws: `CancellationError` once the task is cancelled.
public func resolveLinks<C: Clock>(
    _ tunes: [FoundTune], answered: [String: ResolvedLink] = [:], clock: C = ContinuousClock(),
    lookUp: @escaping @Sendable (String) async throws -> ResolvedLink,
    onProgress: @Sendable (LinkLookupProgress) async -> Void
) async throws -> [FoundTune] where C.Duration == Duration {
    let links = try await lookUpLinks(
        linksToLookUp(tunes, answered: answered), clock: clock, lookUp: lookUp, onProgress: onProgress)
    return nameByLinks(tunes, answered.merging(links) { _, new in new })
}

/// Names tunes as ``resolveLinks(_:answered:clock:lookUp:onProgress:)`` does, from answers that are
/// here already.
public func nameByLinks(_ tunes: [FoundTune], _ links: [String: ResolvedLink]) -> [FoundTune] {
    tunes.map { tune in
        guard takesNameOfLink(tune) else { return tune }
        var named = tune
        let known = tune.links.compactMap { links[$0.url] }
        if let link = known.first(where: { nameOfTrack($0) != nil }) {
            named.title = cleanTrackTitle(nameOfTrack(link) ?? "")
            named.performer = tune.performer ?? link.performer?.nilIfBlank
        }
        named.links = tune.links.map { FoundLink(url: $0.url, title: links[$0.url]?.title?.nilIfBlank) }
        return named
    }
}

private func nameOfTrack(_ link: ResolvedLink) -> String? {
    link.trackTitle?.nilIfBlank ?? link.title?.nilIfBlank
}

private enum LookupEvent: Sendable {
    /// `link` is nil when the service did not work.
    case ended(url: String, service: String, link: ResolvedLink?)
    case waited
}

private func lookUpLinks<C: Clock>(
    _ urls: [String], clock: C, lookUp: @escaping @Sendable (String) async throws -> ResolvedLink,
    onProgress: @Sendable (LinkLookupProgress) async -> Void
) async throws -> [String: ResolvedLink] where C.Duration == Duration {
    guard !urls.isEmpty else { return [:] }
    var links: [String: ResolvedLink] = [:]
    var waiting = urls[...]
    var running = 0
    var done = 0
    var failuresInARow: [String: Int] = [:]
    var lastAnswer = clock.now

    await withTaskGroup(of: LookupEvent.self) { group in
        func waitForAnswer(until end: C.Instant) {
            group.addTask {
                // A sleep that is cancelled ends with the lookups.
                try? await clock.sleep(until: end, tolerance: nil)
                return .waited
            }
        }
        waitForAnswer(until: lastAnswer.advanced(by: longestSilence))

        lookups: while true {
            while running < lookupsAtOnce, let url = waiting.popFirst() {
                let service = service(of: url)
                guard failuresInARow[service, default: 0] < mostFailuresInARow else {
                    done += 1
                    continue
                }
                running += 1
                group.addTask {
                    do {
                        return .ended(url: url, service: service, link: try await lookUp(url))
                    } catch {
                        logFailure(error)
                        return .ended(url: url, service: service, link: nil)
                    }
                }
            }
            await onProgress(LinkLookupProgress(done: done, total: urls.count))
            guard running > 0, let event = await group.next(), !Task.isCancelled else { break }
            switch event {
            case .ended(let url, let service, let link):
                running -= 1
                done += 1
                if let link {
                    links[url] = link
                    failuresInARow[service] = 0
                    lastAnswer = clock.now
                } else {
                    failuresInARow[service, default: 0] += 1
                }
            case .waited:
                let end = lastAnswer.advanced(by: longestSilence)
                guard clock.now < end else { break lookups }
                waitForAnswer(until: end)
            }
        }
        group.cancelAll()
    }
    try Task.checkCancellation()
    return links
}

/// Logs only the kind of the failure, since its own description can hold the link.
private func logFailure(_ error: any Error) {
    // The lookups that a cancel ends say nothing about their services.
    guard !Task.isCancelled else { return }
    let kind = error as NSError
    logger.info("The lookup of a pasted link failed: \(kind.domain, privacy: .public) \(kind.code)")
}

/// The site that a lookup of `url` asks.
private func service(of url: String) -> String {
    metadataRequest(for: unresolvedLink(url))?.url.host()?.lowercased() ?? ""
}
