import CrosstuneAPI
import CrosstuneStore
import CrosstuneSync
@_spi(Testing) import CrosstuneTestSupport
import Foundation
import GRDB
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing

@testable import CrosstuneAuth

/// Holds the person a test signs in, and runs `onSignOut` as Clerk's request.
@MainActor
private final class FakeAccount: ClerkAccount {
    let isLoaded = true
    var user: ClerkAccountUser?
    var onSignOut: () async throws -> Void = {}

    func signOut() async throws { try await onSignOut() }
}

/// Hands out the token of `userID`, as Clerk does for whoever is signed in. Nil keeps the engine
/// from sending anything.
private final class CurrentUserTokens: TokenProvider {
    private let current = Mutex<String?>(nil)

    var userID: String? {
        get { current.withLock { $0 } }
        set { current.withLock { $0 = newValue } }
    }

    func token(refresh: Bool) async throws -> String? {
        guard let userID else { throw URLError(.userAuthenticationRequired) }
        return sessionToken(userID)
    }
}

/// Records the user of every request, and runs `onRequest` before it answers with a 401. A gateway
/// timeout answers the first request instead when `losesFirstAnswer` is set.
private final class RefusingTransport: ClientTransport {
    private struct State {
        var users: [String?] = []
        var problem = "about:blank"
        var losesFirstAnswer = false
        var onRequest: @MainActor @Sendable () async -> Void = {}
    }
    private let state = Mutex(State())

    var users: [String?] { state.withLock { $0.users } }

    func answer(_ problem: String, after onRequest: @escaping @MainActor @Sendable () async -> Void) {
        state.withLock { ($0.problem, $0.onRequest) = (problem, onRequest) }
    }

    func loseFirstAnswer() {
        state.withLock { $0.losesFirstAnswer = true }
    }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        let token = request.headerFields[.authorization]?.split(separator: " ").last
        let (problem, onRequest, isLost) = state.withLock {
            $0.users.append(token.flatMap { SessionToken.subject(of: String($0)) })
            return ($0.problem, $0.onRequest, $0.losesFirstAnswer && $0.users.count == 1)
        }
        await onRequest()
        if isLost { return (HTTPResponse(status: .gatewayTimeout), nil) }
        let json = #"{"type":"\#(problem)","title":"Unauthorized","status":401,"detail":"x"}"#
        return (
            HTTPResponse(status: .unauthorized, headerFields: [.contentType: "application/problem+json"]),
            HTTPBody(json)
        )
    }
}

