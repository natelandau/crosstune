import AuthenticationServices
import CrosstuneAPI
import CrosstuneAnalytics
import CrosstuneDiagnostics
import CrosstuneSync
@_spi(Testing) import CrosstuneTestSupport
import Foundation
import GRDB
import HTTPTypes
import OpenAPIRuntime
import Synchronization
import Testing

@testable import CrosstuneAuth
@testable import CrosstuneStore

@Test func waitsForClerkDuringTheGracePeriod() {
    let phase = AccountSession.phase(
        clerkLoaded: false, clerkUserID: nil, rememberedUserID: "user_a", graceElapsed: false)
    #expect(phase == .loading)
}

@Test func opensOnTheRememberedUserWhenClerkDoesNotLoad() {
    let phase = AccountSession.phase(
        clerkLoaded: false, clerkUserID: nil, rememberedUserID: "user_a", graceElapsed: true)
    #expect(phase == .signedIn(userID: "user_a", confirmed: false))
}

@Test func asksForSignInWhenClerkDoesNotLoadAndNoOneIsRemembered() {
    let phase = AccountSession.phase(
        clerkLoaded: false, clerkUserID: nil, rememberedUserID: nil, graceElapsed: true)
    #expect(phase == .signedOut)
}

@Test func trustsClerkOnceItLoads() {
    let signedIn = AccountSession.phase(
        clerkLoaded: true, clerkUserID: "user_b", rememberedUserID: "user_a", graceElapsed: false)
    #expect(signedIn == .signedIn(userID: "user_b", confirmed: true))

    let signedOut = AccountSession.phase(
        clerkLoaded: true, clerkUserID: nil, rememberedUserID: "user_a", graceElapsed: true)
    #expect(signedOut == .signedOut)
}

@Test func deviceIsOfflineOnlyWithoutANetworkOrWhileAnUpdateIsRequired() {
    #expect(AccountSession.isOffline(phase: .device, hasNetwork: true, updateRequired: false) == false)
    #expect(AccountSession.isOffline(phase: .device, hasNetwork: false, updateRequired: false))
    #expect(AccountSession.isOffline(phase: .device, hasNetwork: true, updateRequired: true))
}

@Test func isOfflineWithoutANetworkEvenWhenClerkRestoredTheUser() {
    let restored = AccountSession.Phase.signedIn(userID: "user_a", confirmed: true)
    #expect(AccountSession.isOffline(phase: restored, hasNetwork: false, updateRequired: false))
    #expect(AccountSession.isOffline(phase: restored, hasNetwork: true, updateRequired: false) == false)
}

@Test func isOfflineUntilClerkLoads() {
    let remembered = AccountSession.Phase.signedIn(userID: "user_a", confirmed: false)
    #expect(AccountSession.isOffline(phase: remembered, hasNetwork: true, updateRequired: false))
}

@Test func updateRequiredReadsOffline() {
    let signedIn = AccountSession.Phase.signedIn(userID: "user_a", confirmed: true)
    #expect(AccountSession.isOffline(phase: signedIn, hasNetwork: true, updateRequired: true))
    #expect(AccountSession.isOffline(phase: signedIn, hasNetwork: true, updateRequired: false) == false)
}

@Test func theFirstRefusalAsksOnce() {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    var prompt = UpdatePromptSchedule()
    let first = prompt.refused(at: t0)
    #expect(first && prompt.isRequired && prompt.isShowing)
    prompt.isShowing = false

    let again = prompt.refused(at: t0.addingTimeInterval(60))
    #expect(again == false)
    #expect(prompt.isRequired)
    #expect(prompt.isShowing == false)
}

private let promptInterval = UpdatePromptSchedule.interval / .seconds(1)

@Test func theForegroundAsksAgainOnlyAfterTheInterval() {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    var prompt = UpdatePromptSchedule()
    prompt.foregrounded(at: t0)
    #expect(prompt.isShowing == false)

    _ = prompt.refused(at: t0)
    prompt.isShowing = false
    prompt.foregrounded(at: t0.addingTimeInterval(promptInterval - 1))
    #expect(prompt.isShowing == false)
    prompt.foregrounded(at: t0.addingTimeInterval(promptInterval))
    #expect(prompt.isShowing)
}

@Test func aShownPromptRestartsTheInterval() {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    var prompt = UpdatePromptSchedule()
    _ = prompt.refused(at: t0)
    prompt.show(at: t0.addingTimeInterval(promptInterval * 0.75))
    prompt.isShowing = false
    prompt.foregrounded(at: t0.addingTimeInterval(promptInterval * 1.25))
    #expect(prompt.isShowing == false)
}

@Test func theIntervalCountsItsFractionalSeconds() {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    var prompt = UpdatePromptSchedule(interval: .milliseconds(1_500))
    _ = prompt.refused(at: t0)
    prompt.isShowing = false
    prompt.foregrounded(at: t0.addingTimeInterval(1.2))
    #expect(prompt.isShowing == false)
    prompt.foregrounded(at: t0.addingTimeInterval(1.5))
    #expect(prompt.isShowing)
}

@Test func aFailedDeleteReadsAsNothingChanged() {
    #expect(AccountSession.LeaveError.deleteFailed.errorDescription == AccountSession.LeaveError.deleteFailedMessage)
}

@Test func anUnconfirmedDeleteSaysTheAccountMayBeGone() {
    #expect(
        AccountSession.LeaveError.deleteUnconfirmed.errorDescription
            == AccountSession.LeaveError.deleteUnconfirmedMessage)
}

@Test func appleNotConfirmedReadsAsNothingChanged() {
    #expect(
        AccountSession.LeaveError.appleNotConfirmed.errorDescription
            == AccountSession.LeaveError.appleNotConfirmedMessage)
}

@MainActor
@Test(.timeLimit(.minutes(1))) func aDeleteWithoutAppleNeverAsks() async throws {
    var calls = 0
    let code = try await AccountSession.appleCode(hasApple: false) {
        calls += 1
        return "c1"
    }
    #expect(code == nil)
    #expect(calls == 0)
}

@MainActor
@Test(.timeLimit(.minutes(1))) func aDeleteWithAppleSendsItsCode() async throws {
    let code = try await AccountSession.appleCode(hasApple: true) { "c1" }
    #expect(code == "c1")
}

@MainActor
@Test(.timeLimit(.minutes(1))) func aCancelledAppleConfirmationStopsTheDelete() async {
    await #expect(throws: AccountSession.LeaveError.appleNotConfirmed) {
        try await AccountSession.appleCode(hasApple: true) { throw ASAuthorizationError(.canceled) }
    }
}

@MainActor
@Test(.timeLimit(.minutes(1))) func aFailedAppleConfirmationDeletesWithoutACode() async throws {
    let code = try await AccountSession.appleCode(hasApple: true) { throw ASAuthorizationError(.failed) }
    #expect(code == nil)
}

@MainActor
@Test(.timeLimit(.minutes(1))) func aFailedAppleConfirmationStillSendsTheDelete() async throws {
    var sent: [DeleteBody?] = []
    try await AccountSession.confirmThenDelete(
        hasApple: true, authorize: { throw ASAuthorizationError(.unknown) }, send: { sent.append($0) }
    )
    #expect(sent == [nil])
}

private typealias DeleteBody = Operations.DeleteMeV1MeDelete.Input.Body

@MainActor
@Test(.timeLimit(.minutes(1))) func anAppleAccountSendsItsCodeWithTheDelete() async throws {
    var sent: [DeleteBody?] = []
    try await AccountSession.confirmThenDelete(hasApple: true, authorize: { "c1" }, send: { sent.append($0) })
    #expect(sent == [.json(.init(appleAuthorizationCode: "c1"))])
}

@MainActor
@Test(.timeLimit(.minutes(1))) func anAccountWithoutAppleSendsNoBodyAndNeverAsks() async throws {
    var asked = 0
    var sent: [DeleteBody?] = []
    try await AccountSession.confirmThenDelete(
        hasApple: false,
        authorize: {
            asked += 1
            return "c1"
        },
        send: { sent.append($0) }
    )
    #expect(asked == 0)
    #expect(sent == [nil])
}

