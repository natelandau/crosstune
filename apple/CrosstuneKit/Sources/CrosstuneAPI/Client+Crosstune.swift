import Foundation
import HTTPTypes
import OpenAPIRuntime
import OpenAPIURLSession

extension Client {
    /// The API client every screen uses: the API's date format, URLSession, a session token
    /// plus the client version and platform on every request, and retries while the API wakes from sleep.
    /// The client is for `userID` alone: it never sends another user's token.
    /// `onAccountCreated` runs when a request created the account.
    /// `onUpdateRequired` runs when the API refuses this build as too old.
    /// `onServerError` hears the status and API trace ID of every answer of 500 or above.
    /// `onTokenSent` hears every session token the client sends.
    /// `sendsOnce` sends each request that has a body one time, with no retry, unless it is a PUT.
    /// Every request then gets a new token.
    /// `transport` replaces URLSession in tests.
    public static func crosstune(
        origin: URL,
        userID: String,
        tokens: any TokenProvider,
        clientVersion: String,
        onUnauthorized: @escaping @Sendable () async -> Void,
        onAccountDeleted: @escaping @Sendable () async -> Void,
        onAccountCreated: @escaping @Sendable () async -> Void = {},
        onUpdateRequired: @escaping @Sendable () async -> Void = {},
        onServerError: @escaping @Sendable (Int, String?) async -> Void = { _, _ in },
        onTokenSent: @escaping @Sendable (String) -> Void = { _ in },
        sendsOnce: Bool = false,
        transport: any ClientTransport = URLSessionTransport.crosstune
    ) -> Client {
        crosstune(
            origin: origin, userID: userID, tokens: tokens, clientVersion: clientVersion,
            onUnauthorized: onUnauthorized, onAccountDeleted: onAccountDeleted, onAccountCreated: onAccountCreated,
            onUpdateRequired: onUpdateRequired, onServerError: onServerError, onTokenSent: onTokenSent,
            sendsOnce: sendsOnce, transport: transport, gatewayRetry: GatewayRetryMiddleware())
    }

    static func crosstune(
        origin: URL,
        userID: String,
        tokens: any TokenProvider,
        clientVersion: String,
        onUnauthorized: @escaping @Sendable () async -> Void,
        onAccountDeleted: @escaping @Sendable () async -> Void,
        onAccountCreated: @escaping @Sendable () async -> Void = {},
        onUpdateRequired: @escaping @Sendable () async -> Void = {},
        onServerError: @escaping @Sendable (Int, String?) async -> Void = { _, _ in },
        onTokenSent: @escaping @Sendable (String) -> Void = { _ in },
        sendsOnce: Bool = false,
        transport: any ClientTransport,
        gatewayRetry: GatewayRetryMiddleware
    ) -> Client {
        Client(
            serverURL: origin,
            configuration: .crosstune,
            transport: transport,
            // The first middleware is the outermost, so every gateway retry resends the request
            // auth already signed, and a 401 passes back out to auth's refresh. Account creation
            // sits outside the retries, so it reads only the response that came back last.
            middlewares: (sendsOnce ? [SendOnceMiddleware()] : []) + [
                AuthMiddleware(
                    userID: userID, tokens: sendsOnce ? FreshTokens(tokens: tokens) : tokens,
                    clientVersion: clientVersion, onUnauthorized: onUnauthorized,
                    onAccountDeleted: onAccountDeleted, onUpdateRequired: onUpdateRequired, onTokenSent: onTokenSent),
                AccountCreatedMiddleware(onAccountCreated: onAccountCreated),
                // Outside the retries, so only the answer after the last retry is reported.
                ServerErrorMiddleware(onServerError: onServerError),
                gatewayRetry,
            ] + (sendsOnce ? [SendCheckMiddleware()] : [])
        )
    }

    /// The API client that confirms an upload with the slot's token alone: the API's date format
    /// and gateway retries while the API wakes from sleep, and no session token, so a background
    /// wake never reads the signed-in session.
    /// `transport` replaces URLSession in tests.
    public static func tokenConfirm(
        origin: URL, transport: any ClientTransport = URLSessionTransport.crosstune
    ) -> Client {
        Client(
            serverURL: origin, configuration: .crosstune, transport: transport,
            middlewares: [GatewayRetryMiddleware()])
    }

    /// The API client for the public routes, which need no account: the API's date format, the
    /// client version and platform, and gateway retries while the API wakes from sleep. It
    /// carries no session token, so nothing it sends can be tied to an account.
    /// `onUpdateRequired` runs when the API refuses this build as too old.
    /// `sendsOnce` sends each request that has a body one time, with no retry, unless it is a PUT.
    /// `transport` replaces URLSession in tests.
    public static func crosstunePublic(
        origin: URL, clientVersion: String, onUpdateRequired: @escaping @Sendable () async -> Void = {},
        sendsOnce: Bool = false, transport: any ClientTransport = URLSessionTransport.crosstune
    ) -> Client {
        crosstunePublic(
            origin: origin, clientVersion: clientVersion, onUpdateRequired: onUpdateRequired, sendsOnce: sendsOnce,
            transport: transport, gatewayRetry: GatewayRetryMiddleware())
    }

    static func crosstunePublic(
        origin: URL, clientVersion: String, onUpdateRequired: @escaping @Sendable () async -> Void = {},
        sendsOnce: Bool, transport: any ClientTransport, gatewayRetry: GatewayRetryMiddleware
    ) -> Client {
        Client(
            serverURL: origin, configuration: .crosstune, transport: transport,
            middlewares: (sendsOnce ? [SendOnceMiddleware()] : []) + [
                PublicClientMiddleware(
                    version: ClientVersionHeaders(clientVersion: clientVersion, onUpdateRequired: onUpdateRequired)),
                gatewayRetry,
            ] + (sendsOnce ? [SendCheckMiddleware()] : []))
    }
}

/// Adds the client version and platform to every request, and reports a 426, which means the API
/// no longer accepts this build.
struct PublicClientMiddleware: ClientMiddleware {
    let version: ClientVersionHeaders

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let response = try await next(version.stamped(request), body, baseURL)
        _ = await version.reportsUpdateRequired(response)
        return response
    }
}

extension Client {
    /// The API client that asks about an account with a session token saved for it, which may have
    /// expired, so a device can learn about an account no one is signed in to. It sends `token` as it
    /// is and never asks for a fresh one, so a refusal is final. It carries the client version and
    /// platform, and retries while the API wakes from sleep.
    /// `onUpdateRequired` runs when the API refuses this build as too old.
    /// `transport` replaces URLSession in tests.
    public static func savedToken(
        origin: URL, token: String, clientVersion: String, onUpdateRequired: @escaping @Sendable () async -> Void = {},
        transport: any ClientTransport = URLSessionTransport.crosstune
    ) -> Client {
        Client(
            serverURL: origin, configuration: .crosstune, transport: transport,
            middlewares: [
                SavedTokenMiddleware(
                    token: token,
                    version: ClientVersionHeaders(clientVersion: clientVersion, onUpdateRequired: onUpdateRequired)),
                GatewayRetryMiddleware(),
            ])
    }
}

/// Signs every request with one saved session token, the client version, and the platform, and
/// reports a 426, which means the API no longer accepts this build.
struct SavedTokenMiddleware: ClientMiddleware {
    let token: String
    let version: ClientVersionHeaders

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var signed = version.stamped(request)
        signed.headerFields[.authorization] = "Bearer \(token)"
        let response = try await next(signed, body, baseURL)
        _ = await version.reportsUpdateRequired(response)
        return response
    }
}
