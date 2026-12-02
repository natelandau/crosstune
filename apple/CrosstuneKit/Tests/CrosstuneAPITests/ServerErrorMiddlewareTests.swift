import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing

@testable import CrosstuneAPI

/// Records each server error the middleware reports.
final class ServerErrors: Sendable {
    private let reports = Mutex<[ServerErrorReport]>([])

    var all: [ServerErrorReport] { reports.withLock { $0 } }

    func record(_ status: Int, _ traceID: String?) async {
        reports.withLock { $0.append(ServerErrorReport(status: status, traceID: traceID)) }
    }
}

struct ServerErrorReport: Equatable {
    let status: Int
    let traceID: String?
}

private let traceID = String(repeating: "a", count: 32)

@Test(
    .timeLimit(.minutes(1)),
    arguments: [
        (500, traceID, [ServerErrorReport(status: 500, traceID: traceID)]),
        (503, nil, [ServerErrorReport(status: 503, traceID: nil)]),
        (404, traceID, []),
        (200, traceID, []),
    ] as [(Int, String?, [ServerErrorReport])])
func reportsOnlyServerErrors(status: Int, header: String?, expected: [ServerErrorReport]) async throws {
    var fields = HTTPFields()
    if let header { fields[ServerErrorMiddleware.traceIDHeader] = header }
    let sent = HTTPResponse(status: .init(code: status), headerFields: fields)
    let errors = ServerErrors()
    let middleware = ServerErrorMiddleware(onServerError: errors.record)

    let (received, _) = try await middleware.intercept(
        request, body: nil, baseURL: baseURL, operationID: "push", next: ResponseServer(sent).next)

    #expect(received.status.code == status)
    #expect(errors.all == expected)
}
