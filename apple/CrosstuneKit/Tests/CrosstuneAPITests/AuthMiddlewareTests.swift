import CrosstuneTestSupport
import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing

@testable import CrosstuneAPI

/// Hands out numbered tokens of `user_a`, or of `users` in order, and records whether each call asked for a fresh one.
final class CountingTokens: TokenProvider {
    private let calls = Mutex<[Bool]>([])
    private let users: [String]?
    let signedIn: Bool

    init(signedIn: Bool = true, users: [String]? = nil) {
        self.signedIn = signedIn
        self.users = users
    }

    var refreshes: [Bool] { calls.withLock { $0 } }

    func token(refresh: Bool) async throws -> String? {
        let count = calls.withLock {
            $0.append(refresh)
            return $0.count
        }
        return signedIn ? sessionToken(users?[count - 1] ?? "user_a", id: count) : nil
    }
}

/// Answers with the given statuses in order and records every request it sees.
final class ScriptedServer: Sendable {
    private let state: Mutex<(statuses: [HTTPResponse.Status], seen: [HTTPRequest])>

    init(_ statuses: HTTPResponse.Status...) {
        state = Mutex((statuses, []))
    }

    var seen: [HTTPRequest] { state.withLock { $0.seen } }

    func next(_ request: HTTPRequest, _: HTTPBody?, _: URL) async throws -> (HTTPResponse, HTTPBody?) {
        let status = state.withLock {
            $0.seen.append(request)
            return $0.statuses.removeFirst()
        }
        return (HTTPResponse(status: status), nil)
    }
}

final class Flag: Sendable {
    private let raised = Mutex(false)
    var isRaised: Bool { raised.withLock { $0 } }
    func raise() { raised.withLock { $0 = true } }
}

let request = HTTPRequest(method: .get, scheme: "https", authority: "api.example.test", path: "/v1/me")
let baseURL = URL(string: "https://api.example.test")!

@Test(.timeLimit(.minutes(1))) func signsTheRequestWithTheTokenAndTheClientVersion() async throws {
    let server = ScriptedServer(.ok)
    let middleware = AuthMiddleware(userID: "user_a", tokens: CountingTokens(), clientVersion: "0.7.0")

    _ = try await middleware.intercept(request, body: nil, baseURL: baseURL, operationID: "me", next: server.next)

    let sent = try #require(server.seen.first)
    #expect(sent.headerFields[.authorization] == "Bearer \(sessionToken("user_a"))")
    #expect(sent.headerFields[HTTPField.Name("X-Client-Version")!] == "0.7.0")
}

@Test(.timeLimit(.minutes(1))) func sendsNothingWithoutASignedInUser() async throws {
    let server = ScriptedServer(.ok)
    let middleware = AuthMiddleware(userID: "user_a", tokens: CountingTokens(signedIn: false), clientVersion: "0.7.0")

    await #expect(throws: NotSignedIn()) {
        _ = try await middleware.intercept(request, body: nil, baseURL: baseURL, operationID: "me", next: server.next)
    }
    #expect(server.seen.isEmpty)
}

struct OpaqueToken: TokenProvider {
    func token(refresh: Bool) async throws -> String? { "opaque-token" }
}

@Test(
    .timeLimit(.minutes(1)),
    arguments: [
        (tokens: CountingTokens(users: ["user_b", "user_b"]) as any TokenProvider, sends: 0),
        (tokens: OpaqueToken(), sends: 0),
        (tokens: CountingTokens(users: ["user_a", "user_b"]), sends: 1),
    ])
func neverSendsATokenThatDoesNotNameTheUserTheRequestIsFor(tokens: any TokenProvider, sends: Int) async throws {
    let server = ScriptedServer(.unauthorized, .ok)
    let flag = Flag()
    let middleware = AuthMiddleware(
        userID: "user_a", tokens: tokens, clientVersion: "0.7.0", onUnauthorized: { flag.raise() })

    await #expect(throws: NotSignedIn()) {
        _ = try await middleware.intercept(request, body: nil, baseURL: baseURL, operationID: "me", next: server.next)
    }

    #expect(server.seen.count == sends)
    // The person signed in by then is not the one the API refused.
    #expect(flag.isRaised == false)
}

