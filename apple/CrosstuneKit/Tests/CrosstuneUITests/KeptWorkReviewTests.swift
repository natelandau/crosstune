import CrosstuneAuth
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

/// Answers the device owner check with a fixed answer, and counts how often it was asked.
@MainActor
private final class OwnerCheck {
    let answer: Bool
    var asked = 0

    init(answer: Bool) {
        self.answer = answer
    }

    // periphery:ignore:parameters reason - required by the protocol
    func confirm(reason: String) async -> Bool {
        asked += 1
        return answer
    }
}

/// The signed-out page's notices of what this device kept, and the Review that shows it only to
/// the device owner.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct KeptWorkReviewTests {
    let root = TemporaryRoot()

    private func notices(_ accounts: [KeptAccounts.Account], owner: OwnerCheck = OwnerCheck(answer: true)) async
        -> KeptDataNotices
    {
        let notices = KeptDataNotices(list: { accounts }, confirmOwner: owner.confirm(reason:))
        await notices.refresh()
        return notices
    }

    nonisolated static let kept = KeptAccounts.Account(userID: "user_b", isDeleted: false)
    nonisolated static let keptToo = KeptAccounts.Account(userID: "user_c", isDeleted: false)
    nonisolated static let deleted = KeptAccounts.Account(userID: "user_d", isDeleted: true)

    @Test func theCopyMatchesTheWeb() throws {
        try expectMatchesWeb(
            "web/src/features/account/keptDataCopy.ts",
            [
                ("KEPT_WORK_REVIEW_TITLE", KeptWorkReview.title),
                ("KEPT_WORK_NOTICE", SignedOutCopy.keptWorkNotice),
                ("DELETED_ACCOUNT_NOTICE", SignedOutCopy.deletedAccountNotice),
                ("REVIEW", SignedOutCopy.review),
                ("DELETE_KEPT_CONFIRM_TITLE", KeptWorkReview.deleteConfirmTitle),
                ("DELETE_KEPT_CONFIRM_BODY", KeptWorkReview.deleteConfirmMessage),
            ])
        try expectMatchesWeb(
            "web/src/ui/confirmCopy.ts",
            [
                ("DELETE", KeptWorkReview.deleteConfirm),
                ("CANCEL", KeptWorkReview.deleteCancel),
            ])
    }

    /// Each kind of kept folder has one notice, however many folders of it there are, so the page
    /// never tells how many accounts left something here.
    @Test(
        arguments: [
            ([], []),
            ([kept], [KeptDataNotice.keptWork]),
            ([kept, keptToo], [.keptWork]),
            ([deleted], [.deletedAccount]),
            ([deleted, kept], [.keptWork, .deletedAccount]),
        ] as [([KeptAccounts.Account], [KeptDataNotice])])
    func eachKindOfKeptFolderHasOneNotice(accounts: [KeptAccounts.Account], expected: [KeptDataNotice]) async {
        let notices = await notices(accounts)

        #expect(notices.notices == expected)
    }

    /// A second Review while the owner check is still up asks nothing, so a double tap never
    /// queues a second system prompt.
    @Test func reviewAsksForTheOwnerOnceWhileTheCheckIsUp() async throws {
        var asked = 0
        var answer: CheckedContinuation<Bool, Never>?
        let notices = KeptDataNotices(
            list: { [Self.kept] },
            confirmOwner: { _ in
                asked += 1
                return await withCheckedContinuation { answer = $0 }
            })
        await notices.refresh()

        let first = Task { await notices.review(.keptWork) }
        try await eventually { answer != nil }
        #expect(notices.isConfirmingOwner)
        await notices.review(.keptWork)
        answer?.resume(returning: true)
        await first.value

        #expect(asked == 1)
        #expect(!notices.isConfirmingOwner)
        #expect(notices.review == .keptWork(userIDs: ["user_b"]))
    }

    /// Without the device owner's check, Review shows nothing and the page stays as it was.
    @Test(arguments: [KeptDataNotice.keptWork, .deletedAccount])
    func reviewShowsNothingUntilTheOwnerIsConfirmed(notice: KeptDataNotice) async {
        let owner = OwnerCheck(answer: false)
        let notices = await notices([Self.kept, Self.deleted], owner: owner)

        await notices.review(notice)

        #expect(owner.asked == 1)
        #expect(notices.review == nil)
    }

    /// Once the owner is confirmed, Review shows every kept folder of its kind, or a deleted
    /// account's screen, and asks again each time it is chosen.
    @Test(arguments: [
        (KeptDataNotice.keptWork, KeptDataReview.keptWork(userIDs: ["user_b", "user_c"])),
        (.deletedAccount, .deletedAccount(userID: "user_d")),
    ])
    func reviewAfterTheOwnerIsConfirmedShowsWhatWasKept(notice: KeptDataNotice, expected: KeptDataReview) async {
        let owner = OwnerCheck(answer: true)
        let notices = await notices([Self.kept, Self.keptToo, Self.deleted], owner: owner)

        await notices.review(notice)
        #expect(notices.review == expected)
        notices.review = nil
        await notices.review(notice)

        #expect(owner.asked == 2)
        #expect(notices.review == expected)
    }

    /// A kept store holding one recording that never uploaded, and one whose audio is on the
    /// server and this device.
    func keptStore() async throws -> CrosstuneStore {
        let store = try await storeWithAudioOnDevice(root)
        try Data("audio".utf8).write(to: store.audioFolder.appending(path: "r3.m4a"))
        try await store.write { writer in
            try writer.put(Recording(id: "r3", createdAt: noon, tuneID: nil, source: "microphone", addedAt: noon))
            try RecordingFile(id: "r3", localState: .captured, fileName: "r3.m4a", bytes: 5).insert(writer.db)
        }
        return store
    }

    func keptWorkModel(_ store: CrosstuneStore) -> KeptDataModel {
        KeptDataModel(
            userID: store.userID, list: KeptWorkReview.listedItems, open: { _, _ in store }, remove: { _ in })
    }

    /// Review lists only what the server lacks, since the rest comes back with a sign-in.
    @Test func reviewListsTheWorkTheServerLacksWithExport() async throws {
        let model = keptWorkModel(try await keptStore())

        await model.load()

        #expect(model.contents.map(\.id) == ["r3"])
        #expect(model.export != nil)
    }
}
