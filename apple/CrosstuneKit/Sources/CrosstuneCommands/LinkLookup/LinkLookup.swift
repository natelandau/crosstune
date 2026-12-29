import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import os

private let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "link-lookup")

/// The most a page's lookup reads; a title is in the head, well before this.
private let maxPageBytes = 512_000
/// The largest answer a JSON lookup accepts; a larger one is not the service's.
private let maxJSONBytes = 256_000

extension URLSessionConfiguration {
    /// Keeps no cache, cookies, or credentials, on the device or in memory. Each call gives a new one
    /// to change.
    package static var withoutStorage: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        return configuration
    }
}

extension URLSession {
    /// A session for looking up pasted links. It keeps no cache, cookies, or credentials, so a
    /// lookup carries nothing from one site to another and leaves nothing behind. A request gives up
    /// after five seconds with no data.
    public static let linkLookup: URLSession = {
        let configuration = URLSessionConfiguration.withoutStorage
        configuration.timeoutIntervalForRequest = 5
        return URLSession(configuration: configuration)
    }()
}

/// Looks up a pasted link on this device: its service, the form it is stored in, and the title,
/// artwork, and item ID its service gives. The rules match the API's, so a link looks the same
/// whichever looked it up.
public struct LinkLookup: Sendable {
    private let session: URLSession
    private let limit: Duration
    private let clock: any Clock<Duration>

    /// - Parameters:
    ///   - session: Sends the request. It also sets how long the request may wait for data, which is
    ///     always real time.
    ///   - limit: How long the whole lookup may take.
    ///   - clock: Times `limit`. A test passes a clock it moves by hand.
    public init(
        session: URLSession = .linkLookup, limit: Duration = .seconds(15),
        clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.session = session
        self.limit = limit
        self.clock = clock
    }

    /// The link `raw` names, with what its service says about it. Never fails: a lookup that
    /// cannot finish gives the link untitled, which a later sync titles.
    public func resolve(_ raw: String) async -> ResolvedLink {
        do {
            return try await lookUp(raw)
        } catch is CancellationError {
            return unresolvedLink(raw)
        } catch {
            let link = unresolvedLink(raw)
            let host = metadataRequest(for: link)?.url.host() ?? "?"
            logger.info("Lookup of a link on \(host, privacy: .public) failed: \(error)")
            return link
        }
    }

    /// Looks a link up like ``resolve(_:)``, for a caller that must know whether its service works.
    /// A service that knows nothing of the link has answered, and gives it untitled.
    ///
    /// - Throws: When the service cannot be reached, or does not answer as it should.
    public func lookUp(_ raw: String) async throws -> ResolvedLink {
        let link = unresolvedLink(raw)
        guard let request = metadataRequest(for: link) else { return link }
        do {
            let body = try await withDeadline(limit, on: clock) { try await fetch(request) }
            return try readMetadata(link, body: body)
        } catch let failure as LookupFailure where failure.isAboutTheLink {
            return link
        }
    }

    private func fetch(_ request: MetadataRequest) async throws -> MetadataBody {
        var urlRequest = URLRequest(url: try address(request))
        if request.kind == .html { urlRequest.setValue("text/html", forHTTPHeaderField: "Accept") }
        let (bytes, response) = try await session.bytes(for: urlRequest)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            // Too many requests, or an answer that took too long, says nothing about the link itself.
            // Apple's lookup answers 403 to too many requests.
            let isAppleLimit = status == 403 && request.url.host() == itunesLookupHost
            let isAboutTheLink =
                (400..<500).contains(status) && ![408, 425, 429].contains(status) && !isAppleLimit
            throw LookupFailure(description: "status \(status), expected 2xx", isAboutTheLink: isAboutTheLink)
        }
        let cap = request.kind == .html ? maxPageBytes : maxJSONBytes
        var data = Data()
        data.reserveCapacity(max(0, min(Int(response.expectedContentLength), cap + 1)))
        for try await byte in bytes {
            data.append(byte)
            if data.count > cap { break }
        }
        switch request.kind {
        case .html:
            return .page(String(decoding: data.prefix(cap), as: UTF8.self))
        case .json:
            guard data.count <= cap else {
                throw LookupFailure(description: "answer over \(cap) bytes, expected at most \(cap)")
            }
            return .json(try JSONDecoder().decode(JSONValue.self, from: data))
        }
    }

    /// The request's address with its query, refused unless it is https.
    private func address(_ request: MetadataRequest) throws -> URL {
        guard var components = URLComponents(url: request.url, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == "https"
        else { throw LookupFailure(description: "address \(request.url) is not https") }
        if !request.params.isEmpty {
            components.percentEncodedQuery = request.params.sorted { $0.key < $1.key }
                .map { "\(queryEncoded($0.key))=\(queryEncoded($0.value))" }
                .joined(separator: "&")
        }
        guard let url = components.url else { throw LookupFailure(description: "address \(request.url) has no URL") }
        return url
    }
}

private struct LookupFailure: Error, CustomStringConvertible {
    let description: String
    /// Whether the service works and refused this link alone, such as one to a deleted video.
    var isAboutTheLink = false
}

private let queryUnreserved = CharacterSet(
    charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

/// The text as a name or a value of a query. URLComponents leaves "+" as is, which a server reads as a
/// space.
package func queryEncoded(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: queryUnreserved) ?? text
}

/// Runs `operation`, cancelling it once `limit` passes on `clock`.
private func withDeadline<Value: Sendable>(
    _ limit: Duration, on clock: any Clock<Duration>, _ operation: @escaping @Sendable () async throws -> Value
) async throws -> Value {
    try await withThrowingTaskGroup(of: Value?.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await clock.sleep(for: limit)
            return nil
        }
        defer { group.cancelAll() }
        guard let first = try await group.next(), let value = first else {
            throw LookupFailure(description: "no answer within \(limit)")
        }
        return value
    }
}
