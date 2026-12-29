import CrosstuneAPI
import Foundation
import OpenAPIRuntime

/// An answer of an import route, alike for the routes with an account and without one.
enum ImportAnswer<Body: Sendable>: Sendable {
    case ok(Body)
    case failed(status: Int, problem: Components.Schemas.Problem? = nil, retryAfter: String? = nil)
}

/// A request that gave no result.
struct FailedImportRequest: Error {
    /// An ``ImportFailure`` or a `CancellationError`, to throw to the caller.
    let error: any Error
    /// Whether the AI answered, so the read counts although it gave no tunes.
    var wasAnswered = false
}

/// Sends the requests of an import, waits when the API is busy, and names each failure.
struct ImportRequests: Sendable {
    enum Route: Sendable { case read, playlist, allowance }

    /// How many times one request waits for a busy API before it fails.
    private static let maxWaits = 3
    /// A request that would have to wait longer fails at once, as the person waits for it too.
    private static let longestWaitSeconds = 60

    let isOffline: @Sendable @MainActor () -> Bool
    let sleep: Sleeper

    /// As ``send(_:isAllowed:_:)``, for a request that uses no read counted on the device.
    func result<Body>(
        _ route: Route, _ request: @Sendable () async throws -> ImportAnswer<Body>
    ) async throws -> Body {
        do {
            return try await send(route, request)
        } catch {
            throw error.error
        }
    }

    /// Sends `request` until it gives an answer other than `wait`. Nothing else sends it again,
    /// because each read can use a free one. `isAllowed` is asked before each send, and a no fails the
    /// request with ``ImportFailure/notAllowed``.
    func send<Body>(
        _ route: Route, isAllowed: SendCheck.Question? = nil, _ request: @Sendable () async throws -> ImportAnswer<Body>
    ) async throws(FailedImportRequest) -> Body {
        if await isOffline() { throw FailedImportRequest(error: ImportFailure.offline) }
        var waits = 0
        while true {
            let answer: ImportAnswer<Body>
            do {
                try Task.checkCancellation()
                answer = try await SendCheck.asking(isAllowed) { try await request() }
            } catch {
                throw await failedRequest(route, error)
            }
            switch answer {
            case .ok(let body): return body
            case .failed(429, let problem, let retryAfter)
            where problem?.limit == .wait && waits < Self.maxWaits
                && Self.secondsToWait(retryAfter) <= Self.longestWaitSeconds:
                waits += 1
                do {
                    try await sleep(.seconds(Self.secondsToWait(retryAfter)))
                } catch {
                    throw FailedImportRequest(error: CancellationError())
                }
            case .failed(let status, let problem, _):
                throw FailedImportRequest(
                    error: Self.failure(route, status: status, problem: problem),
                    wasAnswered: ["refused", "unreadable"].contains(problem?.readFailure))
            }
        }
    }

    private static func secondsToWait(_ retryAfter: String?) -> Int {
        LiveSyncAPI.seconds(retryAfter) ?? SyncEngine.defaultRetryAfterSeconds
    }

    private static func failure(
        _ route: Route, status: Int, problem: Components.Schemas.Problem?
    ) -> ImportFailure {
        switch (route, status) {
        // The API no longer accepts this build, which the app shows as offline from now on
        case (_, 426): .offline
        case (_, 429):
            switch problem?.limit {
            case .free: .freeLimit
            case .day: .dailyLimit
            case .month: .monthlyLimit
            case .wait, nil: .other
            }
        case (.playlist, 404): .privatePlaylist
        case (.playlist, 503): .notConfigured
        case (.playlist, 504): .timedOut
        default:
            switch problem?.readFailure {
            case "refused": .refused
            case "unreadable": .unreadable
            case "timed_out": .timedOut
            case "not_configured": .notConfigured
            default: .other
            }
        }
    }

    /// Names an error that the client threw in place of an answer. The error itself holds what the
    /// person sent, so it goes no further than this.
    private func failedRequest(_ route: Route, _ error: any Error) async -> FailedImportRequest {
        let clientError = error as? ClientError
        let status = clientError?.response?.status.code
        // The API answered, and the answer was lost or could not be read
        let wasAnswered = route == .read && status == 200
        if Task.isCancelled { return FailedImportRequest(error: CancellationError(), wasAnswered: wasAnswered) }

        let cause = clientError?.underlyingError ?? error
        let failure: ImportFailure
        if cause is SendCheck.Refused {
            failure = .notAllowed
        } else if wasAnswered {
            failure = .unreadable
        } else if let urlError = cause as? URLError {
            // A lost network often shows first as a lost connection
            let hasNoNetwork = await isOffline()
            failure =
                switch urlError.code {
                case .notConnectedToInternet, .dataNotAllowed: .offline
                case _ where hasNoNetwork: .offline
                case let code where status == nil: .noResponse(isTimeout: code == .timedOut)
                // The API answered, and its answer was lost
                case .timedOut: .timedOut
                default: .other
                }
        } else {
            failure = status.map { Self.failure(route, status: $0, problem: nil) } ?? .other
        }
        return FailedImportRequest(error: failure, wasAnswered: wasAnswered)
    }
}

