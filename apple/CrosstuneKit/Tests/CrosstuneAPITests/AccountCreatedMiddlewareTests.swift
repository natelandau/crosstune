import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing

@testable import CrosstuneAPI

/// Counts the accounts the middleware reports.
final class AccountCreatedReports: Sendable {
    private let reports = Mutex(0)

    var count: Int { reports.withLock { $0 } }

    func record() async {
        reports.withLock { $0 += 1 }
    }
}

/// Answers with the given responses in order.
final class ResponseServer: Sendable {
    private let responses: Mutex<[HTTPResponse]>

    init(_ responses: HTTPResponse...) {
        self.responses = Mutex(responses)
    }

    func next(_: HTTPRequest, _: HTTPBody?, _: URL) async throws -> (HTTPResponse, HTTPBody?) {
        (responses.withLock { $0.removeFirst() }, nil)
    }
}

private func response(_ status: HTTPResponse.Status = .ok, accountCreated: String?) -> HTTPResponse {
    var fields = HTTPFields()
    if let accountCreated { fields[HTTPField.Name("X-Account-Created")!] = accountCreated }
    return HTTPResponse(status: status, headerFields: fields)
}

private func intercept(_ sent: HTTPResponse, reports: AccountCreatedReports) async throws -> HTTPResponse {
    let middleware = AccountCreatedMiddleware(onAccountCreated: reports.record)
    let (received, _) = try await middleware.intercept(
        request, body: nil, baseURL: baseURL, operationID: "me", next: ResponseServer(sent).next)
    return received
}

@Test(.timeLimit(.minutes(1)), arguments: ["free", "comp"])
func reportsANewAccount(_ value: String) async throws {
    let reports = AccountCreatedReports()
    _ = try await intercept(response(accountCreated: value), reports: reports)
    #expect(reports.count == 1)
}

@Test(.timeLimit(.minutes(1)), arguments: [nil, "", "yes", "Free", "trial"])
func reportsNothingWithoutAKnownValue(_ value: String?) async throws {
    let reports = AccountCreatedReports()
    _ = try await intercept(response(accountCreated: value), reports: reports)
    #expect(reports.count == 0)
}

@Test(.timeLimit(.minutes(1))) func passesTheResponseThroughUnchanged() async throws {
    let sent = response(.created, accountCreated: "free")
    let received = try await intercept(sent, reports: AccountCreatedReports())
    #expect(received == sent)
}

@Test(.timeLimit(.minutes(1))) func crosstuneClientReadsTheResponseAfterAGatewayRetry() async throws {
    let server = ResponseServer(
        response(.badGateway, accountCreated: "free"), response(.noContent, accountCreated: "comp"))
    let reports = AccountCreatedReports()
    let client = Client.crosstune(
        origin: baseURL, userID: "user_a", tokens: CountingTokens(), clientVersion: "0.7.0", onUnauthorized: {},
        onAccountDeleted: {}, onAccountCreated: reports.record, transport: ResponseTransport(server: server),
        gatewayRetry: GatewayRetryMiddleware(sleep: RecordingSleep().sleep))

    _ = try await client.deleteMeV1MeDelete()

    #expect(reports.count == 1)
}

/// Sends every request to a server of scripted responses, in place of URLSession.
private struct ResponseTransport: ClientTransport {
    let server: ResponseServer

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        try await server.next(request, body, baseURL)
    }
}