/// Signs out through a whole session, with the calls the app's root view makes when Clerk's user
/// changes.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct SignOutTests {
    let root = TemporaryRoot()
    let suite = TemporaryDefaults("sign-out")
    let remembered: RememberedUser
    let analytics = RecordingAnalyticsSink()
    let diagnostics = RecordingDiagnosticsSink()
    let session: AccountSession
    private let account = FakeAccount()
    private let uploads = HookedUploads()
    private let tokens = CurrentUserTokens()
    private let transport = RefusingTransport()
    private let savedTokens = InMemorySessionTokens()

    init() {
        remembered = RememberedUser(defaults: suite.defaults)
        session = AccountSession.forTesting(
            services: SessionServices(
                account: account, tokens: tokens, savedTokens: savedTokens,
                ownerCheck: FixedDeviceOwnerCheck(answer: true), transport: transport, watchesNetwork: false,
                removeExports: {}),
            remembered: remembered, root: root.url, analytics: analytics.client, diagnostics: diagnostics.client,
            uploads: uploads)
    }

    func change(to userID: String?) {
        account.user = userID.map { ClerkAccountUser(id: $0, createdAt: .distantPast) }
        session.clerkUserChanged()
        session.phaseChanged()
    }

    func signIn(_ userID: String) async throws -> CrosstuneStore {
        change(to: userID)
        return try await openStore(of: userID)
    }

    func openStore(of userID: String) async throws -> CrosstuneStore {
        try await eventually { session.store?.userID == userID }
        return try #require(session.store)
    }

    func folderExists(_ store: CrosstuneStore) -> Bool {
        FileManager.default.fileExists(atPath: store.folder.path(percentEncoded: false))
    }

    /// What analytics got from sign-out and deletion, in order.
    var callsEndingThePerson: [RecordingAnalyticsSink.Call] {
        analytics.calls.filter {
            [.reset, .capture("signed_out", [:]), .capture("account_deleted", [:])].contains($0)
        }
    }

    /// The calls since `user_b` was identified, none when they never were.
    var callsFromSecondUser: ArraySlice<RecordingAnalyticsSink.Call> {
        analytics.calls.drop {
            if case .identify("user_b", _, _) = $0 { false } else { true }
        }
    }

    enum Departure: CaseIterable {
        /// Clerk drops the user and the session has not been told yet, as when a view first
        /// draws the new phase.
        case clerkOnly
        case signOut, sessionEnd
    }

    @Test(arguments: Departure.allCases)
    func aSignOutDuringThisLaunchShowsUntilTheNextSignIn(departure: Departure) async throws {
        _ = try await signIn("user_a")
        #expect(session.signedOutThisLaunch == false)
        account.onSignOut = { change(to: nil) }
        switch departure {
        case .clerkOnly: account.user = nil
        case .signOut: try await session.signOut()
        case .sessionEnd: change(to: nil)
        }
        #expect(session.signedOutThisLaunch)

        _ = try await signIn("user_b")
        #expect(session.signedOutThisLaunch == false)
    }

    /// The last launch's user is remembered on disk, but this launch never had them signed in.
    @Test func aLaunchWithClerkSignedOutIsNotASignOut() {
        remembered.userID = "user_a"
        change(to: nil)
        #expect(session.signedOutThisLaunch == false)
    }

    @Test func theFolderGoesWhenClerkReportsTheSignOutBeforeLeavingEnds() async throws {
        let store = try await signIn("user_a")
        account.onSignOut = { change(to: nil) }
        // Gives a close that does not wait for leaving every chance to run first.
        uploads.onCancelAll = { for _ in 0..<1_000 { await Task.yield() } }

        try await session.signOut()

        #expect(folderExists(store) == false)
        #expect(store.isClosed)
        #expect(session.store == nil)
        #expect(remembered.userID == nil)
        #expect(diagnostics.reports.isEmpty)
    }

    @Test func unsentWorkMadeWhileTheSessionEndsKeepsTheFolder() async throws {
        let store = try await signIn("user_a")
        account.onSignOut = {
            change(to: nil)
            try await store.write { try $0.put(Tune(title: "Leather Britches")) }
        }

        try await session.signOut()
        try await eventually { store.isClosed }

        #expect(folderExists(store))
        #expect(diagnostics.reports.isEmpty)
        let returned = try await signIn("user_a")
        #expect(try await returned.pendingChangeCount() > 0)
    }

    @Test func aFailedFolderCheckKeepsTheFolderAndIsReported() async throws {
        let store = try await signIn("user_a")
        account.onSignOut = { change(to: nil) }
        uploads.onCancelAll = { try store.close() }

        try await session.signOut()

        #expect(uploads.hookFailure == nil)
        #expect(folderExists(store))
        #expect(
            diagnostics.reports.map { $0.error as? FolderCheckFailure }
                == [FolderCheckFailure(domain: "GRDB.DatabaseError", code: 21)])
    }

    /// Clerk signs out on the device even when its request fails. The root view may report the
    /// change before or after the failure.
    @Test(arguments: [true, false])
    func aSignOutThatFailsOnceSignedOutDeletesTheFolder(reportsFirst: Bool) async throws {
        let store = try await signIn("user_a")
        account.onSignOut = {
            if reportsFirst { change(to: nil) } else { account.user = nil }
            throw ClerkFailed()
        }
        // The user has left, so the app drops what else it holds for them.
        var usersWhoLeft: [String] = []
        session.userLeft = { userID, _ in usersWhoLeft.append(userID) }

        await #expect(throws: ClerkFailed.self) { try await session.signOut() }

        #expect(session.store == nil)
        try await eventually { store.isClosed }
        #expect(folderExists(store) == false)
        #expect(usersWhoLeft == ["user_a"])
        #expect(callsEndingThePerson == [.capture("signed_out", [:]), .reset])
        // The next sign-in opens, so nothing of the failed one is left in the way.
        _ = try await signIn("user_a")
    }

    enum KeptFolder: CaseIterable {
        case unsentWork, failedCheck
    }

    @Test(arguments: KeptFolder.allCases)
    func aSignOutThatFailsOnceSignedOutKeepsAFolderNotKnownToBeSent(_ reason: KeptFolder) async throws {
        let store = try await signIn("user_a")
        account.onSignOut = {
            change(to: nil)
            if reason == .unsentWork { try await store.write { try $0.put(Tune(title: "Leather Britches")) } }
            throw ClerkFailed()
        }
        if reason == .failedCheck { uploads.onCancelAll = { try store.close() } }

        await #expect(throws: ClerkFailed.self) { try await session.signOut() }

        #expect(uploads.hookFailure == nil)
        try await eventually { store.isClosed }
        #expect(folderExists(store))
        #expect(diagnostics.reports.count == (reason == .failedCheck ? 1 : 0))
    }

    /// A database the clear cannot read counts as holding unsent work.
    @Test func aSignOutThatFailsOnceSignedOutKeepsTheFolderOfAStoreThatNeverOpened() async throws {
        let folder = root.url.appending(path: "user_a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let database = folder.appending(path: "crosstune.sqlite")
        try Data(repeating: 1, count: 4_096).write(to: database)
        change(to: "user_a")
        try await eventually { session.storeFailure != nil }
        account.onSignOut = {
            change(to: nil)
            throw ClerkFailed()
        }

        await #expect(throws: ClerkFailed.self) { try await session.signOut() }

        #expect(FileManager.default.fileExists(atPath: database.path(percentEncoded: false)))
    }

    /// A folder a crash left without its database has no store to open, so only the clear checks it.
    @Test(arguments: [true, false])
    func aSignOutThatFailsOnceSignedOutWithNoStoreKeepsOnlyUnsentWork(holdsScan: Bool) async throws {
        let folder = root.url.appending(path: "user_a")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A file where the store makes its audio folder stops the store from opening.
        try Data().write(to: folder.appending(path: "audio"))
        if holdsScan {
            let scans = folder.appending(path: "scans")
            try FileManager.default.createDirectory(at: scans, withIntermediateDirectories: true)
            try Data("scan".utf8).write(to: scans.appending(path: "page.jpg"))
        }
        change(to: "user_a")
        try await eventually { session.storeFailure != nil }
        account.onSignOut = {
            change(to: nil)
            throw ClerkFailed()
        }
        var usersWhoLeft: [String] = []
        session.userLeft = { userID, _ in usersWhoLeft.append(userID) }

        await #expect(throws: ClerkFailed.self) { try await session.signOut() }

        #expect(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) == holdsScan)
        #expect(usersWhoLeft == ["user_a"])
    }

    /// SwiftUI can also fold the two changes into none, so no phase change is reported.
    @Test(arguments: [true, false])
    func theSameUserSigningInBeforeLeavingEndsKeepsTheirFolder(reportsChanges: Bool) async throws {
        let store = try await signIn("user_a")
        let recording = store.folder.appending(path: "kept.m4a")
        try Data("audio".utf8).write(to: recording)
        account.onSignOut = { if reportsChanges { change(to: nil) } else { account.user = nil } }
        var usersWhoLeft: [String] = []
        session.userLeft = { userID, _ in usersWhoLeft.append(userID) }
        uploads.onCancelAll = {
            if reportsChanges {
                change(to: "user_a")
            } else {
                account.user = ClerkAccountUser(id: "user_a", createdAt: .distantPast)
            }
        }

        try await session.signOut()

        #expect(usersWhoLeft.isEmpty)
        try await eventually { session.store != nil && session.store !== store }
        let reopened = try #require(session.store)
        #expect(FileManager.default.fileExists(atPath: recording.path(percentEncoded: false)))
        #expect(reopened.isClosed == false)
        try await reopened.write { try $0.put(Tune(title: "Leather Britches")) }
        #expect(remembered.userID == "user_a")

        // Nothing of the earlier sign-out stays behind to block or skip the next one.
        try await reopened.write { _ = try OutboxEntry.deleteAll($0.db) }
        uploads.onCancelAll = {}
        account.onSignOut = { change(to: nil) }
        try await session.signOut()
        #expect(folderExists(reopened) == false)
    }

    @Test func anotherUserSigningInBeforeLeavingEndsKeepsTheirStore() async throws {
        let store = try await signIn("user_a")
        account.onSignOut = { change(to: nil) }
        uploads.onCancelAll = { _ = try await signIn("user_b") }

        try await session.signOut()

        #expect(uploads.hookFailure == nil)
        #expect(folderExists(store) == false)
        let open = try #require(session.store)
        #expect(open.userID == "user_b")
        #expect(open.isClosed == false)
        #expect(remembered.userID == "user_b")
        // The reset that ends the first user's person never takes the second user's.
        #expect(callsFromSecondUser.isEmpty == false)
        #expect(callsFromSecondUser.contains(.reset) == false)
    }

    enum SignOutWait: CaseIterable {
        /// The first session ended by itself, before this device asked Clerk to end it.
        case settling
        case clerkRequest
    }

    @Test(arguments: SignOutWait.allCases)
    func anotherUserSigningInBeforeTheSessionEndsStaysSignedIn(_ wait: SignOutWait) async throws {
        let store = try await signIn("user_a")
        var requests = 0
        var hookFailure: (any Error)?
        let signInAnother: @MainActor () async -> Void = {
            change(to: nil)
            do { _ = try await signIn("user_b") } catch { hookFailure = error }
        }
        account.onSignOut = {
            requests += 1
            if wait == .clerkRequest { await signInAnother() } else { change(to: nil) }
        }
        if wait == .settling { session.settleBeforeLeaving = signInAnother }

        try await session.signOut()

        #expect(hookFailure == nil)
        #expect(requests == (wait == .settling ? 0 : 1))
        #expect(folderExists(store) == false)
        #expect(session.phase == .signedIn(userID: "user_b", confirmed: true))
        let open = try #require(session.store)
        #expect(open.userID == "user_b")
        #expect(open.isClosed == false)
        #expect(remembered.userID == "user_b")
        #expect(callsEndingThePerson.filter { $0 == .capture("signed_out", [:]) }.count == 1)
        #expect(callsFromSecondUser.isEmpty == false)
        #expect(callsFromSecondUser.contains(.reset) == false)
    }

    @Test(arguments: ["user_a", "user_b"])
    func aSignOutAfterSigningInBeforeLeavingEndsAlsoSignsOut(userID: String) async throws {
        _ = try await signIn("user_a")
        var requests = 0
        account.onSignOut = {
            requests += 1
            change(to: nil)
        }
        var second: Task<Void, any Error>?
        uploads.onCancelAll = {
            guard second == nil else { return }
            change(to: userID)
            // Immediate, so the second call starts while the first one is under way.
            second = Task.immediate { try await session.signOut() }
        }

        try await session.signOut()
        try await #require(second).value

        #expect(requests == 2)
        #expect(session.phase == .signedOut)
        let folder = root.url.appending(path: userID)
        #expect(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) == false)
    }

    /// As from two windows. Both callers learn how the one sign-out ended.
    @Test(arguments: [true, false])
    func twoSignOutsOfOneSessionSignOutOnce(succeeds: Bool) async throws {
        let store = try await signIn("user_a")
        var requests = 0
        var second: Task<Void, any Error>?
        account.onSignOut = {
            requests += 1
            guard second == nil else { return }
            second = Task.immediate { try await session.signOut() }
            // A second call that did not join reads the store a few times, then asks Clerk. These
            // reads give it the time to, while the user is still signed in.
            for _ in 0..<200 where requests == 1 { _ = try await store.pendingChangeCount() }
            guard succeeds else { throw ClerkFailed() }
            change(to: nil)
        }

        let first = await Task { try await session.signOut() }.result
        let joined = try await #require(second).result

        #expect(requests == 1)
        for result in [first, joined] {
            if succeeds {
                try result.get()
            } else {
                #expect(throws: ClerkFailed.self) { try result.get() }
            }
        }
    }

    @Test func aSignOutOvertakenByAnotherUsersSignInKeepsTheirPerson() async throws {
        _ = try await signIn("user_a")
        // Immediate, so the call has started, and the work it starts has not.
        let signOut = Task.immediate { try await session.signOut() }
        change(to: nil)
        change(to: "user_b")

        try await signOut.value

        #expect(session.phase == .signedIn(userID: "user_b", confirmed: true))
        #expect(callsFromSecondUser.isEmpty == false)
        #expect(callsFromSecondUser.contains(.reset) == false)
    }

    enum DeletionWait: CaseIterable {
        /// Clerk let go of the deleted user by itself, before this device asked it to.
        case settling
        case cancellingUploads
    }

    @Test(arguments: DeletionWait.allCases)
    func anotherUserSigningInWhileADeletedAccountLeavesKeepsTheirStore(_ wait: DeletionWait) async throws {
        let store = try await signIn("user_a")
        account.onSignOut = { change(to: nil) }
        var hookFailure: (any Error)?
        let signInAnother: @MainActor () async -> Void = {
            change(to: nil)
            do { _ = try await signIn("user_b") } catch { hookFailure = error }
        }
        switch wait {
        case .settling: session.settleBeforeLeaving = signInAnother
        case .cancellingUploads: uploads.onCancelAll = signInAnother
        }

        await session.accountDeletedElsewhere("user_a")

        #expect(hookFailure == nil)
        // Kept for the account-deleted screen, which the signed-out page leads to.
        #expect(folderExists(store))
        #expect(session.phase == .signedIn(userID: "user_b", confirmed: true))
        let open = try #require(session.store)
        #expect(open.userID == "user_b")
        #expect(open.isClosed == false)
        #expect(remembered.userID == "user_b")
        #expect(session.accountDeletedScreenUserID == nil)
        #expect(callsFromSecondUser.isEmpty == false)
        #expect(callsFromSecondUser.contains(.reset) == false)
        #expect(callsFromSecondUser.contains(.capture("account_deleted", [:])) == false)
        // Analytics ignores an identify for another user until the last one's person is reset.
        #expect(callsEndingThePerson.contains(.reset))
    }

    enum EndedSignIn: CaseIterable {
        case sameUserDuringSignOut
        // periphery:ignore - a test argument, reached through allCases
        case anotherUserDuringSignOut
        case anotherUserDuringClerkRequest, anotherUserDuringDeletion

        var userID: String { self == .sameUserDuringSignOut ? "user_a" : "user_b" }
    }

    /// The root view may not have reported the end of the session by the time leaving ends.
    @Test(arguments: EndedSignIn.allCases, [true, false])
    func aSignInWhoseSessionEndsBeforeLeavingEndsIsForgotten(_ signIn: EndedSignIn, reportsEnd: Bool) async throws {
        _ = try await self.signIn("user_a")
        let signInAndEnd: @MainActor () -> Void = {
            change(to: signIn.userID)
            if reportsEnd { change(to: nil) } else { account.user = nil }
        }
        account.onSignOut = {
            change(to: nil)
            if signIn == .anotherUserDuringClerkRequest { signInAndEnd() }
        }
        if signIn != .anotherUserDuringClerkRequest { uploads.onCancelAll = signInAndEnd }

        if signIn == .anotherUserDuringDeletion {
            await session.accountDeletedElsewhere("user_a")
        } else {
            try await session.signOut()
        }

        let lastIdentify = try #require(
            analytics.calls.lastIndex { if case .identify(signIn.userID, _, _) = $0 { true } else { false } })
        #expect(analytics.calls[lastIdentify...].filter { $0 == .reset }.count == 1)
        let signedOutCount = callsEndingThePerson.filter { $0 == .capture("signed_out", [:]) }.count
        #expect(signedOutCount == (signIn == .anotherUserDuringDeletion ? 0 : 1))
    }

    /// Both ask Clerk to end the session, and the deletion is done first.
    @Test func aSignOutThatFailsAfterADeletionSendsAndReportsNothing() async throws {
        let store = try await signIn("user_a")
        var requests = 0
        account.onSignOut = {
            requests += 1
            guard requests == 1 else { return change(to: nil) }
            await session.accountDeletedElsewhere("user_a")
            throw ClerkFailed()
        }

        await #expect(throws: ClerkFailed.self) { try await session.signOut() }

        #expect(requests == 2)
        #expect(folderExists(store))
        #expect(callsEndingThePerson == [.reset, .capture("account_deleted", [:])])
        #expect(diagnostics.reports.isEmpty)
    }

    @Test func aSignOutThatFailsDuringADeletionLeavesTheEventToTheDeletion() async throws {
        let store = try await signIn("user_a")
        let (sessionEnds, sessionEnded) = AsyncStream<Void>.makeStream()
        uploads.onCancelAll = { sessionEnded.finish() }
        var deletion: Task<Void, Never>?
        account.onSignOut = {
            guard deletion == nil else { return }
            // Holds the deletion until the sign-out is past the end of the session.
            session.settleBeforeLeaving = { for await _ in sessionEnds {} }
            deletion = Task.immediate { await session.accountDeletedElsewhere("user_a") }
            change(to: nil)
            throw ClerkFailed()
        }

        await #expect(throws: ClerkFailed.self) { try await session.signOut() }
        await (try #require(deletion)).value

        #expect(folderExists(store))
        #expect(callsEndingThePerson == [.reset, .capture("account_deleted", [:])])
        #expect(diagnostics.reports.isEmpty)
    }

    @Test func aFailedDeletionDuringAFailedSignOutKeepsUnsentWork() async throws {
        let store = try await signIn("user_a")
        var deletionFailure: (any Error)?
        account.onSignOut = {
            do { try await session.delete(userID: "user_a", body: nil) } catch { deletionFailure = error }
            try await store.write { try $0.put(Tune(title: "Leather Britches")) }
            change(to: nil)
            throw ClerkFailed()
        }

        await #expect(throws: ClerkFailed.self) { try await session.signOut() }

        #expect(deletionFailure as? AccountSession.LeaveError == .deleteUnconfirmed)
        #expect(folderExists(store))
        #expect(callsEndingThePerson == [.capture("signed_out", [:]), .reset])
        #expect(diagnostics.reports.isEmpty)
        #expect(try await signIn("user_a").pendingChangeCount() > 0)
    }

    @Test func aFailedSignOutDuringADeletionLeavesTheResetToTheDeletion() async throws {
        _ = try await signIn("user_a")
        var requests = 0
        account.onSignOut = {
            requests += 1
            // Clerk keeps the user, so the sign-out ends nothing.
            guard requests > 1 else { throw ClerkFailed() }
            change(to: nil)
        }
        var failure: (any Error)?
        var hasSettled = false
        session.settleBeforeLeaving = {
            // The sign-out settles too.
            guard !hasSettled else { return }
            hasSettled = true
            do { try await session.signOut() } catch { failure = error }
        }

        await session.accountDeletedElsewhere("user_a")

        #expect(failure is ClerkFailed)
        #expect(callsEndingThePerson == [.reset, .capture("account_deleted", [:])])
    }

    @Test func aSignOutThatEndsDuringALaterDeletionLeavesTheResetToTheDeletion() async throws {
        _ = try await signIn("user_a")
        account.onSignOut = { change(to: nil) }
        var deletion: Task<Void, Never>?
        uploads.onCancelAll = {
            guard deletion == nil else { return }
            change(to: "user_a")
            session.settleBeforeLeaving = { change(to: nil) }
            // Immediate, so the deletion starts before the sign-out ends.
            deletion = Task.immediate { await session.accountDeletedElsewhere("user_a") }
        }

        try await session.signOut()
        await (try #require(deletion)).value

        #expect(
            callsEndingThePerson
                == [.capture("signed_out", [:]), .reset, .reset, .capture("account_deleted", [:])])
    }

    @Test func aDeleteIsNeverSentForAnotherUserWhoSignedInMeanwhile() async throws {
        _ = try await signIn("user_a")
        session.settleBeforeLeaving = { change(to: "user_b") }

        await #expect(throws: AccountSession.LeaveError.deleteFailed) {
            try await session.delete(userID: "user_a", body: nil)
        }

        #expect(try await openStore(of: "user_b").isClosed == false)
    }

    @Test func aDeleteIsNotSentAgainForAnotherUserWhoSignedInBeforeTheResend() async throws {
        _ = try await signIn("user_a")
        tokens.userID = "user_a"
        transport.answer("about:blank") {
            tokens.userID = "user_b"
            change(to: "user_b")
        }

        await #expect(throws: AccountSession.LeaveError.deleteFailed) {
            try await session.delete(userID: "user_a", body: nil)
        }

        #expect(transport.users.contains("user_b") == false)
        #expect(try await openStore(of: "user_b").isClosed == false)
    }

    /// The account may be gone once an answer was lost, whatever the API answers next. The token that
    /// follows the API's first 401 is either for nobody the request may be sent as, or refused too.
    @Test(arguments: [
        (isAnswerLost: true, nextToken: "user_b", failure: AccountSession.LeaveError.deleteUnconfirmed),
        (isAnswerLost: true, nextToken: "user_a", failure: .deleteUnconfirmed),
        (isAnswerLost: false, nextToken: "user_b", failure: .deleteFailed),
        (isAnswerLost: false, nextToken: "user_a", failure: .deleteFailed),
    ])
    func aDeleteRefusedAfterALostAnswerIsUnconfirmed(
        isAnswerLost: Bool, nextToken: String, failure: AccountSession.LeaveError
    ) async throws {
        _ = try await signIn("user_a")
        tokens.userID = "user_a"
        if isAnswerLost { transport.loseFirstAnswer() }
        transport.answer("about:blank") { tokens.userID = nextToken }

        await #expect(throws: failure) { try await session.delete(userID: "user_a", body: nil) }
    }

    /// The API refuses the first user's session, with that user still open or another signed in by then.
    @Test(arguments: [(nextUser: String?.none, needsSignIn: true), (nextUser: "user_b", needsSignIn: false)])
    func aRefusedSessionAsksOnlyItsOwnUserToSignIn(nextUser: String?, needsSignIn: Bool) async throws {
        _ = try await signIn("user_a")
        let (answers, answer) = AsyncStream<Void>.makeStream()
        transport.answer("about:blank") { for await _ in answers {} }
        tokens.userID = "user_a"
        let engine = try #require(session.syncEngine)
        let run = Task { await engine.sync() }
        try await eventually { transport.users.isEmpty == false }

        if let nextUser {
            change(to: nil)
            _ = try await signIn(nextUser)
        }
        answer.finish()
        await run.value

        // The first send and the resend, and any the transfers of an open user add.
        #expect(transport.users.count >= 2)
        #expect(transport.users.allSatisfy { $0 == "user_a" })
        #expect(session.needsSignIn == needsSignIn)
    }

    /// The API refuses a request of the first user once another has signed in.
    @Test func aLateDeletedAccountAnswerLeavesTheNextUserAlone() async throws {
        let first = try await signIn("user_a")
        let (answers, answer) = AsyncStream<Void>.makeStream()
        transport.answer(AuthMiddleware.accountDeletedProblem) { for await _ in answers {} }
        tokens.userID = "user_a"
        let engine = try #require(session.syncEngine)
        let run = Task { await engine.sync() }
        try await eventually { transport.users.isEmpty == false }

        tokens.userID = nil
        change(to: nil)
        // Open before the answer, so nothing the report starts waits for it.
        let second = try await signIn("user_b")
        var isLeaving = false
        session.settleBeforeLeaving = { isLeaving = true }
        answer.finish()
        await run.value
        await (try #require(session.deletionReportTask)).value

        #expect(transport.users == ["user_a"])
        #expect(isLeaving == false)
        #expect(first.isClosed)
        #expect(session.phase == .signedIn(userID: "user_b", confirmed: true))
        #expect(second.isClosed == false)
        #expect(folderExists(second))
        #expect(session.accountDeletedScreenUserID == nil)
        #expect(callsEndingThePerson.contains(.capture("account_deleted", [:])) == false)
    }

    @Test func aDeletedAccountAnswerAfterClerkLetGoOfTheUserEndsThePerson() async throws {
        _ = try await signIn("user_a")
        change(to: nil)

        await session.accountDeletedElsewhere("user_a")

        #expect(callsEndingThePerson == [.reset, .capture("account_deleted", [:])])
    }

    /// As a folder an older build kept: no saved token and no deleted marker name the account.
    @Test func aSignInKeepsAnotherUsersFolderThatHoldsWorkTheServerLacks() async throws {
        let kept = try root.open("user_c")
        try await kept.write { writer in try RecordingFile(id: "r1", localState: .captured).insert(writer.db) }
        try kept.close()
        let stale = try root.open("user_d")
        try stale.close()

        _ = try await signIn("user_b")

        try await eventually { !folderExists(stale) }
        #expect(folderExists(kept))
    }

    /// A cleared folder leaves nothing for the deleted check to ask about, so the session token
    /// saved for it goes too. A kept folder keeps its token.
    @Test func aSignInsCleanupRemovesTheSavedTokenOfEachFolderItClears() async throws {
        let kept = try root.open("user_c")
        try await kept.write { writer in try RecordingFile(id: "r1", localState: .captured).insert(writer.db) }
        try kept.close()
        try root.open("user_d").close()
        try savedTokens.save("token-c", for: "user_c")
        try savedTokens.save("token-d", for: "user_d")

        _ = try await signIn("user_b")

        try await eventually { try savedTokens.token(for: "user_d") == nil }
        #expect(try savedTokens.token(for: "user_c") == "token-c")
    }
}