@MainActor
@Test(.timeLimit(.minutes(1))) func aCancelledAppleConfirmationSendsNothing() async {
    var sent: [DeleteBody?] = []
    await #expect(throws: AccountSession.LeaveError.appleNotConfirmed) {
        try await AccountSession.confirmThenDelete(
            hasApple: true, authorize: { throw ASAuthorizationError(.canceled) }, send: { sent.append($0) }
        )
    }
    #expect(sent.isEmpty)
}

private typealias DeleteOutput = Operations.DeleteMeV1MeDelete.Output

private func problem(_ status: Int) -> Components.Schemas.Problem {
    .init(detail: "", status: status, title: "Error")
}

@Test(.timeLimit(.minutes(1))) func aDeleteTheAPIRefusedChangedNothing() async {
    await #expect(throws: APIStatusError(status: 502)) {
        try await AccountSession.deleteRemote {
            DeleteOutput.badGateway(.init(body: .applicationProblemJson(problem(502))))
        }
    }
    await #expect(throws: APIStatusError(status: 403)) {
        try await AccountSession.deleteRemote { DeleteOutput.undocumented(statusCode: 403, .init()) }
    }
}

@Test(.timeLimit(.minutes(1))) func aDeleteRefusedWhileTheAccountIsBusyNamesItsWait() async {
    await #expect(throws: APIStatusError(status: 429, retryAfterSeconds: 7)) {
        try await AccountSession.deleteRemote {
            DeleteOutput.tooManyRequests(
                .init(headers: .init(retryAfter: "7"), body: .applicationProblemJson(problem(429))))
        }
    }
}

@Test(.timeLimit(.minutes(1))) func aDeleteWithNoAnswerFromTheAPIIsUnconfirmed() async {
    await #expect(throws: AccountSession.LeaveError.deleteUnconfirmed) {
        try await AccountSession.deleteRemote { throw URLError(.networkConnectionLost) }
    }
    await #expect(throws: AccountSession.LeaveError.deleteUnconfirmed) {
        try await AccountSession.deleteRemote { DeleteOutput.undocumented(statusCode: 504, .init()) }
    }
    await #expect(throws: AccountSession.LeaveError.deleteUnconfirmed) {
        try await AccountSession.deleteRemote { DeleteOutput.undocumented(statusCode: 500, .init()) }
    }
}

@Test func aDeletedUserIsSignedOutEvenWhileClerkStillHoldsTheirSession() {
    let phase = AccountSession.phase(
        clerkLoaded: true, clerkUserID: "user_a", rememberedUserID: nil, graceElapsed: true,
        signedOutUserID: "user_a")
    #expect(phase == .signedOut)
}

@Test func anotherUserSignsInPastADeletedOne() {
    let phase = AccountSession.phase(
        clerkLoaded: true, clerkUserID: "user_b", rememberedUserID: nil, graceElapsed: true,
        signedOutUserID: "user_a")
    #expect(phase == .signedIn(userID: "user_b", confirmed: true))
}

@Test(arguments: [true, false])
func aDeletionReportedWhileSignedInLeavesThatUser(confirmed: Bool) {
    #expect(
        AccountSession.deletionReport(
            of: "user_a", phase: .signedIn(userID: "user_a", confirmed: confirmed), isLeavingDeleted: false)
            == .leave)
}

@Test func aDeletionReportedForAnyoneButTheOpenUserIsIgnored() {
    #expect(
        AccountSession.deletionReport(
            of: "user_a", phase: .signedIn(userID: "user_b", confirmed: true), isLeavingDeleted: false) == .ignore)
}

@Test func aDeletionReportedWithNoUserOpenGoesToTheUserClerkLetGo() {
    #expect(AccountSession.deletionReport(of: "user_a", phase: .signedOut, isLeavingDeleted: false) == .afterClerkLetGo)
    #expect(AccountSession.deletionReport(of: "user_a", phase: .loading, isLeavingDeleted: false) == .afterClerkLetGo)
}

@Test func aDeletionReportedWhileAlreadyLeavingIsIgnored() {
    for phase: AccountSession.Phase in [.signedIn(userID: "user_a", confirmed: true), .signedOut, .loading] {
        #expect(AccountSession.deletionReport(of: "user_a", phase: phase, isLeavingDeleted: true) == .ignore)
    }
}

@Test func remembersAndForgetsTheUser() throws {
    let suite = TemporaryDefaults()
    let defaults = suite.defaults
    let remembered = RememberedUser(defaults: defaults)

    remembered.userID = "user_a"
    #expect(RememberedUser(defaults: defaults).userID == "user_a")

    remembered.userID = nil
    #expect(RememberedUser(defaults: defaults).userID == nil)
}

@Test func remembersADeletedUserAcrossLaunchesUntilForgotten() throws {
    let suite = TemporaryDefaults()
    let defaults = suite.defaults

    RememberedUser(defaults: defaults).deletedUserID = "user_a"
    #expect(RememberedUser(defaults: defaults).deletedUserID == "user_a")

    RememberedUser(defaults: defaults).deletedUserID = nil
    #expect(RememberedUser(defaults: defaults).deletedUserID == nil)
}

/// After a relaunch Clerk can restore a deleted user from its cache. The stored mask keeps
/// the app signed out, so that user is never identified again.
@Test func aRelaunchWithClerkStillHoldingADeletedUserStaysSignedOut() throws {
    let suite = TemporaryDefaults()
    let defaults = suite.defaults
    RememberedUser(defaults: defaults).deletedUserID = "user_a"

    let relaunched = RememberedUser(defaults: defaults)
    let phase = AccountSession.phase(
        clerkLoaded: true, clerkUserID: "user_a", rememberedUserID: relaunched.userID, graceElapsed: true,
        signedOutUserID: relaunched.deletedUserID)
    #expect(phase == .signedOut)
}

/// Records each step of leaving, sync controls and session end alike, in order.
@MainActor
final class LeaveLog: LeavingSync {
    var steps: [String] = []
    /// Whether leaving deleted the export files.
    var removedExports = false
    /// The user leaving reported as gone, so the app drops what else it holds for them.
    var leftUserID: String?
    /// The consent the leaving user's folder was cleared with.
    var leftConsent: ClearConsent?
    /// Runs as the sync, as the engine would push the outbox.
    var onSync: () async throws -> Void = {}
    /// Runs while sync stops, as a write the musician makes in that wait would.
    var onStop: () async throws -> Void = {}

    func sync() async {
        steps.append("sync")
        try? await onSync()
    }

    func stop() async {
        steps.append("stop")
        await Task.yield()
        try? await onStop()
        steps.append("stopped")
    }

    func resume() { steps.append("resume") }

    func cancelUploads() async { steps.append("cancel uploads") }
}

struct ClerkFailed: Error {}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct LeaveTests {
    let root = TemporaryRoot()
    let store: CrosstuneStore
    let log = LeaveLog()
    let sink = RecordingAnalyticsSink()
    let savedTokens = InMemorySessionTokens()

    init() throws {
        store = try root.open()
    }

    var folderExists: Bool { FileManager.default.fileExists(atPath: store.folder.path()) }

    func leave(
        endSession: () async throws -> Void = {}, settle: () async -> Void = {},
        refuseUnsettledCopy: () async throws -> Void = {}
    ) async throws {
        let log = log
        try await AccountSession.leave(
            userID: "user_a", store: store, root: root.url, savedTokens: savedTokens, sync: log, analytics: sink.client,
            settle: settle, refuseUnsettledCopy: refuseUnsettledCopy,
            removeExports: { log.removedExports = true },
            userLeft: { (log.leftUserID, log.leftConsent) = ($0, $1) },
            endSession: {
                log.steps.append("end session")
                try await endSession()
            }
        )
    }

    func queueChange() async throws {
        try await store.write { writer in try writer.put(Tune(title: "Leather Britches")) }
    }

    func putRecordingFile(_ state: LocalFileState) async throws {
        try await store.write { writer in try RecordingFile(id: "r1", localState: state).insert(writer.db) }
    }

    @Test func signOutSyncsThenStopsThenEndsTheSessionThenDeletesTheFolder() async throws {
        try await leave()

        #expect(log.steps == ["sync", "stop", "stopped", "end session", "cancel uploads"])
        #expect(log.removedExports)
        #expect(folderExists == false)
    }

