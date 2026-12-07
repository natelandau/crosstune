import CrosstuneAuth
import CrosstuneStore
import Testing

@testable import CrosstuneUI

/// Sign-out with only recordings and scans that cannot reach the account asks before it deletes them,
/// and asks again after Export first.
@MainActor
struct UnsendableFilesAskTests {
    let unsendableFiles = UnsendableFiles(recordingIDs: ["r1", "r2", "r3"], scanIDs: ["p1", "p2"])

    @Test func signOutWithOnlyUnsendableFilesAsks() throws {
        let ask = UnsendableFilesAsk()

        #expect(ask.signOutRefused(AccountSession.LeaveError.onlyUnsendableFiles(unsendableFiles)))

        #expect(ask.isAsking)
        #expect(
            UnsendableFilesText.title(try #require(ask.unsendableFiles), device: "iPhone")
                == AddDeviceTunesText.deleteTitle(
                    CatalogContentCounts(tunes: 0, recordings: 3, scans: 2), device: "iPhone"))
    }

    /// The ask names the server's refusal only for the files it refused.
    @Test(
        arguments: [
            ([], .noRoomInPlan),
            (["r1", "r2", "r3", "p1", "p2"], .refused),
            (["r1"], .someOfEach),
        ] as [(Set<String>, UnsendableFiles.Reason)])
    func reasonFollowsWhichFilesTheServerRefused(refusedIDs: Set<String>, reason: UnsendableFiles.Reason) {
        let files = UnsendableFiles(
            recordingIDs: unsendableFiles.recordingIDs, scanIDs: unsendableFiles.scanIDs, refusedIDs: refusedIDs)

        #expect(files.reason == reason)
    }

    @Test func otherRefusalsAreNotAsked() {
        let ask = UnsendableFilesAsk()

        #expect(!ask.signOutRefused(AccountSession.LeaveError.unsyncedChanges))

        #expect(!ask.isAsking)
        #expect(ask.unsendableFiles == nil)
    }

    @Test func exportFirstOpensTheExportThenAsksAgain() {
        let ask = UnsendableFilesAsk()
        _ = ask.signOutRefused(AccountSession.LeaveError.onlyUnsendableFiles(unsendableFiles))

        ask.exportFirst()
        #expect(ask.isExporting)
        #expect(!ask.isAsking)

        ask.exportClosed()
        #expect(!ask.isExporting)
        #expect(ask.isAsking)
        #expect(ask.unsendableFiles == unsendableFiles)
    }

    @Test func deleteAndSignOutPassesTheFilesTheAskShowed() {
        let ask = UnsendableFilesAsk()
        _ = ask.signOutRefused(AccountSession.LeaveError.onlyUnsendableFiles(unsendableFiles))

        #expect(ask.deleteAndSignOut() == unsendableFiles)

        #expect(!ask.isAsking)
        #expect(ask.unsendableFiles == nil)
    }

    @Test func cancelForgetsTheAsk() {
        let ask = UnsendableFilesAsk()
        _ = ask.signOutRefused(AccountSession.LeaveError.onlyUnsendableFiles(unsendableFiles))

        ask.cancel()
        ask.exportClosed()

        #expect(!ask.isAsking)
        #expect(ask.askedFiles == unsendableFiles)
    }
}
