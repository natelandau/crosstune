import CrosstuneAPI
import CrosstuneStore
import CrosstuneSync
@_spi(Testing) import CrosstuneTestSupport
import Foundation
import GRDB
import HTTPTypes
import OpenAPIRuntime
import Testing

@testable import CrosstuneAuth

private let accountUserID = "user_a"

/// Clerk as a test sets it: loaded, with or without a user.
@MainActor
private final class SettableClerk: ClerkAccount {
    var isLoaded = true
    var user: ClerkAccountUser?

    func signOut() async throws { user = nil }
}

private struct TokenForUserA: TokenProvider {
    func token(refresh: Bool) async throws -> String? { sessionToken(accountUserID) }
}

/// Refuses every request, so nothing in these tests reaches a network.
private struct NoNetworkTransport: ClientTransport {
    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        (HTTPResponse(status: .serviceUnavailable), nil)
    }
}

private struct RequestFailed: Error {}

/// The account's server: stores every change it is sent, and answers with the stored row, so a
/// copied row counts as accepted. A pull can fail until the test lets it through.
@MainActor
private final class AccountServer: SyncAPI {
    var failsPulls = false
    var failsPushes = false
    private(set) var pulls = 0

    func push(_ changes: [Change]) async throws -> [PushResult] {
        if failsPushes { throw RequestFailed() }
        return changes.map { change in
            var row = change.data
            row?["id"] = .string(change.id)
            row?["updated_at"] = .string(change.updatedAt.iso)
            row?["deleted_at"] = .null
            row?["server_seq"] = .integer(1)
            return PushResult(
                table: change.table, id: change.id, status: .applied, row: change.op == .upsert ? row : nil)
        }
    }

