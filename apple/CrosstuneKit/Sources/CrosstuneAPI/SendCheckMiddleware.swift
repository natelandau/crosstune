import HTTPTypes
import OpenAPIRuntime

import struct Foundation.URL

/// A question to answer right before a request goes out, for content that the person can stop the
/// app from sending at any time.
public enum SendCheck {
    public typealias Question = @Sendable () async -> Bool

    /// Thrown in place of a request whose question was answered with no. The request was not sent.
    public struct Refused: Error {}

    @TaskLocal static var question: Question?

    /// Asks `question` before every request that `work` sends with a client that sends once.
    nonisolated(nonsending) public static func asking<Value>(
        _ question: Question?, _ work: nonisolated(nonsending) () async throws -> Value
    ) async throws -> Value {
        try await $question.withValue(question, operation: work)
    }
}

/// Asks the question of ``SendCheck``. It is the last middleware, so nothing that takes time, such
/// as the wait for a session token, comes between the answer and the request.
struct SendCheckMiddleware: ClientMiddleware {
    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        if let question = SendCheck.question {
            guard await question() else { throw SendCheck.Refused() }
            try Task.checkCancellation()
        }
        return try await next(request, body, baseURL)
    }
}
