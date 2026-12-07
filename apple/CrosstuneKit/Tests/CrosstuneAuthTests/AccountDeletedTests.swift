import CrosstuneAPI
import CrosstuneRecording
import CrosstuneStore
@_spi(Testing) import CrosstuneTestSupport
import Foundation
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing

@testable import CrosstuneAuth

/// How the API answers the deleted check in a test.
enum StatusAnswer: Sendable, CustomTestStringConvertible {
    case deleted(Bool)
    case status(HTTPResponse.Status)
    case unreachable
    case unreadableBody

    var testDescription: String {
        switch self {
        case .deleted(let deleted): "deleted: \(deleted)"
        case .status(let status): "status \(status.code)"
        case .unreachable: "unreachable"
        case .unreadableBody: "unreadable body"
        }
    }
}

/// Answers every request with one ``StatusAnswer``, and records the bearer token of each.
final class StatusTransport: ClientTransport {
    private let answer: StatusAnswer
    private let sent = Mutex<[String]>([])

    init(_ answer: StatusAnswer) {
        self.answer = answer
    }

    var tokensSent: [String] { sent.withLock { $0 } }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let token = request.headerFields[.authorization].map { String($0.dropFirst("Bearer ".count)) } ?? ""
        sent.withLock { $0.append(token) }
        let json: HTTPFields = [.contentType: "application/json"]
        switch answer {
        case .deleted(let deleted):
            return (HTTPResponse(status: .ok, headerFields: json), HTTPBody(#"{"deleted":\#(deleted)}"#))
        case .status(let status):
            let problem = #"{"type":"about:blank","title":"x","status":\#(status.code),"detail":"x"}"#
            return (
                HTTPResponse(status: status, headerFields: [.contentType: "application/problem+json"]),
                HTTPBody(problem)
            )
        case .unreachable:
            throw URLError(.notConnectedToInternet)
        case .unreadableBody:
            return (HTTPResponse(status: .ok, headerFields: json), HTTPBody(#"{"deleted":"maybe"}"#))
        }
    }
}

/// The account-deleted screen's data, and the check that finds a deleted account while no one is
/// signed in to it.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct AccountDeletedTests {
    let root = TemporaryRoot()
    let suite = TemporaryDefaults("account-deleted")
    private let clerk = SettableClerk()
    private let server = AccountServer()
    private let tokens = InMemorySessionTokens()

    func launch(
        transport: any ClientTransport = UnavailableTransport(),
        storeOpened: @escaping @MainActor (CrosstuneStore) async -> Void = { _ in }
    ) -> AccountSession {
        let server = server
        let session = AccountSession.forTesting(
            services: SessionServices(
                account: clerk, tokens: FixedToken(), savedTokens: tokens,
                ownerCheck: FixedDeviceOwnerCheck(answer: true), transport: transport,
                watchesNetwork: false, removeExports: {}, syncAPI: { _ in server }),
            remembered: RememberedUser(defaults: suite.defaults), root: root.url, uploads: HookedUploads(),
            storeOpened: storeOpened)
        session.sceneActivityChanged(isActive: true)
        return session
    }

    func signIn(_ session: AccountSession) async throws -> CrosstuneStore {
        clerk.user = ClerkAccountUser(id: fakeUserID, createdAt: .distantPast)
        session.clerkUserChanged()
        session.phaseChanged()
        try await eventually { session.store?.userID == fakeUserID }
        return try #require(session.store)
    }

    let origin = URL(string: "https://api.example.com")!

    func folderExists(_ userID: String) -> Bool {
        FileManager.default.fileExists(atPath: root.url.appending(path: userID).path(percentEncoded: false))
    }

    /// A folder this device kept for `userID`, with the session token saved for it.
    func keepFolder(of userID: String, token: String? = nil) throws {
        try root.open(userID).close()
        if let token { try tokens.save(token, for: userID) }
    }

    /// The deletion reaches this device while the account is signed in, or after Clerk let go of
    /// it. Either way nothing is removed: the folder waits, marked, behind the screen, even with
    /// nothing in it the server lacked.
    @Test(arguments: [false, true])
    func aDeletedAccountKeepsItsFolderBehindTheScreen(clerkLetGoFirst: Bool) async throws {
        let session = launch()
        let store = try await signIn(session)
        if clerkLetGoFirst {
            clerk.user = nil
            session.clerkUserChanged()
            session.phaseChanged()
            try await eventually { store.isClosed }
        }

        await session.accountDeletedElsewhere(fakeUserID)

        #expect(session.phase == .signedOut)
        #expect(session.accountDeletedScreenUserID == fakeUserID)
        // No account is left to sign back in to.
        #expect(session.signedOutThisLaunch == false)
        try await eventually { store.isClosed }
        #expect(try CrosstuneStore.accountDeletedAt(userID: fakeUserID, root: root.url) != nil)
        // A later sign-in's sweep keeps it too, while it clears a folder that holds nothing.
        try keepFolder(of: "user_c")
        clerk.user = ClerkAccountUser(id: "user_b", createdAt: .distantPast)
        session.clerkUserChanged()
        session.phaseChanged()
        try await eventually { !folderExists("user_c") }
        #expect(session.accountDeletedScreenUserID == nil)
        #expect(folderExists(fakeUserID))
    }

    /// Close leaves the screen for the signed-out page, so another person can sign in. The folder
    /// stays marked, so the page's notice and Review still reach it.
    @Test func closingTheScreenKeepsTheDeletedAccountsFolder() async throws {
        let session = launch()
        let store = try await signIn(session)
        await session.accountDeletedElsewhere(fakeUserID)
        try await eventually { store.isClosed }

        session.closeAccountDeletedScreen()

        #expect(session.accountDeletedScreenUserID == nil)
        #expect(session.phase == .signedOut)
        // Once the store's close ends, the folder is no longer in use.
        try await eventually {
            await session.keptAccounts() == [KeptAccounts.Account(userID: fakeUserID, isDeleted: true)]
        }
    }

    /// A report for a user other than the one this launch signed out keeps and marks their folder,
    /// but shows no screen for an account the person did not just leave.
    @Test func aDeletionReportForAnotherSignedOutUserMarksTheFolderWithoutTheScreen() async throws {
        let session = launch()
        let store = try await signIn(session)
        clerk.user = nil
        session.clerkUserChanged()
        session.phaseChanged()
        try await eventually { store.isClosed }
        try keepFolder(of: "user_d")

        await session.accountDeletedElsewhere("user_d")

        #expect(session.accountDeletedScreenUserID == nil)
        #expect(try CrosstuneStore.accountDeletedAt(userID: "user_d", root: root.url) != nil)
    }

    /// A mark that did not land waits for the store's open and tries again, unless a sign-out of
    /// the user has begun leaving: that sign-out waits on the mark, and the open on the sign-out.
    @Test(arguments: [
        (CrosstuneStore.DeletedMarkWrite?.none, false, true),
        (.written, false, false),
        (.noDatabase, false, true),
        (.noMetaTable, false, true),
        (.noDatabase, true, false),
        (.noMetaTable, true, false),
        (nil, true, false),
    ])
    func aMarkTriesAgainAfterTheOpenUnlessASignOutIsLeaving(
        first: CrosstuneStore.DeletedMarkWrite?, isSigningOut: Bool, marksAgain: Bool
    ) {
        #expect(AccountSession.marksAgainAfterOpen(first: first, isSigningOut: isSigningOut) == marksAgain)
    }

    /// A kept folder gets the recovery every store gets on opening, before its writes lock, so a
    /// capture a crash cut short is finished and listed rather than removed unseen.
    @Test func aKeptStoreIsRecoveredBeforeItIsListed() async throws {
        try keepFolder(of: "user_d")
        let session = launch(storeOpened: { store in
            try? Data([1]).write(to: store.audioFolder.appending(path: "cut.m4a"))
            try? await store.write { writer in
                try RecordingFile(id: "cut", localState: .captured, fileName: "cut.m4a").insert(writer.db)
            }
        })

        let store = try #require(try await session.openKeptStore(of: "user_d") { _ in })
        defer { try? session.closeKeptStore(store) }

        #expect(try await store.listAudioOnDevice().map(\.id) == ["cut"])
    }

    /// Kept data is in use while its user is signed in, or while their store is open or still
    /// opening, which no removal may move the folder under.
    @Test(arguments: [
        (
            AccountSession.Phase.signedIn(userID: "user_d", confirmed: true), String?.none, String?.none,
            AccountSession.KeptDataInUse?.some(.signedIn(userID: "user_d"))
        ),
        (.signedOut, "user_d", nil, .storeInUse(userID: "user_d")),
        (.signedOut, nil, "user_d", .storeInUse(userID: "user_d")),
        (.signedIn(userID: "user_b", confirmed: true), "user_b", "user_c", nil),
    ])
    func keptDataInUseIsRefused(
        phase: AccountSession.Phase, open: String?, opening: String?, refusal: AccountSession.KeptDataInUse?
    ) {
        #expect(
            AccountSession.keptDataInUseRefusal(of: "user_d", phase: phase, openUserID: open, opening: opening)
                == refusal)
    }

    /// Holds every caller of ``wait()`` until ``open()``, so a test can hold one open while another starts.
    @MainActor private final class Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var opened = false

        func wait() async {
            guard !opened else { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func open() {
            opened = true
            for continuation in waiting { continuation.resume() }
            waiting = []
        }
    }

    /// Two screens can open one kept store at once. Each open recovers the captures a crash left,
    /// so the second waits for the first, and neither deletes the audio the other saved.
    @Test func twoScreensOpeningOneKeptStoreRecoverItOneAtATime() async throws {
        let kept = try root.open("user_d")
        // Recovery takes only a capture named as a recording ID.
        let id = UUID().uuidString.lowercased()
        try writeTone(to: kept.audioFolder.appending(path: CaptureFiles.captureName(id)), seconds: 1)
        try kept.close()
        let gate = Gate()
        var running = 0
        var mostAtOnce = 0
        let session = launch(storeOpened: { store in
            running += 1
            mostAtOnce = max(mostAtOnce, running)
            await gate.wait()
            await Recorder.recoverLeftoverCaptures(in: store)
            running -= 1
        })

        let first = Task { try await session.openKeptStore(of: "user_d") { _ in } }
        try await eventually { running == 1 }
        let second = Task { try await session.openKeptStore(of: "user_d") { _ in } }
        try await eventually { session.keptOpensUnderWay(of: "user_d") == 2 }
        gate.open()
        let stores = try [#require(try await first.value), #require(try await second.value)]
        defer { for store in stores { try? session.closeKeptStore(store) } }

        #expect(mostAtOnce == 1)
        let listed = try await stores[1].listAudioOnDevice()
        #expect(listed.map(\.id) == [id])
        #expect(
            FileManager.default.fileExists(
                atPath: stores[1].audioFolder.appending(path: CaptureFiles.finishedName(id)).path(percentEncoded: false)
            ))
    }

    /// A kept store's open that starts while the sign-in sweep clears its folder waits for the
    /// clear, so the folder never moves to trash under the open store.
    @Test func aKeptStoreOpenWaitsForAFolderClearUnderWay() async throws {
        try keepFolder(of: "user_d")
        let gate = Gate()
        let session = launch()
        let root = root.url
        session.folderClearStarted(
            "user_d",
            Task {
                await gate.wait()
                _ = try? CrosstuneStore.clear(userID: "user_d", root: root, consent: .personConfirmed)
            })

        let opening = Task { try await session.openKeptStore(of: "user_d") { _ in } }
        try await Task.sleep(for: .milliseconds(200))
        gate.open()
        let store = try await opening.value
        if let store { try? session.closeKeptStore(store) }

        #expect(store == nil)
    }

    /// A removal another screen asks for while this screen's store still opens waits for the open,
    /// then closes that store too, so the screen leaves rather than showing an emptied folder.
    @Test func removingKeptDataWaitsForAStoreStillOpening() async throws {
        try keepFolder(of: "user_d")
        let gate = Gate()
        var entered = false
        let session = launch(storeOpened: { _ in
            entered = true
            await gate.wait()
        })
        var told: [Bool] = []
        let opening = Task { try await session.openKeptStore(of: "user_d") { told.append($0) } }
        try await eventually { entered }

        let removal = Task { try await session.removeKeptData(of: "user_d") }
        gate.open()
        try await removal.value
        let store = try #require(try await opening.value)

        #expect(!folderExists("user_d"))
        #expect(store.isClosed)
        #expect(told == [true])
    }

    /// Two windows can each show the screen: a delete in one closes the other's store before the
    /// folder goes, and tells that screen the data is gone so it leaves.
    @Test func removingKeptDataClosesTheStoreAnotherScreenHolds() async throws {
        let session = launch()
        try keepFolder(of: "user_d")
        var told: [Bool] = []
        let first = try #require(try await session.openKeptStore(of: "user_d") { _ in })
        let second = try #require(try await session.openKeptStore(of: "user_d") { told.append($0) })
        try session.closeKeptStore(first)

        try await session.removeKeptData(of: "user_d")

        #expect(!folderExists("user_d"))
        #expect(second.isClosed)
        #expect(told == [true])
        // The other screen leaving afterward closes nothing a second time.
        try session.closeKeptStore(second)
    }

    /// The deleted check reads only what the server said: anything short of "deleted" leaves the
    /// folder as it is, and a refused token is never sent twice.
    @Test(arguments: [
        (StatusAnswer.deleted(true), true), (.deleted(false), false), (.status(.unauthorized), false),
        (.status(.tooManyRequests), false), (.unreachable, false), (.unreadableBody, false),
    ])
    func theCheckMarksOnlyAnAccountTheServerDeleted(answer: StatusAnswer, marked: Bool) async throws {
        try keepFolder(of: "user_b", token: sessionToken("user_b"))
        let transport = StatusTransport(answer)

        await KeptAccounts.check(
            api: LiveAccountStatus(origin: origin, clientVersion: "0.7.0", transport: transport), tokens: tokens,
            root: root.url)

        #expect(transport.tokensSent == [sessionToken("user_b")])
        #expect((try CrosstuneStore.accountDeletedAt(userID: "user_b", root: root.url) != nil) == marked)
        #expect(KeptAccounts.list(root: root.url) == [KeptAccounts.Account(userID: "user_b", isDeleted: marked)])
    }

    /// No saved token, an answer already given, or an account in use: nothing to ask.
    @Test func theCheckAsksNothingItNeedNotAsk() async throws {
        try keepFolder(of: "user_b")
        try keepFolder(of: "user_c", token: sessionToken("user_c"))
        try CrosstuneStore.markAccountDeleted(userID: "user_c", root: root.url)
        try keepFolder(of: "user_d", token: sessionToken("user_d"))
        let transport = StatusTransport(.deleted(true))

        await KeptAccounts.check(
            api: LiveAccountStatus(origin: origin, clientVersion: "0.7.0", transport: transport), tokens: tokens,
            root: root.url, except: ["user_d"])

        #expect(transport.tokensSent.isEmpty)
        #expect(try CrosstuneStore.accountDeletedAt(userID: "user_d", root: root.url) == nil)
    }

    enum Sweep: CaseIterable {
        case deletedCheck, signInCleanup
    }

    /// A folder a screen holds open is left as the screen shows it by every check and cleanup that
    /// runs over all kept folders.
    @Test(arguments: Sweep.allCases)
    func aSweepLeavesAFolderAScreenHolds(_ sweep: Sweep) async throws {
        try keepFolder(of: "user_d", token: sessionToken("user_d"))
        try keepFolder(of: "user_e", token: sessionToken("user_e"))
        let transport = StatusTransport(.deleted(true))
        let session = launch(transport: transport)
        let held = try #require(try await session.openKeptStore(of: "user_d") { _ in })
        defer { try? session.closeKeptStore(held) }

        switch sweep {
        case .deletedCheck:
            await session.checkKeptAccounts()
            #expect(transport.tokensSent == [sessionToken("user_e")])
            #expect(try CrosstuneStore.accountDeletedAt(userID: "user_d", root: root.url) == nil)
        case .signInCleanup:
            _ = try await signIn(session)
            // One pass decides every folder, so once the other is gone this one was passed over.
            try await eventually { !folderExists("user_e") }
            #expect(folderExists("user_d"))
        }
    }

    /// The deleted account's copy of the device catalog never resumes, so its tunes wait for the
    /// next account.
    @Test func theSessionsCheckUnbindsTheDeviceCatalogOfADeletedAccount() async throws {
        try keepFolder(of: "user_b", token: sessionToken("user_b"))
        let device = try root.open(CrosstuneStore.deviceStoreID)
        try await device.setMeta(.deviceCatalogBoundUser, to: "user_b")
        try device.close()
        let session = launch(transport: StatusTransport(.deleted(true)))

        await session.checkKeptAccounts()

        #expect(try CrosstuneStore.accountDeletedAt(userID: "user_b", root: root.url) != nil)
        try await eventually { try DeviceCatalog.boundUser(root: root.url) == nil }
    }
}
