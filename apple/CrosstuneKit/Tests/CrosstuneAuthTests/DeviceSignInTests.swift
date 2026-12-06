import CrosstuneAPI
import CrosstuneRecording
import CrosstuneSync
@_spi(Testing) import CrosstuneTestSupport
import Foundation
import GRDB
import HTTPTypes
import OpenAPIRuntime
import Testing

@testable import CrosstuneAuth
@testable import CrosstuneStore

private let accountUserID = fakeUserID

/// The account's server: stores every change it is sent, and answers with the stored row, so a
/// copied row counts as accepted. A pull can fail until the test lets it through.
@MainActor
private final class AccountServer: SyncAPI {
    var failsPulls = false
    var failsPushes = false
    /// The rows the server refuses for good, as it refuses a row it finds invalid.
    var refusedIDs: Set<String> = []
    private(set) var pulls = 0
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
    /// Each account named to the purchase client, and each restore, in order.
    var purchaseCalls: [String] = []
    var sharedItemsMovedInto: [String] = []
    var movingSharedItemsFails = false
    var usersLeft: [String] = []
    /// The device catalog's binding each time it opened as the session's store, "unbound" for none.
    var bindingsAtOpen: [String] = []

    var restores: Int { purchaseCalls.count { $0 == "restore" } }
}