/// Signs out with a recording that never uploaded, then signs the same account in again, with an
/// account server that stores every change and refuses every upload.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct KeptFolderTests {
    let root = TemporaryRoot()
    let suite = TemporaryDefaults("kept-folder")
    private let clerk = SettableClerk()
    private let server = AccountServer()
    private let savedTokens = InMemorySessionTokens()
    let session: AccountSession

    init() {
        let server = server
        session = AccountSession.forTesting(
            services: SessionServices(
                account: clerk, tokens: FixedToken(), savedTokens: savedTokens,
                ownerCheck: FixedDeviceOwnerCheck(answer: true), transport: UnavailableTransport(),
                watchesNetwork: false, removeExports: {}, syncAPI: { _ in server }),
            remembered: RememberedUser(defaults: suite.defaults), root: root.url, uploads: HookedUploads())
        session.sceneActivityChanged(isActive: true)
    }

    func signIn() async throws -> CrosstuneStore {
        clerk.user = ClerkAccountUser(id: fakeUserID, createdAt: .distantPast)
        session.clerkUserChanged()
        session.phaseChanged()
        try await eventually { session.store?.userID == fakeUserID }
        return try #require(session.store)
    }

    /// A finished recording, filed under no tune, whose audio is only in `store`'s folder.
    func record(in store: CrosstuneStore) async throws -> URL {
        let audio = store.audioFolder.appending(path: "r1.m4a")
        try Data("audio".utf8).write(to: audio)
        try await store.write { writer in
            try writer.put(
                Recording(id: "r1", createdAt: noon, tuneID: nil, source: "microphone", addedAt: noon))
            try RecordingFile(id: "r1", localState: .captured, fileName: "r1.m4a", bytes: 5).insert(writer.db)
        }
        return audio
    }

    func recording(in store: CrosstuneStore) async throws -> Recording? {
        try await store.read { db in try Recording.fetchOne(db, key: "r1") }
    }

    /// Records what ``AccountSession/removeKeptData(of:)`` reports to the app.
    final class RemovalLog {
        var removed: [String] = []
        var left: [String] = []
    }

    func logRemovals() -> RemovalLog {
        let log = RemovalLog()
        session.keptDataRemoved = { log.removed.append($0) }
        session.userLeft = { userID, _ in log.left.append(userID) }
        return log
    }

    /// The person confirmed on the account-deleted screen. What the app shows now is someone
    /// else's, so only what was shared for the removed user goes, with the token kept for them.
    @Test func removingKeptDataRemovesTheFolderWithItsUnsentWork() async throws {
        let store = try await signIn()
        _ = try await record(in: store)
        try await session.signOut()
        let log = logRemovals()
        try savedTokens.save(sessionToken(fakeUserID), for: fakeUserID)

        try await session.removeKeptData(of: fakeUserID)

        #expect(!FileManager.default.fileExists(atPath: store.folder.path(percentEncoded: false)))
        #expect(try savedTokens.token(for: fakeUserID) == nil)
        #expect(log.removed == [fakeUserID])
        #expect(log.left.isEmpty)
    }

    /// The signed-out page lists every kept folder that holds a file the server lacks, whether its
    /// user just signed out, its account was deleted, or an older build kept it with no saved token
    /// or mark. A folder that holds nothing unsent, or only unsent edits, is never listed.
    @Test func keptAccountsListsEveryFolderHoldingFilesTheServerLacks() async throws {
        let store = try await signIn()
        _ = try await record(in: store)
        try await session.signOut()
        let olderBuild = try root.open("user_older")
        _ = try await record(in: olderBuild)
        try olderBuild.close()
        try root.open("user_deleted").close()
        #expect(try CrosstuneStore.markAccountDeleted(userID: "user_deleted", root: root.url) == .written)
        try root.open("user_nothing_unsent").close()
        let onlyEdits = try root.open("user_only_edits")
        try await onlyEdits.write { try $0.put(Tune(title: "Leather Britches")) }
        try onlyEdits.close()

        let kept = await session.keptAccounts()

        #expect(CrosstuneStore.holdsWorkServerLacks(userID: "user_only_edits", root: root.url))
        #expect(
            kept
                == [
                    .init(userID: fakeUserID, isDeleted: false), .init(userID: "user_deleted", isDeleted: true),
                    .init(userID: "user_older", isDeleted: false),
                ].sorted { $0.userID < $1.userID })
    }

    /// What was shared for a user and not yet added exists nowhere else, so the user counts as
    /// kept while it waits, with or without a folder.
    @Test func keptAccountsCountsAUserWithSharedItemsNotYetAdded() async throws {
        try root.open("user_nothing_unsent").close()
        session.sharedItemsNotYetAdded = SharedItemsNotYetAdded(
            users: { ["user_nothing_unsent", "user_no_folder", CrosstuneStore.deviceStoreID] }, items: { _ in .empty })

        let kept = await session.keptAccounts()

        #expect(
            kept == [
                .init(userID: "user_no_folder", isDeleted: false),
                .init(userID: "user_nothing_unsent", isDeleted: false),
            ])
    }

    enum InUse: CaseIterable {
        case signedIn, deviceCatalogOpen
    }

    @Test(arguments: InUse.allCases)
    func removingKeptDataInUseIsRefused(_ inUse: InUse) async throws {
        let (userID, refusal): (String, AccountSession.KeptDataInUse)
        switch inUse {
        case .signedIn:
            _ = try await signIn()
            (userID, refusal) = (fakeUserID, .signedIn(userID: fakeUserID))
        case .deviceCatalogOpen:
            session.start()
            try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
            (userID, refusal) = (CrosstuneStore.deviceStoreID, .storeInUse(userID: CrosstuneStore.deviceStoreID))
        }
        let folder = try #require(session.store).folder
        let log = logRemovals()

        await #expect(throws: refusal) { try await session.removeKeptData(of: userID) }

        #expect(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
        #expect(log.removed.isEmpty)
    }

    @Test func signOutWithAnUnsentRecordingKeepsItForTheNextSignIn() async throws {
        let store = try await signIn()
        let audio = try await record(in: store)

        try await session.signOut()

        #expect(clerk.user == nil)
        #expect(session.phase == .signedOut)
        #expect(FileManager.default.fileExists(atPath: audio.path(percentEncoded: false)))

        let reopened = try await signIn()
        #expect(try await recording(in: reopened)?.deletedAt == nil)
        #expect(try await reopened.read { db in try RecordingFile.fetchOne(db, key: "r1") }?.fileName == "r1.m4a")
    }

    /// The server holds the recording's row but never got its audio, so a delete from another device
    /// that the first pull after the sign-in brings must not take the only copy.
    @Test func aDeletePulledAfterSignInKeepsARecordingWhoseAudioNeverUploaded() async throws {
        let store = try await signIn()
        let audio = try await record(in: store)
        await session.syncNow()
        try await session.signOut()
        let deletedAt = later(3_600_000, than: .now)
        server.rowsToPull = [
            PulledRow(
                table: .recordings,
                row: [
                    "id": .string("r1"), "created_at": .string(noon.iso), "updated_at": .string(deletedAt.iso),
                    "deleted_at": .string(deletedAt.iso), "server_seq": .integer(5),
                    "source": .string("microphone"), "added_at": .string(noon.iso), "position": .integer(0),
                    "state": .string("pending_upload"),
                ])
        ]

        let reopened = try await signIn()
        try await eventually { server.rowsToPull.isEmpty }
        await session.syncNow()

        // Restored with a stamp past the delete's, so the server takes it over the delete.
        try await eventually {
            guard let row = try await recording(in: reopened) else { return false }
            return row.deletedAt == nil && row.updatedAt > deletedAt
        }
        #expect(FileManager.default.fileExists(atPath: audio.path(percentEncoded: false)))
    }
}
