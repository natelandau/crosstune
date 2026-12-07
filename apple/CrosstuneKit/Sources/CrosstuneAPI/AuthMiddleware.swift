import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Supplies the session token for API requests.
public protocol TokenProvider: Sendable {
    /// The current session token, or nil when no one is signed in.
    ///
    /// - Parameter refresh: True to skip any cached token and fetch a new one.
    func token(refresh: Bool) async throws -> String?
}

/// Thrown instead of sending a request when there is no session token for the user it is for.
public struct NotSignedIn: Error, Equatable {
    public init() {}
}

/// Signs every request with the session token of one user, the client version, and the platform.
///
/// A token for anyone else, or one that names no user, is never sent: the first send and the
/// resend throw ``NotSignedIn``. The token source follows whoever is signed in now, so without
/// this a request made for one user could change or delete another's account.
///
/// A 426 means the API no longer accepts this build: `onUpdateRequired` runs and the response
/// is handed on, with no retry, since a new token cannot make an old build acceptable.
///
/// A 401 retries once with a fresh token, because a cached token can expire between the
/// fetch and the request. A second 401 means the session itself is no longer accepted, and
/// `onUnauthorized` runs so the app can ask the user to sign in again. A 401 that says the account was
/// deleted runs `onAccountDeleted` instead, with no retry, since no token can bring the account back.
public struct AuthMiddleware: ClientMiddleware {
    /// The problem type the API answers a deleted account's still-valid token with.
    public static let accountDeletedProblem = "urn:crosstune:account-deleted"

    /// Far larger than any problem document; a longer body is not one.
    static let maxProblemBytes = 64 * 1024

    /// The user every request is for, fixed for the life of the client.
    let userID: String
    let tokens: any TokenProvider
    let version: ClientVersionHeaders
    let onUnauthorized: @Sendable () async -> Void
    let onAccountDeleted: @Sendable () async -> Void
    /// Hears every token just before it is sent, which is always `userID`'s.
    let onTokenSent: @Sendable (String) -> Void

    /// The platform the API compares the client version against.
    #if os(macOS)
        static let platform = "macos"
    #else
        static let platform = "ios"
    #endif

    public init(
        userID: String,
        tokens: any TokenProvider,
        clientVersion: String,
        onUnauthorized: @escaping @Sendable () async -> Void = {},
        onAccountDeleted: @escaping @Sendable () async -> Void = {},
        onUpdateRequired: @escaping @Sendable () async -> Void = {},
        onTokenSent: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.userID = userID
        self.tokens = tokens
        version = ClientVersionHeaders(clientVersion: clientVersion, onUpdateRequired: onUpdateRequired)
        self.onUnauthorized = onUnauthorized
        self.onAccountDeleted = onAccountDeleted
        self.onTokenSent = onTokenSent
    }

    public func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let sent = try await send(request, body: body, baseURL: baseURL, refresh: false, next: next)
        if await version.reportsUpdateRequired(sent) { return sent }
        guard sent.0.status == .unauthorized else { return sent }
        let first = await Self.readingProblem(sent)
        if first.accountDeleted {
            await onAccountDeleted()
            return first.response
        }

        // A streamed body is consumed by the first attempt and cannot be sent again.
        guard body == nil || body?.iterationBehavior == .multiple else {
            await onUnauthorized()
            return first.response
        }
        let resent = try await send(request, body: body, baseURL: baseURL, refresh: true, next: next)
        if await version.reportsUpdateRequired(resent) { return resent }
        guard resent.0.status == .unauthorized else { return resent }
        let second = await Self.readingProblem(resent)
        if second.accountDeleted {
            await onAccountDeleted()
        } else {
            await onUnauthorized()
        }
        return second.response
    }

    /// Reads a 401's problem type, handing back a body that can still be read after it. A body
    /// too large to be a problem document, or one that fails partway, is a plain 401: never a
    /// deleted account, and never an error of its own. Such a body is handed on only as far as
    /// it was read.
    static func readingProblem(
        _ response: (HTTPResponse, HTTPBody?)
    ) async -> (response: (HTTPResponse, HTTPBody?), accountDeleted: Bool) {
        guard let body = response.1 else { return (response, false) }
        if case .known(let length) = body.length, length > maxProblemBytes { return (response, false) }
        var data = Data()
        do {
            for try await chunk in body {
                data.append(contentsOf: chunk)
                // Stops at the cap rather than buffering a body of any size; what was read is
                // handed on, as a problem document never runs this long.
                if data.count > maxProblemBytes { return ((response.0, HTTPBody(data)), false) }
            }
        } catch {
            return ((response.0, HTTPBody(data)), false)
        }
        let problem = try? JSONDecoder().decode(ProblemType.self, from: data)
        return ((response.0, HTTPBody(data)), problem?.type == accountDeletedProblem)
    }

    private func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        refresh: Bool,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard let token = try await tokens.token(refresh: refresh), SessionToken.subject(of: token) == userID else {
            throw NotSignedIn()
        }
        var signed = version.stamped(request)
        signed.headerFields[.authorization] = "Bearer \(token)"
        onTokenSent(token)
        return try await next(signed, body, baseURL)
    }
}

private struct ProblemType: Decodable {
    let type: String?
}

/// The client version and platform every request carries, and the report of a 426, which means
/// the API no longer accepts this build. Every middleware that sends to the API uses it.
struct ClientVersionHeaders: Sendable {
    let clientVersion: String
    let onUpdateRequired: @Sendable () async -> Void

    /// `request` with the version and platform the API compares against.
    func stamped(_ request: HTTPRequest) -> HTTPRequest {
        var stamped = request
        stamped.headerFields[.clientVersion] = clientVersion
        stamped.headerFields[.clientPlatform] = AuthMiddleware.platform
        return stamped
    }

    /// Runs `onUpdateRequired` for a 426, which the caller hands on as it is.
    func reportsUpdateRequired(_ response: (HTTPResponse, HTTPBody?)) async -> Bool {
        guard response.0.status == .upgradeRequired else { return false }
        await onUpdateRequired()
        return true
    }
}

extension HTTPField.Name {
    static let clientVersion = Self("X-Client-Version")!
    static let clientPlatform = Self("X-Client-Platform")!
}