    @Test func signOutChecksTheOutboxAfterTheSync() async throws {
        try await queueChange()
        let store = store
        log.onSync = { try await store.write { writer in try OutboxEntry.deleteAll(writer.db) } }

        try await leave()

        #expect(folderExists == false)
    }

    /// Work only this device holds never stops a sign-out: the folder stays, hidden, for the same
    /// account's next sign-in.
    @Test func signOutWithUnsentWorkEndsTheSessionAndKeepsTheFolder() async throws {
        try await queueChange()
        try await putRecordingFile(.captured)

        try await leave()

        #expect(log.steps == ["sync", "stop", "stopped", "end session", "cancel uploads"])
        #expect(log.leftUserID == "user_a")
        #expect(folderExists)
        #expect(store.isClosed)
    }

    @Test func leavingFinishesHeldBackWritesBeforeCheckingTheOutbox() async throws {
        let log = log
        try await leave {
        } settle: {
            log.steps.append("settle")
            try? await queueChange()
        }

        #expect(log.steps.prefix(2) == ["settle", "sync"])
        #expect(folderExists)
    }

    @Test func signOutKeepsTheFolderForAnEditMadeWhileSyncStops() async throws {
        log.onStop = { try await queueChange() }

        try await leave()

        #expect(folderExists)
    }

    @Test func signOutKeepsTheFolderForAnEditMadeWhileTheSessionEnds() async throws {
        try await leave { try await queueChange() }

        #expect(log.steps == ["sync", "stop", "stopped", "end session", "cancel uploads"])
        #expect(folderExists)
        #expect(store.isClosed)
    }

    @Test func leaveIgnoresPendingEvents() async throws {
        let play = PlayEvent(context: "row", startedAt: .now, listenedMs: 12_000, recordingID: "r1")
        let view = ScanView(tuneID: "t1", context: "row", startedAt: .now, viewedMs: 3_000)
        try await store.write { writer in
            try writer.record(play)
            try writer.record(view)
        }
        #expect(try await store.pendingChangeCount() == 2)

        try await leave()

        #expect(log.steps == ["sync", "stop", "stopped", "end session", "cancel uploads"])
        #expect(folderExists == false)
    }

    func putScan(origin: ScanOrigin) async throws {
        try await store.write { writer in
            try Tune(id: "t1", title: "Soldier's Joy").insert(writer.db)
            try ScanRecord(id: "p1", tuneID: "t1", width: 600, height: 800).insert(writer.db)
            try ScanFile(scanID: "p1", fileName: "p1-a.jpg", origin: origin).insert(writer.db)
        }
    }

    @Test func anUnsettledDeviceCopyBlocksSignOut() async throws {
        await #expect(throws: AccountSession.LeaveError.unsyncedChanges) {
            try await leave {
            } refuseUnsettledCopy: {
                throw AccountSession.LeaveError.unsyncedChanges
            }
        }

        // Checked once, after the sync stops, so a refusal reports once; the sync then resumes.
        #expect(log.steps == ["sync", "stop", "stopped", "resume"])
        #expect(folderExists)
    }

    @Test func signOutLeavesWithScansTheServerHas() async throws {
        try await putScan(origin: .downloaded)

        try await leave()

        #expect(folderExists == false)
    }

    @Test func signOutChecksRecordingsAfterTheSync() async throws {
        try await putRecordingFile(.captured)
        let store = store
        log.onSync = {
            try await store.write { writer in
                try RecordingFile(id: "r1", localState: .uploaded).update(writer.db)
            }
        }

        try await leave()

        #expect(folderExists == false)
    }

    @Test func signOutLeavesWithRecordingsTheServerHas() async throws {
        try await putRecordingFile(.downloaded)

        try await leave()

        #expect(folderExists == false)
    }

    func deleteAndLeave(
        deleteRemote: () async throws -> Void = {}, endSession: () async throws -> Void = {}
    ) async throws {
        let log = log
        try await AccountSession.deleteAndLeave(
            userID: "user_a", store: store, root: root.url, savedTokens: savedTokens, sync: log,
            analytics: sink.client,
            deleteRemote: {
                log.steps.append("deleteRemote")
                try await deleteRemote()
            },
            removeExports: { log.removedExports = true },
            userLeft: { (log.leftUserID, log.leftConsent) = ($0, $1) },
            endSession: {
                log.steps.append("end session")
                try await endSession()
            }
        )
    }

    @Test func deletingStopsSyncBeforeTheRequest() async throws {
        try await deleteAndLeave()

        #expect(log.steps == ["stop", "stopped", "deleteRemote", "end session", "cancel uploads"])
        #expect(log.removedExports)
        #expect(folderExists == false)
    }

    /// The token may carry the account's email, so it goes with the account.
    /// A cleared folder leaves nothing for the deleted check to ask about, so its saved token goes
    /// with it. A folder kept for the next sign-in keeps its token.
    @Test(arguments: [false, true])
    func signOutRemovesTheSavedTokenOnlyWithTheFolder(holdsUnsentWork: Bool) async throws {
        try savedTokens.save("token", for: "user_a")
        if holdsUnsentWork { try await queueChange() }

        try await leave()

        #expect(folderExists == holdsUnsentWork)
        #expect(try savedTokens.token(for: "user_a") == (holdsUnsentWork ? "token" : nil))
    }

    @Test func deletingRemovesTheSavedSessionToken() async throws {
        try savedTokens.save("token", for: "user_a")

        try await deleteAndLeave()

        #expect(try savedTokens.token(for: "user_a") == nil)
    }

    @Test func aFailedDeleteKeepsTheStoreAndResumesSync() async throws {
        await #expect(throws: ClerkFailed.self) {
            try await deleteAndLeave(deleteRemote: { throw ClerkFailed() })
        }

        #expect(log.steps == ["stop", "stopped", "deleteRemote", "resume"])
        #expect(log.removedExports == false)
        #expect(folderExists)
    }

    @Test func deletingWipesTheStoreEvenWhenEndingTheSessionFails() async throws {
        try await deleteAndLeave(endSession: { throw ClerkFailed() })

        #expect(folderExists == false)
    }

    @Test func deletingIgnoresUnsentChanges() async throws {
        try await queueChange()
        try await putRecordingFile(.captured)
        #expect(try await store.pendingChangeCount() == 1)

        try await deleteAndLeave()

        #expect(log.steps.contains("sync") == false)
        #expect(folderExists == false)
    }

    @Test func deletingSucceedsEvenWhenTheFolderDeleteFails() async throws {
        // An invalid user ID makes `CrosstuneStore.delete` throw before touching the
        // filesystem, forcing the failure this test needs without a store folder to break.
        try await AccountSession.deleteAndLeave(
            userID: "not a valid id", store: store, root: root.url, savedTokens: savedTokens, sync: log,
            analytics: sink.client,
            deleteRemote: {}, removeExports: {}, endSession: {}
        )

        #expect(folderExists)
    }

    func keepDeleted(endSession: () async throws -> Void = {}) async {
        let log = log
        await AccountSession.keepDeleted(
            userID: "user_a", store: store, root: root.url, sync: log, analytics: sink.client,
            removeExports: { log.removedExports = true },
            userLeft: { (log.leftUserID, log.leftConsent) = ($0, $1) },
            endSession: {
                log.steps.append("end session")
                try await endSession()
            }
        )
    }

    enum Leave: CaseIterable {
        case signOut, delete, deletedElsewhere
    }

    /// The app drops what it holds outside the store, such as items shared for the user, only
    /// once the user is gone.
    /// Only the person's own delete removes what was shared for them and not yet added.
    @Test(arguments: [
        (Leave.signOut, ClearConsent.keepWorkServerLacks), (.delete, .personConfirmed),
        (.deletedElsewhere, .keepWorkServerLacks),
    ])
    func aFinishedLeaveReportsTheUserWhoLeft(_ leave: Leave, consent: ClearConsent) async throws {
        switch leave {
        case .signOut: try await self.leave()
        case .delete: try await deleteAndLeave()
        case .deletedElsewhere: await keepDeleted()
        }

        #expect(log.leftUserID == "user_a")
        #expect(log.leftConsent == consent)
    }

    @Test func aSignOutWhoseFolderDeleteFailsStillReportsTheUserWhoLeft() async throws {
        let log = log
        // An invalid user ID makes `CrosstuneStore.clear` throw once the session has ended.
        await #expect(throws: (any Error).self) {
            try await AccountSession.leave(
                userID: "not a valid id", store: store, root: root.url, savedTokens: savedTokens, sync: log,
                analytics: sink.client,
                removeExports: {}, userLeft: { id, _ in log.leftUserID = id }, endSession: {})
        }

        #expect(log.leftUserID == "not a valid id")
    }

    /// No one confirmed removing it on this device, unlike the in-app delete, so the folder stays
    /// whole, marked for the account-deleted screen, even with nothing the server lacked.
    @Test func anAccountDeletedElsewhereStopsSyncThenEndsTheSessionAndKeepsTheFolder() async throws {
        await keepDeleted { throw ClerkFailed() }

        #expect(log.steps == ["stop", "stopped", "end session", "cancel uploads"])
        #expect(log.removedExports)
        #expect(folderExists)
        #expect(try CrosstuneStore.accountDeletedAt(userID: "user_a", root: root.url) != nil)
    }

    @Test func signOutSendsSignedOutThenResetsOnceTheSessionEnds() async throws {
        var callsWhileEnding: [RecordingAnalyticsSink.Call] = [.reset]

        try await leave { callsWhileEnding = sink.calls }

        #expect(callsWhileEnding.isEmpty)
        #expect(sink.calls == [.capture("signed_out", [:]), .reset])
    }

    @Test func aSignOutThatDoesNotEndTheSessionKeepsTheUser() async throws {

        await #expect(throws: ClerkFailed.self) {
            try await leave { throw ClerkFailed() }
        }

        #expect(sink.calls.isEmpty)
        #expect(log.leftUserID == nil)
    }

    @Test func deletingFlushesThenResetsThenSendsAccountDeletedUnidentified() async throws {
        var callsAtTheRequest: [RecordingAnalyticsSink.Call] = []

        try await deleteAndLeave(deleteRemote: { callsAtTheRequest = sink.calls })

        // The upload of the user's queued events starts before the request.
        #expect(callsAtTheRequest == [.flush])
        #expect(sink.calls == [.flush, .reset, .capture("account_deleted", [:])])
    }

    @Test func aDeleteTheAPIRefusedKeepsTheUser() async throws {

        await #expect(throws: ClerkFailed.self) {
            try await deleteAndLeave(deleteRemote: { throw ClerkFailed() })
        }

        #expect(sink.calls == [.flush])
    }

    @Test func anAccountDeletedElsewhereResetsThenSendsAccountDeletedUnidentified() async {

        await keepDeleted { throw ClerkFailed() }

        #expect(sink.calls == [.reset, .capture("account_deleted", [:])])
    }

    @Test func theNextUserNeverInheritsTheLastOnesPerson() async throws {

        var identity = AnalyticsIdentity(analytics: sink.client)
        identity.userChanged(to: "user_a", from: nil, isLeaving: false, signedUpAt: nil)

        try await leave()
        // Leaving has forgotten the remembered user by the time Clerk reports none.
        identity.userChanged(to: nil, from: nil, isLeaving: false, signedUpAt: nil)
        identity.userChanged(to: "user_b", from: nil, isLeaving: false, signedUpAt: nil)

        #expect(
            sink.calls == [
                .identify("user_a", set: [:], setOnce: [:]), .capture("signed_in", [:]),
                .capture("signed_out", [:]), .reset,
                .identify("user_b", set: [:], setOnce: [:]), .capture("signed_in", [:]),
            ])
        let afterReset = sink.calls.drop(while: { $0 != .reset })
        #expect(afterReset.isEmpty == false)
        #expect(afterReset.contains { if case .identify("user_a", _, _) = $0 { true } else { false } } == false)
    }

    @Test func syncResumesAndTheFolderStaysWhenTheSessionDoesNotEnd() async throws {
        await #expect(throws: ClerkFailed.self) {
            try await leave { throw ClerkFailed() }
        }

        #expect(log.steps == ["sync", "stop", "stopped", "end session", "resume"])
        #expect(folderExists)
        #expect(try await store.pendingChangeCount() == 0)
    }
}

