import CrosstuneAPI
import CrosstuneAnalytics
import CrosstuneDiagnostics
import CrosstuneStore
import CrosstuneSync
@_spi(Testing) import CrosstuneTestSupport
import Foundation
import HTTPTypes
import OpenAPIRuntime

@testable import CrosstuneAuth

/// The user every fake here signs in as.
let fakeUserID = "user_a"

/// Clerk as a test sets it: loaded or not, with or without a user.
@MainActor
final class SettableClerk: ClerkAccount {
    var isLoaded = true
    var user: ClerkAccountUser?
    /// Holds each sign-out until ``finishSignOut()``.
    var holdsSignOut = false
    /// Fails each sign-out, keeping the user, as when Clerk cannot be reached.
    var failsSignOut = false
    private var signOutWaiter: CheckedContinuation<Void, Never>?

    var isSigningOut: Bool { signOutWaiter != nil }

    func signOut() async throws {
        if holdsSignOut { await withCheckedContinuation { signOutWaiter = $0 } }
        if failsSignOut { throw RequestFailed() }
        user = nil
    }

    func finishSignOut() {
        signOutWaiter?.resume()
        signOutWaiter = nil
    }
}

/// Hands out the token of ``fakeUserID``.
struct FixedToken: TokenProvider {
    func token(refresh: Bool) async throws -> String? { sessionToken(fakeUserID) }
}

/// Answers every API request as unavailable, so no test here reaches a network.
struct UnavailableTransport: ClientTransport {
    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        (HTTPResponse(status: .serviceUnavailable), nil)
    }
}

/// A request a fake failed on purpose.
struct RequestFailed: Error {}

extension AccountSession {
    /// A session on `services`, storing under `root`, with the origin and version every test here shares.
    static func forTesting(
        services: SessionServices, remembered: RememberedUser, root: URL, analytics: AnalyticsClient = .noop,
        diagnostics: DiagnosticsClient = .noop, uploads: any RecordingUploadTransport,
        storeOpened: @escaping @MainActor (CrosstuneStore) async -> Void = { _ in }
    ) -> AccountSession {
        AccountSession(
            services: services, apiOrigin: URL(string: "https://api.example.com")!, clientVersion: "0.7.0",
            storageOrigin: nil, remembered: remembered, storeRoot: root, analytics: analytics,
            diagnostics: diagnostics, deviceSettings: { [] }, assistiveTech: { nil }, uploads: uploads,
            holdBackgroundTime: NoBackgroundTimeHold.holder, storeOpened: storeOpened)
    }
}
