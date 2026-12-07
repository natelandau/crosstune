import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneShare
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

/// The app hands the share extension the signed-in user's tunes and limits, adds what the
/// extension saved for that user only, and drops a user's shared items only when they leave.
@MainActor
@Suite struct ShareHostTests {
    private let root = TemporaryRoot()
    private let sink = RecordingAnalyticsSink()

    private var container: ShareContainer { ShareContainer(root: root.url.appending(path: "group")) }

    private func host() -> ShareHost {
        ShareHost(
            container: container,
            intake: ShareIntake(container: container, resolve: nil, analytics: sink.client))
    }

    /// Closes the host's store and waits for everything it started, so nothing outlives the test.
    private func finish(_ host: ShareHost) async {
        host.storeChanged(nil)
        await host.settled()
    }

    private func shareAudio(_ fileName: String, userID: String, decodable: Bool = true, bytes: Int = 1_000) throws {
        let folder = root.url.appending(path: "picked-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: fileName)
        try writeTestAudio(to: file, decodable: decodable, bytes: bytes)
        try ShareInbox.add(
            .audio(
                fileName: fileName, sharedName: fileName, label: fileName,
                sharedAt: Int64(Date.now.timeIntervalSince1970 * 1000)),
            audioFrom: file, userID: userID,
            in: container)
    }

    private func recordings(_ store: CrosstuneStore) async throws -> [Recording] {
        try await store.read { db in try Recording.fetchAll(db) }
    }

    private func folderExists(_ userID: String) -> Bool {
        FileManager.default.fileExists(atPath: container.userFolder(userID).path(percentEncoded: false))
    }

    /// Opens `userID`'s store with one tune and waits until the host has written its list.
    private func openPublished(_ userID: String, on host: ShareHost) async throws -> CrosstuneStore {
        let store = try root.open(userID)
        _ = try await Commands(store: store).createTitleOnly(title: "Drowsy Maggie")
        host.storeChanged(store)
        try await eventually { !ShareTuneList.read(userID: userID, in: container).isEmpty }
        return store
    }

    @Test func publishesTheTuneListAndUpdatesIt() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        let first = try await commands.createTitleOnly(title: "Drowsy Maggie")
        try await commands.updateTune(first.tuneID, patch: TunePatch(key: .value("D"), tuneType: .value("Reel")))
        let host = host()

        host.storeChanged(store)
        try await eventually {
            ShareTuneList.read(userID: store.userID, in: container)
                == [ShareTuneEntry(id: first.tuneID, title: "Drowsy Maggie", detail: "Reel · D")]
        }

        let second = try await commands.createTitleOnly(title: "The Silver Spear")
        try await eventually {
            ShareTuneList.read(userID: store.userID, in: container).map(\.id) == [first.tuneID, second.tuneID]
        }
        await finish(host)
    }

    @Test func publishesTheFileLimit() async throws {
        let store = try root.open()
        let host = host()
        host.storeChanged(store)

        try await store.setMeta(.storage, to: StorageUsage(usedBytes: 0, quotaBytes: 1_000_000, maxFileBytes: 500))

        try await eventually {
            ShareAccount.read(userID: store.userID, in: container) == ShareAccount(maxFileBytes: 500)
        }
        await finish(host)
    }

    @Test func setsAndClearsTheCurrentUser() async throws {
        let store = try root.open()
        let host = host()

        host.storeChanged(store)
        #expect(container.currentUserID() == store.userID)

        host.storeChanged(nil)
        #expect(container.currentUserID() == nil)
        await finish(host)
    }

    @Test func readsOnlyTheSignedInUsersInbox() async throws {
        try shareAudio("memo.m4a", userID: "user_a")
        let store = try root.open("user_b")
        let host = host()
        host.storeChanged(store)

        await host.becameActive()

        #expect(try await recordings(store).isEmpty)
        #expect(ShareInbox.pending(userID: "user_a", in: container).count == 1)
        await finish(host)
    }

    /// Without an account, the extension saves for the device catalog and the app adds it there.
    @Test func shareExtensionAddsToTheDeviceStore() async throws {
        let store = try root.open(CrosstuneStore.deviceStoreID)
        let host = host()
        host.storeChanged(store)
        let sheet = ShareSheetModel(container: container)
        let userID = try #require(sheet.userID)
        try shareAudio("memo.m4a", userID: userID)

        await host.becameActive()

        #expect(try await recordings(store).count == 1)
        #expect(ShareInbox.pending(userID: CrosstuneStore.deviceStoreID, in: container).isEmpty)
        await finish(host)
    }

