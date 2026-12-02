import Foundation
import HTTPTypes
import OpenAPIRuntime

/// Reports every answer with a status of 500 or above, with the API's trace ID for the request
/// from `X-Trace-ID`, so a later error report can point at the API's event.
struct ServerErrorMiddleware: ClientMiddleware {
    static let traceIDHeader = HTTPField.Name("X-Trace-ID")!

    let onServerError: @Sendable (Int, String?) async -> Void

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let (response, responseBody) = try await next(request, body, baseURL)
        if response.status.code >= 500 {
            await onServerError(response.status.code, response.headerFields[Self.traceIDHeader])
        }
        return (response, responseBody)
    }
}