/// The assistive features a device has on, which a test turns on after the session starts.
@MainActor
private final class AssistiveTechInUse {
    var features: [AssistiveTechnology] = []
}

/// When Clerk reports a user, as the sign-up day it gives.
private let signedUpAt = Date(timeIntervalSince1970: 1_791_374_400)

@MainActor
@Suite(.timeLimit(.minutes(1))) struct AnalyticsIdentityTests {
    let sink = RecordingAnalyticsSink()

    @Test func theFirstIdentifyCarriesWhatTheDeviceKnows() {
        var identity = AnalyticsIdentity(
            analytics: sink.client, deviceSettings: { [.captureChannels(.stereo)] },
            assistiveTech: { [.voiceover] })

        identity.userChanged(to: "user_a", from: "user_a", isLeaving: false, signedUpAt: nil)

        #expect(
            sink.calls == [
                .identify(
                    "user_a",
                    set: ["setting_capture_channels": .string("stereo"), "assistive_tech": .strings(["voiceover"])],
                    setOnce: [:])
            ])
    }

    @Test func theIdentifyAfterTheUsageLandCarriesTheAssistiveTechnologyInUseThen() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let inUse = AssistiveTechInUse()
        let identity = AnalyticsIdentity(analytics: sink.client, assistiveTech: { inUse.features })
        try await store.setMeta(.storage, to: StorageUsage(usedBytes: 20_000_000, quotaBytes: 0, maxFileBytes: 0))
        inUse.features = [.voiceover, .boldText]

        let carried = await identity.identify(userID: "user_a", withUsageIn: store) { true }

        #expect(carried)
        guard case .identify("user_a", let set, _) = try #require(sink.calls.last) else {
            Issue.record("expected an identify")
            return
        }
        #expect(set["assistive_tech"] == .strings(["voiceover", "bold_text"]))
        #expect(set["storage_used"] == .string("10-50MB"))
    }

    @Test func aNewUserIsIdentifiedThenSignedIn() {
        var identity = AnalyticsIdentity(analytics: sink.client)

        identity.userChanged(to: "user_a", from: nil, isLeaving: false, signedUpAt: signedUpAt)

        #expect(
            sink.calls == [
                .identify("user_a", set: [:], setOnce: ["signed_up_at": .string("2026-10-07T12:00:00Z")]),
                .capture("signed_in", [:]),
            ])
    }

    @Test func aTestAccountIsIdentifiedAsOne() {
        var identity = AnalyticsIdentity(analytics: sink.client)

        identity.userChanged(to: "user_a", from: "user_a", isLeaving: false, signedUpAt: nil, testAccount: true)

        #expect(sink.calls == [.identify("user_a", set: ["test_account": .bool(true)], setOnce: [:])])
    }

    @Test func aRelaunchForTheRememberedUserOnlyIdentifies() {
        var identity = AnalyticsIdentity(analytics: sink.client)

        identity.userChanged(to: "user_a", from: "user_a", isLeaving: false, signedUpAt: signedUpAt)

        #expect(
            sink.calls == [
                .identify("user_a", set: [:], setOnce: ["signed_up_at": .string("2026-10-07T12:00:00Z")])
            ])
    }

    @Test func anotherUserInPlaceOfTheRememberedOneStartsANewPerson() {
        var identity = AnalyticsIdentity(analytics: sink.client)

        identity.userChanged(to: "user_b", from: "user_a", isLeaving: false, signedUpAt: nil)

        #expect(
            sink.calls == [
                .reset, .identify("user_b", set: [:], setOnce: [:]), .capture("signed_in", [:]),
            ])
    }

    @Test func aSessionThatEndsOutsideTheAppForgetsThePerson() {
        var identity = AnalyticsIdentity(analytics: sink.client)

        identity.userChanged(to: nil, from: "user_a", isLeaving: false, signedUpAt: nil)

        #expect(sink.calls == [.reset])
    }

    @Test func aSessionTheAppIsEndingLeavesTheResetToLeaving() {
        var identity = AnalyticsIdentity(analytics: sink.client)

        identity.userChanged(to: nil, from: "user_a", isLeaving: true, signedUpAt: nil)
        identity.userChanged(to: nil, from: nil, isLeaving: false, signedUpAt: nil)
        identity.accountDeletedAfterClerkLetGo(of: "user_a")

        #expect(sink.calls.isEmpty)
    }

    @Test func aDeletionReportedAfterClerkLetGoOfTheUserStillCountsOnce() {
        var identity = AnalyticsIdentity(analytics: sink.client)
        identity.userChanged(to: "user_a", from: nil, isLeaving: false, signedUpAt: nil)

        identity.userChanged(to: nil, from: "user_a", isLeaving: false, signedUpAt: nil)
        // True once, so the deleted notice shows for the user Clerk let go of.
        let first = identity.accountDeletedAfterClerkLetGo(of: "user_a")
        let second = identity.accountDeletedAfterClerkLetGo(of: "user_a")
        #expect(first)
        #expect(second == false)

        #expect(
            sink.calls == [
                .identify("user_a", set: [:], setOnce: [:]), .capture("signed_in", [:]), .reset,
                .capture("account_deleted", [:]),
            ])
    }

    /// A relaunch where Clerk restores a deleted user from its cache: the mask, read back from
    /// the remembered user as the session's init does, keeps that user unidentified.
    @Test func aMaskedDeletedUserAfterARelaunchIsNeverIdentified() {
        let suite = TemporaryDefaults()
        let remembered = RememberedUser(defaults: suite.defaults)
        remembered.deletedUserID = "user_a"
        var identity = AnalyticsIdentity(analytics: sink.client)
        var mask = remembered.deletedUserID

        let userID = AccountSession.follow(
            clerkUserID: "user_a", signedUpAt: signedUpAt, testAccount: nil, isLeaving: false, signedOutUserID: &mask,
            remembered: remembered, identity: &identity)

        #expect(userID == nil)
        #expect(mask == "user_a")
        #expect(remembered.userID == nil)
        #expect(sink.calls.isEmpty)
    }

    @Test func anotherUserPastTheMaskIsIdentifiedAndTheMaskDropped() {
        let suite = TemporaryDefaults()
        let remembered = RememberedUser(defaults: suite.defaults)
        remembered.deletedUserID = "user_a"
        var identity = AnalyticsIdentity(analytics: sink.client)
        var mask = remembered.deletedUserID

        let userID = AccountSession.follow(
            clerkUserID: "user_b", signedUpAt: nil, testAccount: nil, isLeaving: false, signedOutUserID: &mask,
            remembered: remembered, identity: &identity)

        #expect(userID == "user_b")
        #expect(mask == nil)
        #expect(remembered.userID == "user_b")
        #expect(sink.calls == [.identify("user_b", set: [:], setOnce: [:]), .capture("signed_in", [:])])
    }

    @Test func aDeletionReportedWithNoUserLetGoSendsNothing() {
        var identity = AnalyticsIdentity(analytics: sink.client)

        let counted = identity.accountDeletedAfterClerkLetGo(of: "user_a")
        #expect(counted == false)

        #expect(sink.calls.isEmpty)
    }

    @Test func aDeletionReportedAfterTheNextUserCameAndWentIsNotTheirs() {
        var identity = AnalyticsIdentity(analytics: sink.client)
        identity.userChanged(to: nil, from: "user_a", isLeaving: false, signedUpAt: nil)
        identity.userChanged(to: "user_b", from: nil, isLeaving: false, signedUpAt: nil)
        identity.userChanged(to: nil, from: "user_b", isLeaving: false, signedUpAt: nil)

        identity.accountDeletedAfterClerkLetGo(of: "user_a")

        #expect(sink.captures.contains { $0.name == "account_deleted" } == false)
    }
}

