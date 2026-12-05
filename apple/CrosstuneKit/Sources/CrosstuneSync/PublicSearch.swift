import CrosstuneAPI
import Foundation
import OpenAPIRuntime
import Synchronization

/// Find recordings for a person with no account. It goes to a public route that takes no token
/// and sends only the search text, providers, country, and a random install ID, so nothing in it
/// names a person.
public struct PublicSearch: Sendable {
    /// Where the install's random ID is kept.
    public static let installIDKey = "installID"
    /// Makes the read and the first write one step, so two first searches at once keep one ID.
    private static let installIDLock = Mutex(())

    private let client: Client
    private let installID: @Sendable () -> String
    private let hasNetwork: @Sendable @MainActor () -> Bool

    /// - Parameters:
    ///   - client: A client with no session token, from `Client.crosstunePublic`.
    ///   - installID: Reads the install's random ID, which the route uses to limit searches. Never
    ///     tied to an account. Read at each search, so the ID is made on the first one.
    ///   - hasNetwork: Whether the device has a network, read at each search.
    public init(
        client: Client, installID: @escaping @Sendable () -> String,
        hasNetwork: @escaping @Sendable @MainActor () -> Bool
    ) {
        self.client = client
        self.installID = installID
        self.hasNetwork = hasNetwork
    }

    /// The install's random ID, made on first use and kept in `defaults`, so the route can limit
    /// searches per install.
    public static func installID(in defaults: UserDefaults) -> String {
        installIDLock.withLock { _ in
            if let kept = defaults.string(forKey: installIDKey), UUID(uuidString: kept) != nil { return kept }
            let made = UUID().uuidString
            defaults.set(made, forKey: installIDKey)
            return made
        }
    }

    /// Searches `providers` for recordings matching `q`. Never throws. Offline only when the device
    /// has no network, so a server that does not answer reads as a failed search, as the signed-in
    /// search does. A rate limit is told apart from both.
    public func search(_ q: String, _ providers: [String], _ country: String) async -> RecordingSearchOutcome {
        guard await hasNetwork() else { return .offline }
        let headers = Operations.SearchV1PublicLinksSearchPost.Input.Headers(
            xInstallID: installID())
        let body = Components.Schemas.SearchRequest(country: country, providers: providers, q: q)
        do {
            switch try await client.searchV1PublicLinksSearchPost(.init(headers: headers, body: .json(body))) {
            case .ok(let response): return .ok(SearchResponse(try response.body.json).groups)
            case .tooManyRequests(let response):
                return .rateLimited(
                    retryAfter: LiveSyncAPI.seconds(response.headers.retryAfter) ?? SyncEngine.defaultRetryAfterSeconds)
            case .notFound, .unprocessableContent, .undocumented: return .failed
            }
        } catch {
            return .failed
        }
    }
}
