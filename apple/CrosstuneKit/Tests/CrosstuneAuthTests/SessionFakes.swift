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

/// The account's server: stores every change it is sent, and answers with the stored row, so a
/// copied row counts as accepted. A pull can fail until the test lets it through.
@MainActor
final class AccountServer: SyncAPI {
    var failsPulls = false
    var failsPushes = false
    /// The rows the server refuses for good, as it refuses a row it finds invalid.
    var refusedIDs: Set<String> = []
    private(set) var pulls = 0
    /// Rows the next pull returns, as changes another device made.
    var rowsToPull: [PulledRow] = []
    private(set) var pushes = 0

    func push(_ changes: [Change]) async throws -> [PushResult] {
        if failsPushes { throw RequestFailed() }
        pushes += 1
        return changes.map { change in
            if refusedIDs.contains(change.id) {
                return PushResult(table: change.table, id: change.id, status: .invalid, reason: "invalid row", row: nil)
            }
            var row = change.data
            row?["id"] = .string(change.id)
            row?["updated_at"] = .string(change.updatedAt.iso)
            row?["deleted_at"] = .null
            row?["server_seq"] = .integer(1)
            // A field only the server writes, which a pushed recording never carries.
            if change.table == .recordings { row?["state"] = .string("pending_upload") }
            return PushResult(
                table: change.table, id: change.id, status: .applied, row: change.op == .upsert ? row : nil)
        }
    }

    func pull(since: Int64) async throws -> PullPage {
        pulls += 1
        if failsPulls { throw RequestFailed() }
        defer { rowsToPull = [] }
        return PullPage(rows: rowsToPull, nextSince: since + Int64(rowsToPull.count), hasMore: false)
    }

    func events(since: Int64) async throws -> EventsPage { EventsPage(rows: [], nextSince: since, hasMore: false) }
    func refreshBilling() async throws {}
    func account() async throws -> AccountSummary {
        AccountSummary(storage: StorageUsage(usedBytes: 0, quotaBytes: 0, maxFileBytes: 0))
    }
    func searchRecordings(q: String, providers: [String], country: String) async throws -> SearchResponse {
        SearchResponse(groups: [])
    }
    func requestUploadSlot(recordingID: String, bytes: Int64, contentType: String) async throws -> UploadSlot {
        throw URLError(.badURL)
    }
    func confirmUpload(recordingID: String, token: String) async throws { throw URLError(.badURL) }
    func downloadURL(recordingID: String) async throws -> DownloadURL { throw URLError(.badURL) }
    func peaksURL(recordingID: String) async throws -> PeaksURL { throw URLError(.badURL) }
    func retryRecording(recordingID: String) async throws { throw URLError(.badURL) }
    func scanUploadSlot(scanID: String, bytes: Int64) async throws -> SignedURL { throw URLError(.badURL) }
    func scanUploaded(scanID: String) async throws { throw URLError(.badURL) }
    func scanDownload(scanID: String) async throws -> SignedURL { throw URLError(.badURL) }
    func putObject(_ url: URL, file: URL, contentType: String) async throws { throw URLError(.badURL) }
    func getObject(_ url: URL, to destination: URL) async throws { throw URLError(.badURL) }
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