@Test(.timeLimit(.minutes(1))) func storeUsageCountLiveTunesAndTheStoredStorageUse() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    try await store.write { writer in
        let tune = Tune(title: "Cluck Old Hen")
        try writer.put(tune)
        try writer.put(UserTune(tuneID: tune.id, status: "known"))
        try writer.put(UserTune(deletedAt: .now, tuneID: tune.id, status: "known"))
    }
    try await store.setMeta(.storage, to: StorageUsage(usedBytes: 20_000_000, quotaBytes: 0, maxFileBytes: 0))

    let usage = await AccountSession.storageUsage(in: store)

    #expect(usage.catalogSize == 1)
    #expect(usage.storageUsed == 20_000_000)
}

@Test(.timeLimit(.minutes(1))) func storeUsageWaitForTheFirstSync() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    try await store.write { writer in
        let tune = Tune(title: "Cluck Old Hen")
        try writer.put(tune)
        try writer.put(UserTune(tuneID: tune.id, status: "known"))
    }

    let usage = await AccountSession.storageUsage(in: store)

    #expect(usage.catalogSize == nil)
    #expect(usage.storageUsed == nil)
}

@Test(.timeLimit(.minutes(1))) func fieldsUsedListsOnlyFieldsSomeTuneFills() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    try await store.write { writer in
        try writer.put(Tune(id: "t1", title: "Cluck Old Hen", lyrics: "Cluck old hen"))
        try writer.put(
            Tune(id: "t2", title: "Soldier's Joy", tunings: ["violin": .object(["tuning": .string("AEAE")])]))
        try writer.put(Tune(id: "t3", deletedAt: .now, title: "Gone", composer: "Nobody"))
    }

    let fields = try await store.read { try AccountSession.fieldsUsed(in: $0) }

    #expect(fields == [.title, .tuning, .lyrics])
}

/// A capo counts once it is set, at any fret, as a new tune's fields do.
@Test(.timeLimit(.minutes(1))) func fieldsUsedCountsACapoAtTheNut() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    try await store.write { writer in
        try writer.put(
            Tune(id: "t1", title: "Cluck Old Hen", tunings: ["five_string_banjo": .object(["capo": .integer(0)])]))
    }

    let fields = try await store.read { try AccountSession.fieldsUsed(in: $0) }

    #expect(fields == [.title, .capo])
}

@Test(.timeLimit(.minutes(1))) func fieldsUsedCountsTheMusiciansOwnFieldsOfLiveTunes() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    try await store.write { writer in
        try writer.put(Tune(id: "t1", title: "Cluck Old Hen", modes: ["mixolydian"], isCrooked: true))
        try writer.put(UserTune(tuneID: "t1", status: "known", learnedFrom: "Ana", notes: "Slow"))
        try writer.put(UserTune(deletedAt: .now, tuneID: "t1", status: "known", learnedOn: "2026-01-02"))
    }

    let fields = try await store.read { try AccountSession.fieldsUsed(in: $0) }

    #expect(fields == [.title, .mode, .isCrooked, .notes, .learnedFrom])
}

@MainActor
@Test(.timeLimit(.minutes(1))) func identifyingWithStoreUsageCarriesThemOnceASyncHasStoredThem() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    let sink = RecordingAnalyticsSink()
    try await store.write { writer in
        let tune = Tune(title: "Cluck Old Hen")
        try writer.put(tune)
        try writer.put(UserTune(tuneID: tune.id, status: "known"))
    }

    let before = await AccountSession.identify(
        userID: "user_a", withUsageIn: store, analytics: sink.client, canIdentify: { true })
    try await store.setMeta(.storage, to: StorageUsage(usedBytes: 20_000_000, quotaBytes: 0, maxFileBytes: 0))
    let after = await AccountSession.identify(
        userID: "user_a", withUsageIn: store, analytics: sink.client, canIdentify: { true })

    #expect(before == false)
    #expect(after)
    #expect(
        sink.calls == [
            .identify("user_a", set: [:], setOnce: [:]),
            .identify(
                "user_a",
                set: [
                    "catalog_size": .string(Bucket.count(1)), "storage_used": .string(Bucket.bytes(20_000_000)),
                    "fields_used": .strings(["title"]),
                ], setOnce: [:]),
        ])
}