    /// A store that closes without a leave, as when the session expires, keeps the user's items.
    @Test func keepsTheFolderWhenTheStoreClosesWithoutALeave() async throws {
        let host = host()
        _ = try await openPublished("user_a", on: host)

        await finish(host)

        #expect(folderExists("user_a"))
    }

    /// Signing out and deleting the account both report the user who left.
    @Test func removesTheFolderOfAUserWhoLeft() async throws {
        let host = host()
        _ = try await openPublished("user_a", on: host)

        host.userLeft("user_a", consent: .keepWorkServerLacks)
        await host.settled()

        #expect(!folderExists("user_a"))
        #expect(container.currentUserID() == nil)
        await finish(host)
    }

    /// The person confirmed the delete on a screen that listed what only this device holds.
    @Test func aConfirmedRemovalRemovesItemsNotYetAdded() async throws {
        try shareAudio("memo.m4a", userID: "user_a")
        let host = host()

        host.userLeft("user_a", consent: .personConfirmed)
        await host.settled()

        #expect(!folderExists("user_a"))
        await finish(host)
    }

    @Test func keepsTheFolderWhenTheSameUserSignsInAgain() async throws {
        let host = host()
        let store = try await openPublished("user_a", on: host)

        host.userLeft("user_a", consent: .keepWorkServerLacks)
        host.storeChanged(store)
        await host.settled()

        #expect(folderExists("user_a"))
        await finish(host)
    }

    /// The device catalog's folder stays, since its items move into the account with its tunes.
    @Test func removesOtherUsersFoldersButTheDeviceCatalogsOnAConfirmedSignIn() async throws {
        try ShareTuneList.write([], userID: "user_a", in: container)
        try shareAudio("memo.m4a", userID: "user_b")
        try shareAudio("memo.m4a", userID: CrosstuneStore.deviceStoreID)
        let host = host()

        host.signInConfirmed("user_b")
        await host.settled()

        #expect(!folderExists("user_a"))
        #expect(folderExists("user_b"))
        #expect(ShareInbox.pending(userID: CrosstuneStore.deviceStoreID, in: container).count == 1)
        await finish(host)
    }

    /// The kept-data screens name each item not yet added by its file name, so a Delete never
    /// removes one unseen.
    @Test func itemsNotYetAddedAreNamedByTheirFile() async throws {
        try shareAudio("memo.m4a", userID: "user_a")
        let host = host()

        let shared = host.itemsNotYetAdded

        #expect(shared.users() == ["user_a"])
        let items = shared.items("user_a")
        #expect(items.listed.map(\.title) == ["memo.m4a"])
        #expect(items.listed.map(\.kind) == [.sharedItem])
        #expect(items.exported.map { "\($0.name).\($0.fileExtension ?? "")" } == ["memo.m4a"])
        #expect(shared.items("user_b").listed.isEmpty)
    }

    /// The list shows only what Export can write, so an audio item whose file is gone is in neither.
    @Test func anItemWhoseAudioIsGoneIsNeitherListedNorExported() async throws {
        try shareAudio("memo.m4a", userID: "user_a")
        try shareAudio("gone.m4a", userID: "user_a")
        let gone = try #require(
            ShareInbox.pending(userID: "user_a", in: container).first { $0.audioFile?.lastPathComponent == "gone.m4a" })
        try FileManager.default.removeItem(at: try #require(gone.audioFile))

        let items = host().itemsNotYetAdded.items("user_a")

        #expect(items.listed.map(\.title) == ["memo.m4a"])
        #expect(items.exported.map(\.name) == ["memo"])
    }

    /// An item not yet added exists nowhere else, as a recording that never uploaded.
    @Test func anItemNotYetAddedWaitsForItsUserToSignInAgain() async throws {
        try shareAudio("memo.m4a", userID: "user_a")
        let host = host()

        host.userLeft("user_a", consent: .keepWorkServerLacks)
        host.signInConfirmed("user_b")
        await host.settled()
        #expect(ShareInbox.pending(userID: "user_a", in: container).count == 1)

        let store = try root.open("user_a")
        host.storeChanged(store)
        try await eventually { try await recordings(store).count == 1 }
        #expect(ShareInbox.pending(userID: "user_a", in: container).isEmpty)
        await finish(host)
    }