@Test(.timeLimit(.minutes(1))) func retriesAnUnauthorizedRequestOnceWithAFreshToken() async throws {
    let server = ScriptedServer(.unauthorized, .ok)
    let tokens = CountingTokens()
    let flag = Flag()
    let middleware = AuthMiddleware(
        userID: "user_a", tokens: tokens, clientVersion: "0.7.0", onUnauthorized: { flag.raise() })

    let (response, _) = try await middleware.intercept(
        request, body: nil, baseURL: baseURL, operationID: "me", next: server.next)

    #expect(response.status == .ok)
    #expect(tokens.refreshes == [false, true])
    #expect(
        server.seen.map { $0.headerFields[.authorization] }
            == [1, 2].map { "Bearer \(sessionToken("user_a", id: $0))" })
    #expect(flag.isRaised == false)
}

@Test(.timeLimit(.minutes(1))) func reportsASessionTheAPIKeepsRejecting() async throws {
    let server = ScriptedServer(.unauthorized, .unauthorized)
    let flag = Flag()
    let middleware = AuthMiddleware(
        userID: "user_a", tokens: CountingTokens(), clientVersion: "0.7.0", onUnauthorized: { flag.raise() })

    let (response, _) = try await middleware.intercept(
        request, body: nil, baseURL: baseURL, operationID: "me", next: server.next)

    #expect(response.status == .unauthorized)
    #expect(server.seen.count == 2)
    #expect(flag.isRaised)
}

@Test(.timeLimit(.minutes(1))) func doesNotResendABodyThatCanBeReadOnlyOnce() async throws {
    let server = ScriptedServer(.unauthorized)
    let flag = Flag()
    let middleware = AuthMiddleware(
        userID: "user_a", tokens: CountingTokens(), clientVersion: "0.7.0", onUnauthorized: { flag.raise() })
    let stream = AsyncStream<ArraySlice<UInt8>> { $0.finish() }
    let body = HTTPBody(stream, length: .unknown, iterationBehavior: .single)

    let (response, _) = try await middleware.intercept(
        request, body: body, baseURL: baseURL, operationID: "push", next: server.next)

    #expect(response.status == .unauthorized)
    #expect(server.seen.count == 1)
    #expect(flag.isRaised)
}

/// Answers every request with a 401 whose problem body has the given type.
func problemServer(type: String) -> @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?) {
    { _, _, _ in
        var response = HTTPResponse(status: .unauthorized)
        response.headerFields[.contentType] = "application/problem+json"
        let json = #"{"type":"\#(type)","title":"Unauthorized","status":401,"detail":"x"}"#
        return (response, HTTPBody(json))
    }
}