extension Client {
    func importRead(_ body: Components.Schemas.ReadRequest) async throws -> ImportAnswer<
        Components.Schemas.ReadResponse
    > {
        switch try await readV1ImportReadPost(body: .json(body)) {
        case .ok(let response): .ok(try response.body.json)
        case .unprocessableContent: .failed(status: 422)
        case .tooManyRequests(let response):
            .failed(
                status: 429, problem: try response.body.applicationProblemJson, retryAfter: response.headers.retryAfter)
        case .badGateway(let response): .failed(status: 502, problem: try response.body.applicationProblemJson)
        case .serviceUnavailable(let response): .failed(status: 503, problem: try response.body.applicationProblemJson)
        case .gatewayTimeout(let response): .failed(status: 504, problem: try response.body.applicationProblemJson)
        case .undocumented(let status, _): .failed(status: status)
        }
    }

    func publicImportRead(
        _ body: Components.Schemas.ReadRequest, installID: String
    ) async throws -> ImportAnswer<Components.Schemas.ReadResponse> {
        switch try await readV1PublicImportReadPost(headers: .init(xInstallID: installID), body: .json(body)) {
        case .ok(let response): .ok(try response.body.json)
        case .notFound: .failed(status: 404)
        case .unprocessableContent: .failed(status: 422)
        case .tooManyRequests(let response):
            .failed(
                status: 429, problem: try response.body.applicationProblemJson, retryAfter: response.headers.retryAfter)
        case .badGateway(let response): .failed(status: 502, problem: try response.body.applicationProblemJson)
        case .serviceUnavailable(let response): .failed(status: 503, problem: try response.body.applicationProblemJson)
        case .gatewayTimeout(let response): .failed(status: 504, problem: try response.body.applicationProblemJson)
        case .undocumented(let status, _): .failed(status: status)
        }
    }

    func importPlaylist(
        _ body: Components.Schemas.PlaylistRequest
    ) async throws -> ImportAnswer<Components.Schemas.PlaylistResponse> {
        switch try await playlistV1ImportPlaylistPost(body: .json(body)) {
        case .ok(let response): .ok(try response.body.json)
        case .notFound: .failed(status: 404)
        case .unprocessableContent: .failed(status: 422)
        case .tooManyRequests(let response):
            .failed(
                status: 429, problem: try response.body.applicationProblemJson, retryAfter: response.headers.retryAfter)
        case .badGateway: .failed(status: 502)
        case .serviceUnavailable: .failed(status: 503)
        case .gatewayTimeout: .failed(status: 504)
        case .undocumented(let status, _): .failed(status: status)
        }
    }

    func publicImportPlaylist(
        _ body: Components.Schemas.PlaylistRequest, installID: String
    ) async throws -> ImportAnswer<Components.Schemas.PlaylistResponse> {
        switch try await playlistV1PublicImportPlaylistPost(headers: .init(xInstallID: installID), body: .json(body)) {
        case .ok(let response): .ok(try response.body.json)
        case .notFound: .failed(status: 404)
        case .unprocessableContent: .failed(status: 422)
        case .tooManyRequests(let response):
            .failed(
                status: 429, problem: try response.body.applicationProblemJson, retryAfter: response.headers.retryAfter)
        case .badGateway: .failed(status: 502)
        case .serviceUnavailable: .failed(status: 503)
        case .gatewayTimeout: .failed(status: 504)
        case .undocumented(let status, _): .failed(status: status)
        }
    }

    func importAllowance() async throws -> ImportAnswer<Components.Schemas.ReadAllowance> {
        switch try await allowanceV1ImportAllowanceGet() {
        case .ok(let response): .ok(try response.body.json)
        case .unprocessableContent: .failed(status: 422)
        case .undocumented(let status, _): .failed(status: status)
        }
    }

    func publicImportAllowance(installID: String) async throws -> ImportAnswer<Components.Schemas.ReadAllowance> {
        switch try await allowanceV1PublicImportAllowanceGet(headers: .init(xInstallID: installID)) {
        case .ok(let response): .ok(try response.body.json)
        case .notFound: .failed(status: 404)
        case .unprocessableContent: .failed(status: 422)
        case .undocumented(let status, _): .failed(status: status)
        }
    }

    /// Gives the account the count of a device. The API keeps the higher of the two counts.
    func raiseImportAllowance(used: Int) async throws -> ImportAnswer<Components.Schemas.ReadAllowance> {
        switch try await raiseAllowanceV1ImportAllowancePut(body: .json(.init(used: used))) {
        case .ok(let response): .ok(try response.body.json)
        case .unprocessableContent: .failed(status: 422)
        case .tooManyRequests(let response):
            .failed(
                status: 429, problem: try response.body.applicationProblemJson, retryAfter: response.headers.retryAfter)
        case .undocumented(let status, _): .failed(status: status)
        }
    }
}
