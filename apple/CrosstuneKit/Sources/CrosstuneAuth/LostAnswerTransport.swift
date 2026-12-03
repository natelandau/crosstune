import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization

/// Notes whether a request's answer was lost, so a caller never reports that a change did not happen
/// when an attempt may have made it. The gateway retries hide all but the last answer.
final class LostAnswerTransport: ClientTransport {
    private let base: any ClientTransport
    private let hasLostAnswer = Mutex(false)

    /// Whether the gateway or a failing API, rather than a refusal, answered any request so far.
    var wasAnswerLost: Bool { hasLostAnswer.withLock { $0 } }

    init(base: any ClientTransport) {
        self.base = base
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let answer = try await base.send(request, body: body, baseURL: baseURL, operationID: operationID)
        if Self.isLost(answer.0) { hasLostAnswer.withLock { $0 = true } }
        return answer
    }

    /// The API raises its own 502 and 503, which carry a problem document, before anything commits.
    /// Every other server error can follow a change.
    private static func isLost(_ response: HTTPResponse) -> Bool {
        guard response.status.kind == .serverError else { return false }
        let isProblem = response.headerFields[.contentType]?.hasPrefix("application/problem+json") == true
        return !(isProblem && [502, 503].contains(response.status.code))
    }
}