    func pull(since: Int64) async throws -> PullPage {
        pulls += 1
        if failsPulls { throw RequestFailed() }
        return PullPage(rows: [], nextSince: since, hasMore: false)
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

/// What the app was asked to do for the device catalog, in order.
@MainActor
private final class AppLog {
    var restores = 0
    var copiedInto: [String] = []
    var usersLeft: [String] = []
}

/// A person who used the app without an account signs in.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct DeviceSignInTests {
    let root = TemporaryRoot()
    let suite = TemporaryDefaults("device-sign-in")
    private let clerk = SettableClerk()
    private let server = AccountServer()
    private let log = AppLog()

    func launch() -> AccountSession {
        let server = server
        let session = AccountSession(
            services: SessionServices(
                account: clerk, tokens: TokenForUserA(), transport: NoNetworkTransport(), watchesNetwork: false,
                removeExports: {}, syncAPI: { _ in server }),
            apiOrigin: URL(string: "https://api.example.com")!, clientVersion: "0.7.0", storageOrigin: nil,
            remembered: RememberedUser(defaults: suite.defaults), storeRoot: root.url, analytics: .noop,
            diagnostics: .noop, deviceSettings: { [] }, assistiveTech: { nil }, uploads: HookedUploads(),
            holdBackgroundTime: NoBackgroundTimeHold.holder, storeOpened: { _ in })
        let log = log
        session.restorePurchases = {
            log.restores += 1
            return true
        }
        session.deviceCatalogCopied = { log.copiedInto.append($0) }
        session.userLeft = { log.usersLeft.append($0) }
        session.sceneActivityChanged(isActive: true)
        return session
    }

    /// The device catalog with one tune, as a person who chose Start left it.
    func makeDeviceCatalog(boundTo boundUserID: String? = nil, bought: Bool = false) async throws {
        let device = try root.open(CrosstuneStore.deviceStoreID)
        try await device.write { writer in
            try writer.put(Tune(id: "device-tune", createdAt: noon, title: "Cluck Old Hen"))
            try writer.put(UserTune(id: "device-user-tune", createdAt: noon, tuneID: "device-tune", status: "learning"))
        }
        if let boundUserID { try await device.setMeta(.deviceCatalogBoundUser, to: boundUserID) }
        if bought { try await device.setMeta(.boughtWithoutAccount, to: true) }
        try device.close()
        RememberedUser(defaults: suite.defaults).startedWithoutAccount = true
    }

    /// The account's catalog on this device, holding one tune of its own.
    func makeAccountCatalog() async throws {
        let account = try root.open(accountUserID)
        try await account.write { writer in
            try writer.put(Tune(id: "account-tune", createdAt: noon, title: "Sally Goodin"))
            try writer.put(
                UserTune(id: "account-user-tune", createdAt: noon, tuneID: "account-tune", status: "learning"))
        }
        try account.close()
    }

    /// Opens on the device catalog, then signs in to the account.
    func signIn() async throws -> AccountSession {
        let session = launch()
        session.phaseChanged()
        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
        clerk.user = ClerkAccountUser(id: accountUserID, createdAt: .distantPast)
        session.clerkUserChanged()
        session.phaseChanged()
        return session
    }

    func deviceFolderExists() -> Bool { DeviceCatalog.exists(root: root.url) }

    func accountFolderExists() -> Bool {
        let folder = root.url.appending(path: accountUserID, directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
    }

    /// The device catalog as it is on disk, read from a store of its own.
    func deviceCatalog() throws -> (tunes: Int, boundUserID: String?) {
        let device = try root.open(CrosstuneStore.deviceStoreID)
        defer { try? device.close() }
        return try device.database.read { db in
            (try Tune.fetchCount(db), try MetaKey.deviceCatalogBoundUser.value(in: db, as: String.self))
        }
    }

    func liveTuneIDs(_ store: CrosstuneStore) async throws -> Set<String> {
        try await store.read { db in try String.fetchSet(db, sql: "SELECT id FROM tunes WHERE deleted_at IS NULL") }
    }

    @Test func failedFirstPullLeavesTheDeviceCatalog() async throws {
        try await makeDeviceCatalog()
        server.failsPulls = true

        let session = try await signIn()
        try await eventually { server.pulls > 0 }
        let account = try #require(session.store)

        #expect(session.deviceSignIn == .pulling)
        #expect(try await liveTuneIDs(account).isEmpty)
        #expect(deviceFolderExists())
        try await eventually { session.deviceCopy?.device != nil }
        #expect(try await session.deviceCopy?.device?.meta(.deviceCatalogBoundUser, as: String.self) == nil)
    }

    @Test func emptyAccountCopiesWithoutAsking() async throws {
        try await makeDeviceCatalog()

        let session = try await signIn()

        // Reported last, once the device catalog is gone.
        try await eventually { log.usersLeft == [CrosstuneStore.deviceStoreID] }
        #expect(!deviceFolderExists())
        let account = try #require(session.store)
        #expect(account.userID == accountUserID)
        #expect(try await liveTuneIDs(account) == ["device-tune"])
        #expect(session.deviceSignIn == nil)
        #expect(!RememberedUser(defaults: suite.defaults).startedWithoutAccount)
        #expect(log.copiedInto == [accountUserID])
    }

    @Test func bothWithTunesAsks() async throws {
        try await makeDeviceCatalog()
        try await makeAccountCatalog()

        let session = try await signIn()

        let counts = CatalogContentCounts(tunes: 1, recordings: 0, scans: 0)
        try await eventually { session.deviceSignIn == .choosing(device: counts, account: counts) }
        #expect(try await liveTuneIDs(try #require(session.store)) == ["account-tune"])
        #expect(log.copiedInto.isEmpty)

        session.addDeviceTunes()

        try await eventually { !deviceFolderExists() }
        #expect(try await liveTuneIDs(try #require(session.store)) == ["account-tune", "device-tune"])
    }

    @Test func cancelSignInLeavesTheDeviceCatalog() async throws {
        try await makeDeviceCatalog(bought: true)
        try await makeAccountCatalog()
        let session = try await signIn()
        try await eventually {
            if case .choosing = session.deviceSignIn { return true }
            return false
        }

        try await session.cancelSignIn()

        #expect(clerk.user == nil)
        #expect(session.phase == .device)
        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
        #expect(!accountFolderExists())
        #expect(log.usersLeft == [accountUserID])
        #expect(log.restores == 0)
        let device = try #require(session.store)
        #expect(try await liveTuneIDs(device) == ["device-tune"])
        #expect(try await device.meta(.deviceCatalogBoundUser, as: String.self) == nil)
    }

    /// As after an edit made offline, before the sign-in was confirmed.
    @Test func cancelSignInRefusesWhileTheAccountHoldsUnsentWork() async throws {
        try await makeDeviceCatalog()
        try await makeAccountCatalog()
        let session = try await signIn()
        try await eventually {
            if case .choosing = session.deviceSignIn { return true }
            return false
        }
        server.failsPushes = true
        let account = try #require(session.store)
        try await account.write { writer in try writer.put(Tune(title: "Sail Away Ladies")) }

        await #expect(throws: AccountSession.LeaveError.unsyncedChanges) { try await session.cancelSignIn() }

        #expect(clerk.user?.id == accountUserID)
        #expect(accountFolderExists())
        #expect(deviceFolderExists())
        #expect(log.usersLeft.isEmpty)
    }

    @Test func deleteFromThisDeviceDeletesTheDeviceCatalog() async throws {
        try await makeDeviceCatalog()
        try await makeAccountCatalog()
        let session = try await signIn()
        try await eventually {
            if case .choosing = session.deviceSignIn { return true }
            return false
        }

        await session.deleteDeviceTunes()

        #expect(!deviceFolderExists())
        #expect(!RememberedUser(defaults: suite.defaults).startedWithoutAccount)
        #expect(session.deviceSignIn == .done)
        #expect(try await liveTuneIDs(try #require(session.store)) == ["account-tune"])
        #expect(log.usersLeft == [CrosstuneStore.deviceStoreID])
    }

    @Test func restoreRunsOnlyAfterTheChoice() async throws {
        try await makeDeviceCatalog(bought: true)
        try await makeAccountCatalog()
        let session = try await signIn()
        try await eventually {
            if case .choosing = session.deviceSignIn { return true }
            return false
        }
        #expect(log.restores == 0)

        session.addDeviceTunes()

        try await eventually { log.restores == 1 }
        try await eventually { !deviceFolderExists() }
        #expect(log.restores == 1)
    }

    @Test func catalogBoundToAnotherAccountStays() async throws {
        try await makeDeviceCatalog(boundTo: "user_z")

        let session = try await signIn()

        try await eventually { session.store?.userID == accountUserID && session.deviceSignIn == nil }
        try await eventually { server.pulls > 0 }
        await session.syncEngine?.sync()
        #expect(try await liveTuneIDs(try #require(session.store)).isEmpty)
        #expect(deviceFolderExists())
        #expect(session.deviceCopy == nil)
        // The session holds the device catalog no longer, so it can be read from disk.
        let device = try deviceCatalog()
        #expect(device.tunes == 1)
        #expect(device.boundUserID == "user_z")
    }

    @Test func stoppedCopyContinuesOnLaunch() async throws {
        try await makeDeviceCatalog(boundTo: accountUserID)
        try await makeAccountCatalog()
        clerk.user = ClerkAccountUser(id: accountUserID, createdAt: .distantPast)

        let session = launch()
        session.clerkUserChanged()
        session.phaseChanged()

        try await eventually { !deviceFolderExists() }
        #expect(session.deviceSignIn == nil)
        #expect(try await liveTuneIDs(try #require(session.store)) == ["account-tune", "device-tune"])
    }
}
