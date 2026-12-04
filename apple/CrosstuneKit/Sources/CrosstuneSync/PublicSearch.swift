import CrosstuneAPI
import Foundation
import OpenAPIRuntime

/// Find recordings for a person with no account. It goes to a public route that takes no token
/// and sends only the search text, providers, country, and a random install ID, so nothing in it
/// names a person.
public struct PublicSearch: Sendable {
    /// Where the install's random ID is kept.
    public static let installIDKey = "installID"

    private let client: Client
    private let installID: @Sendable () -> String

    /// - Parameters:
    ///   - client: A client with no session token, from `Client.crosstunePublic`.
    ///   - installID: Reads the install's random ID, which the route uses to limit searches. Never
    ///     tied to an account. Read at each search, so the ID is made on the first one.
    public init(client: Client, installID: @escaping @Sendable () -> String) {
        self.client = client
        self.installID = installID
    }

    /// The install's random ID, made on first use and kept in `defaults`, so the route can limit
    /// searches per install.
    public static func installID(in defaults: UserDefaults) -> String {
        if let kept = defaults.string(forKey: installIDKey), UUID(uuidString: kept) != nil { return kept }
        let made = UUID().uuidString
        defaults.set(made, forKey: installIDKey)
        return made
    }

    /// Searches `providers` for recordings matching `q`. Never throws: a rate limit is told apart
    /// from a lost connection and from every other failure, as the signed-in search does.
    public func search(_ q: String, _ providers: [String], _ country: String) async -> RecordingSearchOutcome {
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
            return Self.hasNoConnection(error) ? .offline : .failed
        }
    }

    private static func hasNoConnection(_ error: any Error) -> Bool {
        let cause = (error as? ClientError)?.underlyingError ?? error
        guard let urlError = cause as? URLError else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(urlError.code)
    }
}