/// A person who used the app without an account signs in.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct DeviceSignInTests {
    let root = TemporaryRoot()
    let suite = TemporaryDefaults("device-sign-in")
    private let clerk = SettableClerk()
    private let server = AccountServer()
    private let log = AppLog()
    private let uploads = HookedUploads()

    /// - Parameter recover: Work to run on each store as it opens, as the app recovers captures.
    func launch(recover: @escaping @MainActor (CrosstuneStore) async -> Void = { _ in }) -> AccountSession {
        let (server, log) = (server, log)
        let session = AccountSession.forTesting(
            services: SessionServices(
                account: clerk, tokens: FixedToken(), transport: UnavailableTransport(), watchesNetwork: false,
                removeExports: {}, syncAPI: { _ in server }),
            remembered: RememberedUser(defaults: suite.defaults), root: root.url, uploads: uploads,
            storeOpened: { store in
                await recover(store)
                guard store.isDevice else { return }
                let bound = try? await store.meta(.deviceCatalogBoundUser, as: String.self)
                log.bindingsAtOpen.append(bound ?? "unbound")
            })
        session.identifyPurchases = { log.purchaseCalls.append("identify \($0)") }
        session.restorePurchases = {
            log.purchaseCalls.append("restore")
            return true
        }
        session.moveDeviceSharedItems = {
            log.sharedItemsMovedInto.append($0)
            return !log.movingSharedItemsFails
        }
        session.userLeft = { log.usersLeft.append($0) }
        session.signOutOfPurchases = { log.purchaseCalls.append("sign out") }
        session.sceneActivityChanged(isActive: true)
        return session
    }

    /// The device catalog with one tune, as a person who chose Start left it.
    /// - Parameter isRecording: Whether a recording is still being captured, which keeps the copy
    ///   from settling.
    /// - Parameter hasRecording: Whether the catalog holds a finished recording, not yet uploaded.
    func makeDeviceCatalog(
        boundTo boundUserID: String? = nil, bought: Bool = false, isRecording: Bool = false,
        hasRecording: Bool = false
    ) async throws {
        let device = try root.open(CrosstuneStore.deviceStoreID)
        try await device.write { writer in
            try writer.put(Tune(id: "device-tune", createdAt: noon, title: "Cluck Old Hen"))
            try writer.put(UserTune(id: "device-user-tune", createdAt: noon, tuneID: "device-tune", status: "learning"))
            if isRecording { try RecordingFile(id: "device-recording", localState: .capturing).insert(writer.db) }
            if hasRecording {
                try writer.put(Recording(id: "device-recording", createdAt: noon, tuneID: nil, source: "microphone"))
                try RecordingFile(
                    id: "device-recording", localState: .captured, fileName: "device-recording.m4a", bytes: 5
                ).insert(writer.db)
            }
        }
        if hasRecording {
            try Data("audio".utf8).write(to: device.audioFolder.appending(path: "device-recording.m4a"))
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
        #expect(log.sharedItemsMovedInto.first == accountUserID)
    }

    /// The device catalog's shared items go with it only once they are in the account.
    @Test func sharedItemsThatFailToMoveStay() async throws {
        try await makeDeviceCatalog()
        log.movingSharedItemsFails = true

        let session = try await signIn()

        try await eventually { !RememberedUser(defaults: suite.defaults).startedWithoutAccount }
        #expect(session.deviceCopy == nil)
        #expect(!deviceFolderExists())
        #expect(!log.sharedItemsMovedInto.isEmpty)
        #expect(log.usersLeft.isEmpty)
    }

    /// A purchase lands on whichever account RevenueCat holds, so an account's store names its user
    /// before anything for that store can buy.
    @Test func accountStoreNamesItsUserAsItOpens() async throws {
        clerk.user = ClerkAccountUser(id: accountUserID, createdAt: .distantPast)

        let session = launch()
        session.clerkUserChanged()
        session.phaseChanged()

        try await eventually { session.store?.userID == accountUserID }
        #expect(log.purchaseCalls == ["identify \(accountUserID)"])
    }

    @Test func bothWithTunesAsks() async throws {
        try await makeDeviceCatalog()
        try await makeAccountCatalog()

        let session = try await signIn()

        let counts = CatalogContentCounts(tunes: 1, recordings: 0, scans: 0)
        try await eventually { session.deviceSignIn == .choosing(device: counts, account: counts) }
        #expect(try await liveTuneIDs(try #require(session.store)) == ["account-tune"])
        #expect(log.sharedItemsMovedInto.isEmpty)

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
        // RevenueCat still holds the anonymous customer, and with it the purchase made on the device.
        #expect(log.purchaseCalls.isEmpty)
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

    @Test func anEditWhileCancelSignInEndsTheSessionKeepsTheAccountCatalog() async throws {
        try await makeDeviceCatalog()
        try await makeAccountCatalog()
        let session = try await signIn()
        try await eventually {
            if case .choosing = session.deviceSignIn { return true }
            return false
        }
        let account = try #require(session.store)
        clerk.holdsSignOut = true

        let cancel = Task { try await session.cancelSignIn() }
        try await eventually { clerk.isSigningOut }
        try await account.write { writer in try writer.put(Tune(title: "Sail Away Ladies")) }
        clerk.finishSignOut()
        try await cancel.value

        #expect(clerk.user == nil)
        #expect(accountFolderExists())
        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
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

        #expect(log.restores == 0)
        #expect(!deviceFolderExists())
        #expect(!RememberedUser(defaults: suite.defaults).startedWithoutAccount)
        #expect(session.deviceSignIn == .done)
        #expect(try await liveTuneIDs(try #require(session.store)) == ["account-tune"])
        #expect(log.usersLeft == [CrosstuneStore.deviceStoreID])
    }

    /// Naming the account to RevenueCat moves a purchase made without one into it, so neither
    /// happens before the choice.
    @Test func purchasesWaitForTheChoice() async throws {
        try await makeDeviceCatalog(bought: true)
        try await makeAccountCatalog()
        let session = try await signIn()
        try await eventually {
            if case .choosing = session.deviceSignIn { return true }
            return false
        }
        #expect(log.purchaseCalls.isEmpty)

        session.addDeviceTunes()

        try await eventually { !deviceFolderExists() }
        #expect(log.purchaseCalls == ["identify \(accountUserID)", "restore"])
    }

    @Test func pullLandingDuringCancelSignInCopiesNothing() async throws {
        try await makeDeviceCatalog(bought: true)
        server.failsPulls = true
        let session = try await signIn()
        try await eventually { server.pulls > 0 && session.deviceSignIn == .pulling }
        clerk.holdsSignOut = true

        let cancel = Task { try await session.cancelSignIn() }
        try await eventually { clerk.isSigningOut }
        server.failsPulls = false
        await session.syncEngine?.sync()
        await session.deviceCopy?.work?.value
        clerk.finishSignOut()
        try await cancel.value

        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
        let device = try #require(session.store)
        #expect(try await device.meta(.deviceCatalogBoundUser, as: String.self) == nil)
        #expect(try await liveTuneIDs(device) == ["device-tune"])
        #expect(log.purchaseCalls.isEmpty)
        #expect(server.pushes == 0)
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

    /// Sign-out opens the signed-out screens, and Start then opens an empty device catalog.
    @Test func signOutReturnsToWelcome() async throws {
        try await makeDeviceCatalog()
        let session = try await signIn()
        try await eventually { !deviceFolderExists() && session.deviceSignIn == nil }

        try await session.signOut()

        #expect(session.phase == .signedOut)
        #expect(log.purchaseCalls.last == "sign out")
        session.start()
        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
        #expect(try await liveTuneIDs(try #require(session.store)).isEmpty)
    }

    /// A device catalog bound to another account stays through the sign-out, and Start opens it.
    @Test func startAfterSignOutOpensTheDeviceCatalogThatStayed() async throws {
        try await makeDeviceCatalog(boundTo: "user_z")
        let session = try await signIn()
        try await eventually { session.store?.userID == accountUserID && session.deviceSignIn == nil }

        try await session.signOut()

        #expect(session.phase == .signedOut)
        #expect(!RememberedUser(defaults: suite.defaults).startedWithoutAccount)
        session.start()
        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
        #expect(try await liveTuneIDs(try #require(session.store)) == ["device-tune"])
    }

    /// The account's catalog holds what the copy gave it, which a later run would send again.
    @Test func anUnsettledCopyBlocksSignOut() async throws {
        try await makeDeviceCatalog(boundTo: accountUserID)
        server.failsPushes = true
        let session = try await signIn()
        try await eventually { session.deviceCopy?.hasCopied == true }
        await session.syncNow()

        await #expect(throws: AccountSession.LeaveError.unsyncedChanges) { try await session.signOut() }

        #expect(clerk.user?.id == accountUserID)
        #expect(accountFolderExists())
        #expect(deviceFolderExists())
    }

    /// A row the server refuses for good never settles the copy, and its file never uploads.
    /// Nothing the person does changes that, so neither holds them in. The device catalog keeps both.
    @Test func aRefusedCopiedRecordingAllowsSignOut() async throws {
        try await makeDeviceCatalog(boundTo: accountUserID, hasRecording: true)
        server.refusedIDs = ["device-recording"]
        let session = launchSignedIn()
        try await eventually { session.deviceCopy?.hasCopied == true }
        await session.syncNow()
        #expect(deviceFolderExists())

        try await session.signOut()

        #expect(session.phase == .signedOut)
        #expect(!accountFolderExists())
        let device = try deviceCatalog()
        #expect(device.tunes == 1)
        #expect(device.boundUserID == accountUserID)
    }

    /// A capture a crash cut short in the device catalog is finished before the copy reads it, so
    /// the copy settles.
    @Test func aLeftoverCaptureInTheDeviceCatalogIsRecoveredWhenTheCopyOpensIt() async throws {
        try await makeDeviceCatalog(boundTo: accountUserID, isRecording: true)

        let session = launchSignedIn(recover: { await Recorder.recoverLeftoverCaptures(in: $0) })

        // The copy can finish and end before a test sees it, so only its outcome is waited for.
        try await eventually { !deviceFolderExists() }
        withExtendedLifetime(session) {}
    }

    /// A first pull that cannot land never leaves the person waiting: the account's catalog shows
    /// with the update or sign-in prompt, and the device catalog stays as it was.
    @Test(arguments: [true, false])
    func aBlockedFirstPullStopsTheWait(updateRequired: Bool) async throws {
        try await makeDeviceCatalog()
        server.failsPulls = true
        let session = try await signIn()
        try await eventually { server.pulls > 0 && session.deviceSignIn == .pulling }

        if updateRequired {
            session.updateRequiredByServer()
        } else {
            session.sessionRejected(accountUserID)
        }

        #expect(session.deviceSignIn == nil)
        #expect(try await liveTuneIDs(try #require(session.store)).isEmpty)
        server.failsPulls = false
        await session.syncNow()
        await session.deviceCopy?.work?.value
        #expect(try await liveTuneIDs(try #require(session.store)).isEmpty)
        #expect(try await session.deviceCopy?.device?.meta(.deviceCatalogBoundUser, as: String.self) == nil)
    }

    /// Opens on the account, with Clerk already holding it, as a relaunch does.
    func launchSignedIn(recover: @escaping @MainActor (CrosstuneStore) async -> Void = { _ in }) -> AccountSession {
        clerk.user = ClerkAccountUser(id: accountUserID, createdAt: .distantPast)
        let session = launch(recover: recover)
        session.clerkUserChanged()
        session.phaseChanged()
        return session
    }

    /// A catalog this build cannot open still holds the copy's binding on disk, so whether the
    /// account holds its tunes is unknown.
    @Test func aBoundCatalogTheSessionCouldNotOpenBlocksSignOut() async throws {
        try await makeDeviceCatalog(boundTo: accountUserID)
        let device = try root.open(CrosstuneStore.deviceStoreID)
        try await device.setMeta(.deviceCatalogFormat, to: DeviceCatalog.formatVersion + 1)
        try device.close()
        let session = launchSignedIn()
        try await eventually { session.store?.userID == accountUserID && session.deviceSignIn == nil }
        await session.syncNow()
        #expect(session.deviceCopy == nil)

        await #expect(throws: AccountSession.LeaveError.deviceCatalogUnreadable) { try await session.signOut() }

        #expect(clerk.user?.id == accountUserID)
        #expect(deviceFolderExists())
    }

    /// A copy that settled holds the person in no longer when only the delete of the device catalog
    /// failed. The catalog's next open deletes it, so the next account never gets its tunes again.
    @Test func aSettledCopyWhoseDeleteFailedAllowsSignOut() async throws {
        try await makeDeviceCatalog(boundTo: accountUserID)
        try await makeAccountCatalog()
        // The device folder cannot move to the trash, so its delete fails.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.url.path)
        let session = launchSignedIn()
        // Waits on the session, never on the catalog's file: a second connection that opens the
        // catalog while the session opens it fails that open with "database is locked".
        try await eventually { !log.bindingsAtOpen.isEmpty && session.deviceCopy == nil }
        for work in session.storeWork(for: CrosstuneStore.deviceStoreID) { await work.value }
        #expect(try DeviceCatalog.copyState(root: root.url).isSettled)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.url.path)
        #expect(deviceFolderExists())

        try await session.signOut()

        #expect(session.phase == .signedOut)
        clerk.user = ClerkAccountUser(id: accountUserID, createdAt: .distantPast)
        session.clerkUserChanged()
        session.phaseChanged()
        try await eventually { session.store?.userID == accountUserID && !deviceFolderExists() }
        await session.syncNow()
        #expect(try await liveTuneIDs(try #require(session.store)).isEmpty)
    }

    /// An unreadable binding never holds the person in: the device folder stays either way.
    @Test func aCatalogWhoseBindingCannotBeReadAllowsSignOut() async throws {
        let folder = try CrosstuneStore.folder(for: CrosstuneStore.deviceStoreID, in: root.url)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not a database".utf8).write(to: folder.appending(path: CrosstuneStore.databaseFileName))
        let session = launchSignedIn()
        try await eventually { session.store?.userID == accountUserID && session.deviceSignIn == nil }
        await session.syncNow()

        try await session.signOut()

        #expect(session.phase == .signedOut)
        #expect(deviceFolderExists())
    }

    /// The copy's record went with the account's store, so the device's tunes wait for the next
    /// account rather than one that is gone.
    @Test(arguments: [false, true])
    func deletingTheAccountUnbindsTheDeviceCatalog(clerkFails: Bool) async throws {
        try await makeDeviceCatalog(boundTo: accountUserID, isRecording: true)
        let session = launchSignedIn()
        try await eventually { session.deviceCopy?.hasCopied == true }
        clerk.failsSignOut = clerkFails

        await session.accountDeletedElsewhere(accountUserID)

        #expect(session.phase == .signedOut)
        session.start()
        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
        let device = try #require(session.store)
        #expect(try await device.meta(.deviceCatalogBoundUser, as: String.self) == nil)
        #expect(try await liveTuneIDs(device) == ["device-tune"])
    }

    /// Start during the deletion opens the catalog only once it is unbound.
    @Test func startDuringTheDeletionOpensTheCatalogUnbound() async throws {
        try await makeDeviceCatalog(boundTo: accountUserID, isRecording: true)
        let session = launchSignedIn()
        try await eventually { session.deviceCopy?.hasCopied == true }
        // Runs after Clerk let go, while the deletion still drops the account's store.
        uploads.onCancelAll = { [weak session] in session?.start() }

        await session.accountDeletedElsewhere(accountUserID)

        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
        // The session's open reports in the background, after the copy's open reported the binding.
        try await eventually { log.bindingsAtOpen.last == "unbound" }
        #expect(try await liveTuneIDs(try #require(session.store)) == ["device-tune"])
    }
}