@Test(.timeLimit(.minutes(1))) func reportsADeletedAccountWithoutRetryingOrAskingForSignIn() async throws {
    let deleted = Counter()
    let rejected = Flag()
    let tokens = CountingTokens()
    let middleware = AuthMiddleware(
        userID: "user_a", tokens: tokens, clientVersion: "0.7.0",
        onUnauthorized: { rejected.raise() },
        onAccountDeleted: { deleted.increment() })

    let (response, body) = try await middleware.intercept(
        request, body: nil, baseURL: baseURL, operationID: "me",
        next: problemServer(type: AuthMiddleware.accountDeletedProblem))

    #expect(response.status == .unauthorized)
    #expect(deleted.count == 1)
    #expect(rejected.isRaised == false)
    #expect(tokens.refreshes == [false])
    // The body is handed on intact, so the generated client still decodes the problem.
    let text = try await String(collecting: try #require(body), upTo: 1024)
    #expect(text.contains(AuthMiddleware.accountDeletedProblem))
}

@Test(.timeLimit(.minutes(1))) func anOtherUnauthorizedProblemIsNotADeletedAccount() async throws {
    let deleted = Flag()
    let rejected = Flag()
    let middleware = AuthMiddleware(
        userID: "user_a", tokens: CountingTokens(), clientVersion: "0.7.0",
        onUnauthorized: { rejected.raise() }, onAccountDeleted: { deleted.raise() })

    _ = try await middleware.intercept(
        request, body: nil, baseURL: baseURL, operationID: "me", next: problemServer(type: "about:blank"))

    #expect(deleted.isRaised == false)
    #expect(rejected.isRaised)
}

struct StreamBroke: Error {}

@Test(.timeLimit(.minutes(1))) func anOversizedUnauthorizedBodyIsAPlainUnauthorizedAndStopsBeingRead() async throws {
    let chunkSize = 1024
    let chunkCount = AuthMiddleware.maxProblemBytes / chunkSize * 4
    let served = Mutex(0)
    let head = ArraySlice(#"{"type":"\#(AuthMiddleware.accountDeletedProblem)","#.utf8)
    let stream = AsyncStream<ArraySlice<UInt8>>(unfolding: {
        let index = served.withLock { count -> Int in
            count += 1
            return count
        }
        guard index <= chunkCount else { return nil }
        return index == 1 ? head : ArraySlice(repeating: UInt8(ascii: " "), count: chunkSize)
    })
    let body = HTTPBody(stream, length: .unknown, iterationBehavior: .single)

    let (response, accountDeleted) = await AuthMiddleware.readingProblem((HTTPResponse(status: .unauthorized), body))

    #expect(accountDeleted == false)
    #expect(response.0.status == .unauthorized)
    #expect(served.withLock { $0 } < chunkCount / 2)
}

@Test(.timeLimit(.minutes(1))) func anOversizedBodyOfKnownLengthIsNotRead() async throws {
    let body = HTTPBody(Data(count: AuthMiddleware.maxProblemBytes + 1))

    let (response, accountDeleted) = await AuthMiddleware.readingProblem((HTTPResponse(status: .unauthorized), body))

    #expect(accountDeleted == false)
    #expect(response.1 === body)
}

@Test(.timeLimit(.minutes(1))) func anUnreadableUnauthorizedBodyIsAPlainUnauthorized() async throws {
    let stream = AsyncThrowingStream<ArraySlice<UInt8>, any Error> { continuation in
        continuation.yield(ArraySlice(#"{"type":"#.utf8))
        continuation.finish(throwing: StreamBroke())
    }
    let body = HTTPBody(stream, length: .unknown, iterationBehavior: .single)

    let (response, accountDeleted) = await AuthMiddleware.readingProblem((HTTPResponse(status: .unauthorized), body))

    #expect(accountDeleted == false)
    #expect(response.0.status == .unauthorized)
}

final class Counter: Sendable {
    private let value = Mutex(0)
    var count: Int { value.withLock { $0 } }
    func increment() { value.withLock { $0 += 1 } }
}

@Test(.timeLimit(.minutes(1))) func signsRequestsWithThePlatform() async throws {
    let server = ScriptedServer(.ok)
    let middleware = AuthMiddleware(userID: "user_a", tokens: CountingTokens(), clientVersion: "0.7.0")

    _ = try await middleware.intercept(request, body: nil, baseURL: baseURL, operationID: "me", next: server.next)

    let sent = try #require(server.seen.first)
    #expect(sent.headerFields[HTTPField.Name("X-Client-Platform")!] == AuthMiddleware.platform)
}

@Test(.timeLimit(.minutes(1)), arguments: ["me", "searchLinks"])
func a426ReportsUpdateRequiredWithoutRetrying(operationID: String) async throws {
    let server = ScriptedServer(.upgradeRequired)
    let tokens = CountingTokens()
    let required = Counter()
    let rejected = Flag()
    let middleware = AuthMiddleware(
        userID: "user_a", tokens: tokens, clientVersion: "0.7.0",
        onUnauthorized: { rejected.raise() }, onUpdateRequired: { required.increment() })

    let (response, _) = try await middleware.intercept(
        request, body: nil, baseURL: baseURL, operationID: operationID, next: server.next)

    #expect(response.status == .upgradeRequired)
    #expect(server.seen.count == 1)
    #expect(required.count == 1)
    #expect(rejected.isRaised == false)
    #expect(tokens.refreshes == [false])
}

@Test(.timeLimit(.minutes(1))) func a426AfterAFreshTokenResendReportsUpdateRequired() async throws {
    let server = ScriptedServer(.unauthorized, .upgradeRequired)
    let required = Counter()
    let rejected = Flag()
    let middleware = AuthMiddleware(
        userID: "user_a", tokens: CountingTokens(), clientVersion: "0.7.0",
        onUnauthorized: { rejected.raise() }, onUpdateRequired: { required.increment() })

    let (response, _) = try await middleware.intercept(
        request, body: nil, baseURL: baseURL, operationID: "me", next: server.next)

    #expect(response.status == .upgradeRequired)
    #expect(server.seen.count == 2)
    #expect(required.count == 1)
    #expect(rejected.isRaised == false)
}