@MainActor
@Test(.timeLimit(.minutes(1))) func identifyingCarriesTheSettingsTheStoreAndTheDeviceHold() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    let sink = RecordingAnalyticsSink()
    try await store.setMeta(.storage, to: StorageUsage(usedBytes: 0, quotaBytes: 0, maxFileBytes: 0))
    try await store.setMeta(.keepOffline, to: true)
    try await store.write { writer in
        try writer.put(
            UserSettings(
                audioQuality: "high", instruments: ["violin"], searchProviders: ["youtube", "newservice"],
                playFirst: "apple_music", newTuneGenre: "Reel", newTuneStatus: "learning"))
    }

    _ = await AccountSession.identify(
        userID: "user_a", withUsageIn: store, analytics: sink.client,
        deviceSettings: [.appearance(.dark), .textSize(2), .captureChannels(.stereo)], canIdentify: { true })

    guard case .identify(_, let set, _) = try #require(sink.calls.last) else {
        Issue.record("The last call is not an identify")
        return
    }
    #expect(set["setting_instruments"] == .strings(["violin"]))
    #expect(set["setting_audio_quality"] == .string("high"))
    #expect(set["setting_search_providers"] == .strings(["youtube", "other"]))
    #expect(set["setting_play_first"] == .string("apple_music"))
    #expect(set["setting_download_all"] == .bool(true))
    #expect(set["setting_new_tune_status"] == .string("learning"))
    #expect(set["setting_new_tune_genre_set"] == .bool(true))
    #expect(set["setting_appearance"] == .string("dark"))
    #expect(set["setting_text_size"] == .int(2))
    #expect(set["setting_capture_channels"] == .string("stereo"))
}

@MainActor
@Test(.timeLimit(.minutes(1))) func identifyingCarriesTheAssistiveTechnologyInUse() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    let sink = RecordingAnalyticsSink()

    _ = await AccountSession.identify(
        userID: "user_a", withUsageIn: store, analytics: sink.client, assistiveTech: [.voiceover, .boldText],
        canIdentify: { true })

    #expect(
        sink.calls == [
            .identify("user_a", set: ["assistive_tech": .strings(["voiceover", "bold_text"])], setOnce: [:])
        ]
    )
}

@MainActor
@Test(.timeLimit(.minutes(1))) func identifyingLeavesOutSettingsTheStoreHoldsNoValueFor() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    let sink = RecordingAnalyticsSink()
    try await store.setMeta(.storage, to: StorageUsage(usedBytes: 0, quotaBytes: 0, maxFileBytes: 0))

    _ = await AccountSession.identify(
        userID: "user_a", withUsageIn: store, analytics: sink.client, canIdentify: { true })

    guard case .identify(_, let set, _) = try #require(sink.calls.last) else {
        Issue.record("The last call is not an identify")
        return
    }
    #expect(set.keys.contains { $0.hasPrefix("setting_") } == false)
}

/// A blank genre counts as none, and a status this build does not know is left out.
@Test(.timeLimit(.minutes(1))) func syncedSettingsReadABlankGenreAsUnsetAndSkipAnUnknownStatus() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    try await store.write { writer in try writer.put(UserSettings(newTuneGenre: "  ", newTuneStatus: "mastered")) }

    let settings = try await store.read { try AccountSession.syncedSettings(in: $0) }

    #expect(settings.contains(.newTuneGenreSet(false)))
    #expect(settings.contains { $0.name == "new_tune_status" } == false)
}

/// The switch in Settings is on while AI may read either kind.
@Test(
    .timeLimit(.minutes(1)),
    arguments: [(nil, nil, false), (false, true, true), (true, nil, true)] as [(Bool?, Bool?, Bool)])
func syncedSettingsSayWhetherAIMayReadLists(photos: Bool?, text: Bool?, isAllowed: Bool) async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    try await store.write { writer in
        try writer.put(UserSettings(aiPhotosAllowed: photos, aiTextAllowed: text))
    }

    let settings = try await store.read { try AccountSession.syncedSettings(in: $0) }

    #expect(settings.contains(.readListsWithAI(isAllowed)))
}

/// The device's own settings are known at once; the synced ones only once a sync brings them.
@MainActor
@Test(.timeLimit(.minutes(1))) func identifyingBeforeASyncCarriesOnlyTheDeviceSettings() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    let sink = RecordingAnalyticsSink()
    try await store.write { writer in try writer.put(UserSettings(audioQuality: "high")) }

    _ = await AccountSession.identify(
        userID: "user_a", withUsageIn: store, analytics: sink.client, deviceSettings: [.appearance(.dark)],
        canIdentify: { true })

    #expect(sink.calls == [.identify("user_a", set: ["setting_appearance": .string("dark")], setOnce: [:])])
}

@MainActor
@Test(.timeLimit(.minutes(1))) func identifyingWithStoreUsageNeverRevivesAResetPerson() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    let sink = RecordingAnalyticsSink()
    try await store.setMeta(.storage, to: StorageUsage(usedBytes: 20_000_000, quotaBytes: 0, maxFileBytes: 0))

    let carried = await AccountSession.identify(
        userID: "user_a", withUsageIn: store, analytics: sink.client, canIdentify: { false })

    #expect(carried == false)
    #expect(sink.calls.isEmpty)
}

@Test func onlyASyncThatStoredTheUsageIdentifiesWithIt() {
    // A returning device still holds its last session's usage, so a sync whose storage
    // call failed must not count it as fresh.
    #expect(AccountSession.identifiesAfterSync(storedUsage: false, reported: false) == false)
    #expect(AccountSession.identifiesAfterSync(storedUsage: true, reported: false))
    #expect(AccountSession.identifiesAfterSync(storedUsage: true, reported: true) == false)
}

@Test func connectivityFiresOnceWhenGoingOnline() {
    var edge = ConnectivityEdge(wasOffline: true)
    let fired = [true, false, false, true, false].map { edge.update(isOffline: $0) }
    #expect(fired == [false, true, false, false, true])
}

@Test func cleanupKeepsEveryFolderAStoreStillUses() {
    let keep = AccountSession.foldersInUse(
        signedIn: "user_a", open: "user_b", opening: "user_c", closing: ["user_d"])
    #expect(keep == ["user_a", "user_b", "user_c", "user_d"])
    #expect(AccountSession.foldersInUse(signedIn: "user_a", open: nil, opening: nil, closing: []) == ["user_a"])
}

/// A cleared folder takes its saved token, unless its user is in use again by then, since a token
/// saved meanwhile belongs to their new session.
@MainActor
@Test func folderCleanupKeepsTheTokenOfAUserInUseAgain() async throws {
    let root = TemporaryRoot()
    try root.open("user_c").close()
    try root.open("user_d").close()
    let tokens = InMemorySessionTokens()
    try tokens.save("token-c", for: "user_c")
    try tokens.save("token-d", for: "user_d")

    try await AccountSession.deleteFolders(
        root: root.url, uploads: HookedUploads(), savedTokens: tokens, inUseNow: { ["user_d"] },
        keep: { ["user_a"] })

    #expect(try tokens.token(for: "user_c") == nil)
    #expect(try tokens.token(for: "user_d") == "token-d")
}

