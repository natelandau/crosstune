import HTTPTypes
import OpenAPIRuntime

import struct Foundation.URL

/// Lets the body of a request be read one time only, so nothing after it can send the request
/// again: not the gateway retries, not the retry after a 401, and not URLSession when it loses a
/// connection. For requests that cost something each time, such as an AI read.
///
/// A request with no body only asks for something, and a PUT has the same result each time. Both
/// keep the retries.
struct SendOnceMiddleware: ClientMiddleware {
    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        guard let body, request.method != .put else { return try await next(request, body, baseURL) }
        let onePass = HTTPBody(body, length: body.length, iterationBehavior: .single)
        return try await next(request, onePass, baseURL)
    }
}

/// Fetches a new token for every request. A request that is sent once gets no second try with a
/// new token, so an expired cached one would look like an ended session.
struct FreshTokens: TokenProvider {
    let tokens: any TokenProvider

    func token(refresh: Bool) async throws -> String? {
        try await tokens.token(refresh: true)
    }
}