    @Test func addsWhatWasSharedOnTheDeviceToTheAccountItsTunesMovedInto() async throws {
        try shareAudio("memo.m4a", userID: CrosstuneStore.deviceStoreID)
        let host = host()
        let store = try await openPublished("user_a", on: host)

        #expect(await host.moveDeviceItems(into: "user_a"))

        try await eventually { try await recordings(store).count == 1 }
        #expect(ShareInbox.pending(userID: CrosstuneStore.deviceStoreID, in: container).isEmpty)
        #expect(ShareInbox.pending(userID: "user_a", in: container).isEmpty)
        await finish(host)
    }

    /// The device catalog's folder goes only once its items are out, so a failed move loses none.
    @Test func keepsWhatWasSharedOnTheDeviceWhenMovingItFails() async throws {
        try shareAudio("memo.m4a", userID: CrosstuneStore.deviceStoreID)
        let host = host()
        // A file where the account's inbox goes, so the move cannot make it.
        let accountFolder = container.userFolder("user_a")
        try FileManager.default.createDirectory(at: accountFolder, withIntermediateDirectories: true)
        let blocker = accountFolder.appending(path: "inbox")
        try Data().write(to: blocker)

        #expect(await !host.moveDeviceItems(into: "user_a"))
        #expect(ShareInbox.pending(userID: CrosstuneStore.deviceStoreID, in: container).count == 1)

        try FileManager.default.removeItem(at: blocker)
        #expect(await host.moveDeviceItems(into: "user_a"))
        #expect(ShareInbox.pending(userID: CrosstuneStore.deviceStoreID, in: container).isEmpty)
        #expect(ShareInbox.pending(userID: "user_a", in: container).count == 1)
        await finish(host)
    }

    /// Two files are shared to an account that holds `held` recordings on a plan that plays five.
    @Test(arguments: [
        (held: 2, fillsLastPlace: false, showsPlan: false), (3, true, false), (4, true, true), (5, false, true),
    ])
    func addsSharedRecordingsAndSaysWhatTheyDidToThePlan(
        held: Int, fillsLastPlace: Bool, showsPlan: Bool
    ) async throws {
        let store = try root.open()
        try await storeEntitlement(store, source: nil)
        try await storeAcceptedRecordings(store, count: held)
        try shareAudio("one.m4a", userID: store.userID)
        try shareAudio("two.m4a", userID: store.userID)
        let host = host()
        host.storeChanged(store)

        await host.becameActive()

        #expect(try await recordings(store).count == held + 2)
        #expect(host.plan.take() == showsPlan)
        #expect(!host.plan.take())
        let places = RecordingPlaces(store: store, analytics: sink.client)
        await places.saved(host.addedRecordings.take())
        #expect((places.banner != nil) == fillsLastPlace)
        await finish(host)
    }

    @Test func holdsRefusedFilesUntilTaken() async throws {
        let store = try root.open()
        try await store.setMeta(.storage, to: StorageUsage(usedBytes: 0, quotaBytes: 1_000_000, maxFileBytes: 500))
        try shareAudio("long.m4a", userID: store.userID)
        let host = host()
        host.storeChanged(store)

        await host.becameActive()

        let expected = [SharedFileRefusal(fileName: "long.m4a", message: AudioFileCheck.tooLarge(500))]
        #expect(host.refusals.take() == expected)
        #expect(host.refusals.take().isEmpty)
        await finish(host)
    }

    @Test func dropsRefusedFilesAndThePlanWhenTheUserChanges() async throws {
        let store = try root.open()
        try await store.setMeta(.storage, to: StorageUsage(usedBytes: 0, quotaBytes: 1_000_000, maxFileBytes: 500))
        try await storeEntitlement(store, source: nil)
        try await storeAcceptedRecordings(store, count: 5)
        try shareAudio("long.m4a", userID: store.userID)
        try shareAudio("memo.m4a", userID: store.userID, decodable: false, bytes: 100)
        let host = host()
        host.storeChanged(store)
        await host.becameActive()

        host.storeChanged(try root.open("user_b"))

        #expect(host.refusals.take().isEmpty)
        #expect(!host.plan.take())
        await finish(host)
    }
}