@MainActor
@Test func folderCleanupCancelsTheUploadsOfEveryUserWhoseFolderGoes() async throws {
    let root = TemporaryRoot()
    let folders = try ["user_a", "user_b"].map { userID in
        let folder = try root.folder().appending(path: userID, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    let uploads = HookedUploads()
    var keptUserIDs: [Set<String>] = []
    var folderExistedAtCancel: Bool?
    uploads.onCancelOthers = {
        keptUserIDs.append($0)
        folderExistedAtCancel = folderExists(folders[1])
    }

    try await AccountSession.deleteFolders(
        root: root.url, uploads: uploads, savedTokens: InMemorySessionTokens(), inUseNow: { [] },
        keep: { ["user_a"] })

    #expect(keptUserIDs == [["user_a"]])
    #expect(folderExistedAtCancel == true)
    #expect(folderExists(folders[0]))
    #expect(folderExists(folders[1]) == false)
}

private func folderExists(_ folder: URL) -> Bool {
    FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
}

@Test func aStoreOpenedOnlineDoesNotFireAgainForTheSameConnection() {
    // Opening a store resets the edge to the current state, since the launch sync covers it.
    var edge = ConnectivityEdge(wasOffline: false)
    let fired = edge.update(isOffline: false)
    #expect(fired == false)
}

/// A server that answers every call with nothing, counting requests. A push can be held until
/// the test releases it.
@MainActor
final class CountingSyncAPI: SyncAPI {
    var pushes = 0
    var pulls = 0
    var holdsPushes = false
    private(set) var heldPush: CheckedContinuation<Void, Never>?

    func push(_ changes: [Change]) async throws -> [PushResult] {
        pushes += 1
        if holdsPushes { await withCheckedContinuation { heldPush = $0 } }
        return changes.map { PushResult(table: $0.table, id: $0.id, status: .applied) }
    }

    func pull(since: Int64) async throws -> PullPage {
        pulls += 1
        // Lets a trigger queued behind this run coalesce into it.
        await Task.yield()
        return PullPage(rows: [], nextSince: since, hasMore: false)
    }

    func events(since: Int64) async throws -> EventsPage {
        EventsPage(rows: [], nextSince: since, hasMore: false)
    }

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

    func releasePush() {
        heldPush?.resume()
        heldPush = nil
    }
}

/// A flag the engine's offline check reads while a test flips it.
@MainActor
final class Offline {
    var isOn: Bool

    init(_ isOn: Bool) {
        self.isOn = isOn
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct SessionSyncTests {
    let root = TemporaryRoot()
    let store: CrosstuneStore
    let api = CountingSyncAPI()
    let offline = Offline(false)

    init() throws {
        store = try root.open()
    }

    func session(
        batchSize: Int = SyncEngine.pushBatchSize, uploads: any RecordingUploadTransport = UploadsDisabled()
    ) -> SessionSync {
        let offline = offline
        // Retries wait for good, so every run a test sees comes from a trigger.
        let engine = SyncEngine(
            store: store, api: api, uploads: uploads, isOffline: { offline.isOn }, batchSize: batchSize,
            sleep: { _ in try await Task.sleep(for: .seconds(86_400)) })
        return SessionSync(
            store: store, engine: engine, uploads: uploads, isActive: true, isOffline: offline.isOn)
    }

    /// As when the session ended by itself during a delete that then fails.
    @Test func resumingAfterShuttingDownTakesNoUploadEvents() async {
        let uploads = HookedUploads()
        let session = session(uploads: uploads)
        await session.stop()
        session.resume()
        let beforeShutDown = uploads.attachCount
        #expect(beforeShutDown == 2)

        session.shutDown()
        session.resume()

        #expect(uploads.attachCount == beforeShutDown)
        await session.finished()
    }

    @Test func resumingAfterAFailedSignOutDoesNotSyncByItself() async throws {
        let session = session()
        try await eventually { api.pulls > 0 }
        await session.sync()
        let beforeStop = api.pulls

        await session.stop()
        session.resume()
        // A sync queued by resume would coalesce into this run and add one more pull.
        await session.sync()

        #expect(api.pulls == beforeStop + 1)
        session.shutDown()
    }

    @Test func shuttingDownEndsAMultiBatchPushBeforeItsNextBatch() async throws {
        try await store.write { writer in
            try writer.put(Tune(title: "Leather Britches"))
            try writer.put(Tune(title: "Sally Goodin"))
        }
        api.holdsPushes = true
        let session = session(batchSize: 1)
        try await eventually { api.heldPush != nil }

        session.shutDown()
        api.releasePush()
        await session.finished()

        #expect(api.pushes == 1)
        #expect(api.pulls == 0)
        // The batch in flight at shutdown is dropped, so both changes stay queued.
        #expect(try await store.pendingChangeCount() == 2)
    }

    @Test func aStoreOpenedOnlineSyncsOnceForTheConnectionItOpenedOn() async throws {
        let session = session()
        try await eventually { api.pulls > 0 }
        await session.sync()
        let before = api.pulls

        session.connectivityChanged(isOffline: false)
        // A sync the edge fired would coalesce into this run and add one more pull.
        await session.sync()

        #expect(api.pulls == before + 1)
        session.shutDown()
    }

    @Test func aStoreOpenedOfflineSyncsWhenTheConnectionReturns() async throws {
        offline.isOn = true
        let session = session()
        await session.sync()
        #expect(api.pulls == 0)

        offline.isOn = false
        session.connectivityChanged(isOffline: false)

        try await eventually { api.pulls == 1 }
        session.shutDown()
    }
}

/// Answers every request with an empty 204 that marks the request as the one that created a
/// free account.
private struct FreeCreatedTransport: ClientTransport {
    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        (HTTPResponse(status: .noContent, headerFields: [HTTPField.Name("X-Account-Created")!: "free"]), nil)
    }
}

@MainActor
@Test(.timeLimit(.minutes(1))) func reportsACreatedFreeAccountToAnalytics() async throws {
    let sink = RecordingAnalyticsSink()
    let client = AccountSession.makeClient(
        origin: URL(string: "https://api.example.com")!, userID: "user_a", tokens: FixedToken(),
        savedTokens: InMemorySessionTokens(), clientVersion: "0.7.0",
        analytics: sink.client, transport: FreeCreatedTransport(), onUnauthorized: {}, onAccountDeleted: {},
        onUpdateRequired: {})

    _ = try await client.deleteMeV1MeDelete()

    #expect(sink.calls == [.capture("account_created", [:])])
}

/// Answers every request with a 500 that names its trace.
private struct ServerErrorTransport: ClientTransport {
    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        var fields = HTTPFields()
        fields[HTTPField.Name("X-Trace-ID")!] = "trace-1"
        return (HTTPResponse(status: .internalServerError, headerFields: fields), nil)
    }
}

@MainActor
@Test(.timeLimit(.minutes(1))) func notesAServerErrorAndItsTraceForDiagnostics() async throws {
    let sink = RecordingDiagnosticsSink()
    let client = AccountSession.makeClient(
        origin: URL(string: "https://api.example.com")!, userID: "user_a", tokens: FixedToken(),
        savedTokens: InMemorySessionTokens(), clientVersion: "0.7.0",
        analytics: .noop, diagnostics: sink.client, transport: ServerErrorTransport(), onUnauthorized: {},
        onAccountDeleted: {}, onUpdateRequired: {})

    _ = try? await client.deleteMeV1MeDelete()

    #expect(sink.serverErrors == [ServerErrorNote(status: 500, traceID: "trace-1")])
}

/// Answers every request with a 426, counting them.
private final class UpdateRequiredTransport: ClientTransport {
    private let sent = Mutex(0)

    var requests: Int { sent.withLock { $0 } }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        sent.withLock { $0 += 1 }
        return (HTTPResponse(status: .upgradeRequired), nil)
    }
}

/// `AccountSession` configures Clerk, so this drives the client and engine it builds, with the
/// client's 426 report flipping the offline check the session would.
@MainActor
@Test(.timeLimit(.minutes(1))) func aBlockedSessionKeepsItsOutbox() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    try await store.write { try $0.put(Tune(title: "Leather Britches")) }
    let transport = UpdateRequiredTransport()
    let updateRequired = Offline(false)
    let client = AccountSession.makeClient(
        origin: URL(string: "https://api.example.com")!, userID: "user_a", tokens: FixedToken(),
        savedTokens: InMemorySessionTokens(), clientVersion: "0.7.0",
        analytics: .noop, transport: transport, onUnauthorized: {}, onAccountDeleted: {},
        onUpdateRequired: { await MainActor.run { updateRequired.isOn = true } })
    let engine = SyncEngine(
        store: store,
        api: LiveSyncAPI(
            client: client,
            tokenClient: .tokenConfirm(origin: URL(string: "https://api.example.com")!, transport: transport)),
        uploads: UploadsDisabled(), isOffline: { updateRequired.isOn },
        sleep: { _ in try await Task.sleep(for: .seconds(86_400)) })

    await engine.sync()
    #expect(updateRequired.isOn)
    #expect(engine.status == .offline)
    await engine.sync()

    #expect(transport.requests == 1)
    #expect(try await store.pendingChangeCount() > 0)
    await engine.stopAndWait()
}

@Test func appleFailureNoteHoldsOnlyTheDomainAndCode() {
    let error = ASAuthorizationError(.canceled)
    let note = AccountSession.appleFailureNote(error)
    #expect(note.contains(ASAuthorizationError.errorDomain))
    #expect(note.contains(String(ASAuthorizationError.canceled.rawValue)))
}

private final class RegionTransport: ClientTransport {
    private let sent = Mutex<[HTTPRequest]>([])
    let status: HTTPResponse.Status
    let body: String

