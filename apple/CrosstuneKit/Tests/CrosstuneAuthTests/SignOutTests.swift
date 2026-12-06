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

    init() {
        remembered = RememberedUser(defaults: suite.defaults)
        session = AccountSession.forTesting(
            services: SessionServices(
                account: account, tokens: tokens, transport: transport, watchesNetwork: false, removeExports: {}),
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
        case signOut, sessionEnd, deletedElsewhere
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
        case .deletedElsewhere: await session.accountDeletedElsewhere("user_a")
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
        #expect(try await returned.unsentWork() == .edits)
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
        // The app drops shared items not yet added then, which no check covers.
        var usersWhoLeft: [String] = []
        session.userLeft = { usersWhoLeft.append($0) }

        await #expect(throws: ClerkFailed.self) { try await session.signOut() }

        #expect(session.store == nil)
        try await eventually { store.isClosed }
        #expect(folderExists(store) == false)
        #expect(usersWhoLeft.isEmpty)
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

    /// With no store, nothing checks the folder for unsent work.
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

    /// SwiftUI can also fold the two changes into none, so no phase change is reported.
    @Test(arguments: [true, false])
    func theSameUserSigningInBeforeLeavingEndsKeepsTheirFolder(reportsChanges: Bool) async throws {
        let store = try await signIn("user_a")
        let recording = store.folder.appending(path: "kept.m4a")
        try Data("audio".utf8).write(to: recording)
        account.onSignOut = { if reportsChanges { change(to: nil) } else { account.user = nil } }
        var usersWhoLeft: [String] = []
        session.userLeft = { usersWhoLeft.append($0) }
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
            for _ in 0..<200 where requests == 1 { _ = try await store.unsentWork() }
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
        #expect(folderExists(store) == false)
        #expect(session.phase == .signedIn(userID: "user_b", confirmed: true))
        let open = try #require(session.store)
        #expect(open.userID == "user_b")
        #expect(open.isClosed == false)
        #expect(remembered.userID == "user_b")
        #expect(session.showsDeletedNotice == false)
        #expect(callsFromSecondUser.isEmpty == false)
        #expect(callsFromSecondUser.contains(.reset) == false)
        #expect(callsFromSecondUser.contains(.capture("account_deleted", [:])) == false)
        // Analytics ignores an identify for another user until the last one's person is reset.
        #expect(callsEndingThePerson.contains(.reset))
    }

    enum EndedSignIn: CaseIterable {
        case sameUserDuringSignOut, anotherUserDuringSignOut, anotherUserDuringClerkRequest, anotherUserDuringDeletion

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
        #expect(folderExists(store) == false)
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

        #expect(folderExists(store) == false)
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
        #expect(try await signIn("user_a").unsentWork() == .edits)
    }

    @Test func aRefusedSignOutDuringADeletionLeavesTheResetToTheDeletion() async throws {
        let store = try await signIn("user_a")
        try await store.write { try $0.put(Tune(title: "Leather Britches")) }
        var refusal: (any Error)?
        var hasSettled = false
        session.settleBeforeLeaving = {
            // The sign-out settles too.
            guard !hasSettled else { return }
            hasSettled = true
            do { try await session.signOut() } catch { refusal = error }
            change(to: nil)
        }

        await session.accountDeletedElsewhere("user_a")

        #expect(refusal as? AccountSession.LeaveError == .unsyncedChanges)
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
        #expect(session.showsDeletedNotice == false)
        #expect(callsEndingThePerson.contains(.capture("account_deleted", [:])) == false)
    }

    @Test func aDeletedAccountAnswerAfterClerkLetGoOfTheUserShowsTheNotice() async throws {
        _ = try await signIn("user_a")
        change(to: nil)

        await session.accountDeletedElsewhere("user_a")

        #expect(session.showsDeletedNotice)
        #expect(callsEndingThePerson == [.reset, .capture("account_deleted", [:])])
    }

    @Test func aRefusedSignOutKeepsTheStoreOpen() async throws {
        let store = try await signIn("user_a")
        try await store.write { try $0.put(Tune(title: "Leather Britches")) }

        await #expect(throws: AccountSession.LeaveError.unsyncedChanges) { try await session.signOut() }

        #expect(callsEndingThePerson.isEmpty)
        #expect(session.store === store)
        #expect(store.isClosed == false)
        #expect(folderExists(store))
    }
}