    init(status: HTTPResponse.Status = .ok, body: String) {
        self.status = status
        self.body = body
    }

    var requests: [HTTPRequest] { sent.withLock { $0 } }

    func send(
        _ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        sent.withLock { $0.append(request) }
        return (HTTPResponse(status: status, headerFields: [.contentType: "application/json"]), HTTPBody(self.body))
    }
}

@Test(.timeLimit(.minutes(1))) func theRegionRequestWorksSignedOutAndCarriesNoToken() async throws {
    let transport = RegionTransport(body: #"{"country":"FR","consent_required":true}"#)

    let region = try await Region.fetch(origin: URL(string: "https://api.example.com")!, transport: transport)

    #expect(region == Region(consentRequired: true))
    let request = try #require(transport.requests.first)
    #expect(request.path == "/v1/region")
    #expect(request.headerFields[.authorization] == nil)
}

@Test(.timeLimit(.minutes(1))) func anUnknownCountryComesBackWithNoAnswer() async throws {
    let transport = RegionTransport(body: #"{"country":null,"consent_required":null}"#)
    let region = try await Region.fetch(origin: URL(string: "https://api.example.com")!, transport: transport)
    #expect(region == Region(consentRequired: nil))
}

@Test(.timeLimit(.minutes(1))) func aFailedRegionRequestThrows() async {
    let transport = RegionTransport(status: .internalServerError, body: "{}")
    await #expect(throws: APIStatusError.self) {
        try await Region.fetch(origin: URL(string: "https://api.example.com")!, transport: transport)
    }
}

/// The app opened with no account, on the catalog that belongs to this device.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct DeviceStoreTests {
    let root = TemporaryRoot()
    let suite = TemporaryDefaults("device-store")
    private let account = SettableClerk()

    func launch() -> AccountSession {
        AccountSession.forTesting(
            services: SessionServices(
                account: account, tokens: FixedToken(), savedTokens: InMemorySessionTokens(),
                ownerCheck: FixedDeviceOwnerCheck(answer: true), transport: UnavailableTransport(),
                watchesNetwork: false, removeExports: {}),
            remembered: RememberedUser(defaults: suite.defaults), root: root.url, uploads: HookedUploads())
    }

    func deviceFolder() throws -> URL {
        try CrosstuneStore.folder(for: CrosstuneStore.deviceStoreID, in: root.url)
    }

    @Test func startOpensTheDeviceStore() async throws {
        let session = launch()
        session.phaseChanged()
        #expect(session.phase == .signedOut)

        session.start()

        #expect(session.phase == .device)
        #expect(session.isDevice)
        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
        #expect(session.deviceCatalogExists)
    }

    @Test func deviceStoreNeverSyncs() async throws {
        let session = launch()
        session.start()
        try await eventually { session.store != nil }
        session.sceneActivityChanged(isActive: true)

        #expect(session.syncEngine == nil)
        // No account has no session to confirm, so a network is all it needs, as the Plan sheet
        // loads its offers only while this is false.
        #expect(session.isOffline == false)
    }

    @Test func confirmedSignInKeepsTheDeviceFolder() async throws {
        let session = launch()
        session.start()
        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
        let stale = root.url.appending(path: "user_z", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)

        account.user = ClerkAccountUser(id: "user_a", createdAt: .distantPast)
        session.clerkUserChanged()
        session.phaseChanged()

        #expect(session.phase == .signedIn(userID: "user_a", confirmed: true))
        try await eventually { session.store?.userID == "user_a" }
        // Both folders go in one pass, so once the stale one is gone the device's had its chance.
        try await eventually { !folderExists(stale) }
        #expect(folderExists(try deviceFolder()))
    }

    /// The screens of a catalog start again only for another person. The same one could lose a recording.
    @Test func onlyAnotherAccountChangesTheIdentityOfTheScreens() async throws {
        let session = launch()
        func signIn(_ userID: String?) {
            account.user = userID.map { ClerkAccountUser(id: $0, createdAt: .distantPast) }
            session.clerkUserChanged()
            session.phaseChanged()
        }
        session.start()
        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }
        signIn("user_a")
        try await eventually { session.store?.userID == "user_a" }
        #expect(session.accountChangeCount == 0)

        // As on a return to the app, and after the session ended.
        session.phaseChanged()
        signIn(nil)
        try await eventually { session.store?.userID != "user_a" }
        signIn("user_a")
        try await eventually { session.store?.userID == "user_a" }
        #expect(session.accountChangeCount == 0)

        signIn("user_b")
        try await eventually { session.store?.userID == "user_b" }
        #expect(session.accountChangeCount == 1)
    }

    @Test func newerDeviceCatalogAsksForAnUpdate() async throws {
        let written = try root.open(CrosstuneStore.deviceStoreID)
        try await written.write { writer in try writer.put(Tune(title: "Cluck Old Hen")) }
        try await written.setMeta(.deviceCatalogFormat, to: DeviceCatalog.formatVersion + 1)
        try written.close()
        let session = launch()

        session.start()

        try await eventually { session.storeFailure == .updateRequired }
        #expect(session.store == nil)
        #expect(folderExists(try deviceFolder()))
    }

    @Test func newerAccountStoreAsksForAnUpdateAndStaysOnDisk() async throws {
        let written = try root.open("user_a")
        try await written.write { writer in try writer.put(Tune(title: "Cluck Old Hen")) }
        let folder = written.folder
        try written.close()
        let file = folder.appending(path: CrosstuneStore.databaseFileName).path(percentEncoded: false)
        let database = try DatabaseQueue(path: file)
        try await database.write { db in
            try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('future')")
        }
        try database.close()
        let session = launch()
        session.start()
        try await eventually { session.store?.userID == CrosstuneStore.deviceStoreID }

        account.user = ClerkAccountUser(id: "user_a", createdAt: .distantPast)
        session.clerkUserChanged()
        session.phaseChanged()

        try await eventually { session.storeFailure == .updateRequired }
        #expect(session.store == nil)
        #expect(folderExists(folder))
    }

    @Test func launchWithoutAccountReturnsToTheDeviceStore() async throws {
        let first = launch()
        first.start()
        try await eventually { first.store?.userID == CrosstuneStore.deviceStoreID }
        try #require(first.store).close()
        account.isLoaded = false

        let relaunched = launch()
        relaunched.phaseChanged()

        #expect(relaunched.phase == .device)
        try await eventually { relaunched.store?.userID == CrosstuneStore.deviceStoreID }
    }

    @Test func aChangeOfEmailMarksTheSignedInUserAsATestAccount() {
        let sink = RecordingAnalyticsSink()
        let session = AccountSession.forTesting(
            services: SessionServices(
                account: account, tokens: FixedToken(), savedTokens: InMemorySessionTokens(),
                ownerCheck: FixedDeviceOwnerCheck(answer: true), transport: UnavailableTransport(),
                watchesNetwork: false, removeExports: {}),
            remembered: RememberedUser(defaults: suite.defaults), root: root.url, analytics: sink.client,
            uploads: HookedUploads())
        account.user = ClerkAccountUser(id: "user_a", createdAt: .distantPast, isTestAccount: false)
        session.clerkUserChanged()

        account.user = ClerkAccountUser(id: "user_a", createdAt: .distantPast, isTestAccount: true)
        session.clerkTestAccountChanged()
        // A new user is identified by the user change, never by this one.
        account.user = ClerkAccountUser(id: "user_b", createdAt: .distantPast, isTestAccount: false)
        session.clerkTestAccountChanged()

        let marks = sink.calls.compactMap { call -> AnalyticsValue? in
            guard case .identify(_, let set, _) = call else { return nil }
            return set["test_account"]
        }
        #expect(marks == [.bool(false), .bool(true)])
        #expect(!sink.calls.contains { if case .identify("user_b", _, _) = $0 { true } else { false } })
    }

    @Test func aClerkUserWinsOverStartingWithoutAnAccount() {
        account.user = ClerkAccountUser(id: "user_a", createdAt: .distantPast)
        let session = launch()

        session.start()

        #expect(session.phase == .signedIn(userID: "user_a", confirmed: true))
        #expect(!session.isDevice)
        #expect(!RememberedUser(defaults: suite.defaults).startedWithoutAccount)
    }
}
