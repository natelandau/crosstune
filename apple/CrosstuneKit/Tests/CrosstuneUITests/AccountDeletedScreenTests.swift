import CrosstuneAuth
import CrosstuneExport
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneStore
@testable import CrosstuneUI

/// Records each removal the screen asks for, and whether the screen's store was closed by then.
@MainActor
private final class Removals {
    var removed: [String] = []
    var storeClosedAtRemoval: [Bool] = []
    var fails = false
    /// The model under test, to read its state while a removal runs.
    weak var model: KeptDataModel?
    var deletingAtRemoval: [Bool] = []
}

private struct RemovalFailed: LocalizedError {
    var errorDescription: String? { "The folder could not be removed." }
}

/// A store for `userID` holding one recording whose audio is on this device, and one ready
/// recording whose audio never reached it.
@MainActor
func storeWithAudioOnDevice(_ root: TemporaryRoot, userID: String = "user_b") async throws -> CrosstuneStore {
    let store = try root.open(userID)
    try Data("audio".utf8).write(to: store.audioFolder.appending(path: "r1.m4a"))
    try await store.write { writer in
        try writer.put(Recording(id: "r1", createdAt: noon, tuneID: nil, source: "microphone", addedAt: noon))
        try RecordingFile(id: "r1", localState: .uploaded, fileName: "r1.m4a", bytes: 5).insert(writer.db)
        try writer.put(
            Recording(
                id: "r2", createdAt: noon, tuneID: nil, source: "microphone", addedAt: noon, state: "ready",
                playbackMime: "audio/mpeg"))
    }
    return store
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct AccountDeletedScreenTests {
    let root = TemporaryRoot()
    private let removals = Removals()

    func keptStore() async throws -> CrosstuneStore {
        try await storeWithAudioOnDevice(root)
    }

    func model(open: @escaping @MainActor (String) async throws -> CrosstuneStore?) -> KeptDataModel {
        let removals = removals
        var opened: CrosstuneStore?
        let model = KeptDataModel(
            userID: "user_b", list: { try await $0.listAudioOnDevice() },
            open: { userID, _ in
                opened = try await open(userID)
                return opened
            },
            remove: { userID in
                removals.removed.append(userID)
                removals.storeClosedAtRemoval.append(opened?.isClosed ?? true)
                removals.deletingAtRemoval.append(removals.model?.isDeleting ?? false)
                if removals.fails { throw RemovalFailed() }
            })
        removals.model = model
        return model
    }

    @Test func theCopyMatchesTheWeb() throws {
        try expectMatchesWeb(
            "web/src/features/account/keptDataCopy.ts",
            [
                ("ACCOUNT_DELETED_TITLE", AccountDeletedScreen.title),
                ("ACCOUNT_DELETED_BODY_WITH_LIST", AccountDeletedScreen.bodyWithList),
                ("ACCOUNT_DELETED_BODY_EMPTY", AccountDeletedScreen.bodyEmpty),
                ("EXPORT_ONE_ITEM", ExportRecordingsButton.oneItemTitle),
                ("DELETE_EVERYTHING_FROM_DEVICE", AccountDeletedScreen.deleteEverything),
                ("DELETE_EVERYTHING_CONFIRM_TITLE", AccountDeletedScreen.deleteConfirmTitle),
                ("DELETE_EVERYTHING_CONFIRM_BODY", AccountDeletedScreen.deleteConfirmMessage),
            ])
        let template = try #require(
            try webTemplate("exportItemsLabel", in: "web/src/features/account/keptDataCopy.ts"))
        #expect(ExportRecordingsButton.title(count: 3) == template.replacing("${shownCount}", with: "3"))
        try expectMatchesWeb(
            "web/src/ui/confirmCopy.ts",
            [
                ("DELETE", AccountDeletedScreen.deleteConfirm),
                ("CANCEL", AccountDeletedScreen.deleteCancel),
            ])
    }

    @Test(arguments: [(1, "Export 1 Item"), (2, "Export 2 Items"), (12, "Export 12 Items")])
    func theExportButtonCountsTheListedItems(count: Int, title: String) {
        #expect(ExportRecordingsButton.title(count: count) == title)
    }

    /// Only a recording whose audio is on this device can be saved, so only it is listed.
    @Test func aDeletedAccountListsTheAudioOnThisDeviceWithExport() async throws {
        let store = try await keptStore()
        let model = model { _ in store }

        await model.load()

        #expect(model.contents.map(\.id) == ["r1"])
        #expect(model.export != nil)
    }

    enum NothingListed: CaseIterable {
        case emptyStore, noFolder
    }

    /// Nothing disappears unseen: with nothing to list, the screen still waits for Delete.
    @Test(arguments: NothingListed.allCases)
    func aDeletedAccountWithNothingToListShowsTheEmptyForm(_ nothing: NothingListed) async throws {
        let root = root
        let model = model { _ in
            switch nothing {
            case .emptyStore: try root.open("user_b")
            case .noFolder: nil
            }
        }

        await model.load()

        #expect(model.contents.isEmpty)
        #expect(model.isLoaded)
        #expect(model.export == nil)
        #expect(model.canDelete)
    }

    /// A folder whose contents cannot be listed may hold anything, so Delete is not offered. One a
    /// newer build wrote asks for the update instead, and any other says the listing failed.
    @Test(arguments: [
        (CrosstuneStore.WrittenByNewerBuild(format: nil) as any Error, KeptDataModel.LoadFailure.writtenByNewerBuild),
        (RemovalFailed(), .unreadable),
    ])
    func aFolderThatCannotBeListedOffersNoDelete(error: any Error, failure: KeptDataModel.LoadFailure) async throws {
        let model = model { _ in throw error }

        await model.load()
        model.askToDelete()

        #expect(model.loadFailure == failure)
        #expect(model.failure == (failure == .unreadable ? CatalogModel.actionFailed : nil))
        #expect(model.canDelete == false)
        #expect(await model.confirmDelete() == false)
        #expect(removals.removed.isEmpty)
    }

    /// Reading the list again after it failed offers Delete only once the new list is read, and a
    /// list that reads drops the failure it replaced.
    @Test func aListReadAgainAfterAFailureOffersDeleteOnlyOnceRead() async throws {
        let store = try await keptStore()
        let (reopened, reopen) = AsyncStream<Void>.makeStream()
        var opens = 0
        let model = model { _ in
            opens += 1
            if opens == 1 { throw RemovalFailed() }
            for await _ in reopened {}
            return store
        }
        await model.load()

        let reload = Task { await model.load() }
        try await eventually { opens == 2 }
        #expect(model.canDelete == false)
        reopen.finish()
        await reload.value

        #expect(model.canDelete)
        #expect(model.failure == nil)
    }

    /// A screen that leaves while its store is still opening closes that store once it opens, so
    /// the session never counts it as held and refuses a later delete.
    @Test func aStoreThatOpensAfterTheScreenLeftIsClosed() async throws {
        let store = try await keptStore()
        let (opened, open) = AsyncStream<Void>.makeStream()
        var stillOpen = 0
        let model = KeptDataModel(
            userID: "user_b", list: { try await $0.listAudioOnDevice() },
            open: { _, _ in
                for await _ in opened {}
                stillOpen += 1
                return store
            },
            remove: { _ in },
            close: { store in
                stillOpen -= 1
                try store.close()
            })
        let loading = Task.immediate { await model.load() }

        model.closeStore()
        open.finish()
        await loading.value

        #expect(stillOpen == 0)
        #expect(store.isClosed)
    }

    /// A screen that leaves while a delete runs, and the delete then fails, reopens nothing, so
    /// the session never counts a store no screen shows as held and refuses every later delete.
    @Test func aFailedDeleteAfterTheScreenLeftOpensNothing() async throws {
        let store = try await keptStore()
        let (removing, finishRemoving) = AsyncStream<Void>.makeStream()
        var stillOpen = 0
        let model = KeptDataModel(
            userID: "user_b", list: { try await $0.listAudioOnDevice() },
            open: { _, _ in
                stillOpen += 1
                return store
            },
            remove: { _ in
                for await _ in removing {}
                throw RemovalFailed()
            },
            close: { _ in stillOpen -= 1 })
        await model.load()
        model.askToDelete()
        let deleting = Task.immediate { await model.confirmDelete() }

        model.closeStore()
        finishRemoving.finish()

        #expect(await deleting.value == false)
        #expect(stillOpen == 0)
    }

    /// When another window's Delete removed the data, the session closed this screen's store, so
    /// the screen lets go of it and leaves. When the removal failed, it lists the data again.
    @Test(arguments: [true, false])
    func aRemovalFromAnotherScreenClosesThisOne(removed: Bool) async throws {
        let store = try await keptStore()
        var closedForRemoval: (@MainActor (Bool) -> Void)?
        var opens = 0
        let model = KeptDataModel(
            userID: "user_b", list: { try await $0.listAudioOnDevice() },
            open: { _, onClosedForRemoval in
                opens += 1
                closedForRemoval = onClosedForRemoval
                return store
            },
            remove: { _ in }, close: { _ in Issue.record("a store the session closed is closed again") })
        await model.load()

        closedForRemoval?(removed)
        if !removed { try await eventually { opens == 2 && model.export != nil } }

        #expect(model.isRemoved == removed)
        #expect(model.contents.map(\.id) == (removed ? [] : ["r1"]))
        #expect((model.export == nil) == removed)
    }

    /// What was shared for the account and not yet added goes with Delete too, so it is listed
    /// after the store's own items, and alone when the account has no folder.
    @Test(arguments: [true, false])
    func itemsSharedButNotYetAddedAreListed(hasFolder: Bool) async throws {
        let store = try await keptStore()
        let shared = LocalOnlyItem(kind: .sharedItem, id: "item-1", title: "memo.m4a", durationMs: nil, addedAt: noon)
        let model = KeptDataModel(
            userID: "user_b", list: { try await $0.listAudioOnDevice() },
            sharedItems: { _ in
                SharedItems(
                    listed: [shared],
                    exported: [SharedExportItem(name: "memo", fileExtension: "txt", contents: .text("memo"))])
            },
            open: { _, _ in hasFolder ? store : nil }, remove: { _ in })

        await model.load()

        #expect(model.contents.map(\.id) == (hasFolder ? ["r1", "item-1"] : ["item-1"]))
        #expect(model.canDelete)
        // Export takes the shared items too, so every listed item can be kept.
        let export = try #require(model.export)
        await export.followCounts()
        #expect(export.counts?.onDevice == (hasFolder ? 2 : 1))
    }

    @Test func deleteClosesTheStoreThenRemovesTheAccountsData() async throws {
        let store = try await keptStore()
        let model = model { _ in store }
        await model.load()
        model.askToDelete()

        #expect(await model.confirmDelete())

        #expect(removals.removed == ["user_b"])
        #expect(removals.storeClosedAtRemoval == [true])
    }

    /// The sheets block a swipe to close while Delete runs, and allow it again once Delete ends.
    @Test func deletingHoldsOnlyWhileTheRemovalRuns() async throws {
        let store = try await keptStore()
        let model = model { _ in store }
        await model.load()
        model.askToDelete()

        #expect(await model.confirmDelete())

        #expect(removals.deletingAtRemoval == [true])
        #expect(model.isDeleting == false)
    }

    enum Answer: CaseIterable {
        // periphery:ignore - a test argument, reached through allCases
        case notAsked
        case cancelled
    }

    /// Delete removes nothing until the person confirms, and Cancel keeps everything listed.
    @Test(arguments: Answer.allCases)
    func deleteRemovesNothingUntilConfirmed(_ answer: Answer) async throws {
        let store = try await keptStore()
        let model = model { _ in store }
        await model.load()
        if answer == .cancelled {
            model.askToDelete()
            model.cancelDelete()
        }

        #expect(await model.confirmDelete() == false)

        #expect(removals.removed.isEmpty)
        #expect(model.isAskingToDelete == false)
        #expect(model.contents.map(\.id) == ["r1"])
        #expect(store.isClosed == false)
    }

    @Test func aFailedDeleteSaysWhyAndListsAgain() async throws {
        let root = root
        _ = try await keptStore().close()
        let model = model { userID in try root.open(userID) }
        await model.load()
        removals.fails = true
        model.askToDelete()

        #expect(await model.confirmDelete() == false)

        // Never the error's own words, which can name another account's folder.
        #expect(model.failure == CatalogModel.actionFailed)
        #expect(model.contents.map(\.id) == ["r1"])
    }

    /// The export reads this device alone, so it finishes offline and asks the network for nothing,
    /// even with a recording whose audio is only on the server.
    @Test func theExportFinishesOfflineFromThisDevicesFiles() async throws {
        let store = try await keptStore()
        let model = ExportDataModel(exporter: .localOnly(store), isOffline: { true })
        await model.followCounts()

        await model.start()?.value

        #expect(model.failure == nil)
        let zip = try #require(model.exported)
        model.finishHandOff()
        #expect(FileManager.default.fileExists(atPath: zip.path(percentEncoded: false)) == false)
    }

    /// A recording with no name and no tune is named for the day it was added, as in its own row.
    @Test func anUnnamedItemIsNamedForItsDay() async throws {
        let store = try await keptStore()
        let item = try #require(try await store.listAudioOnDevice().first)

        #expect(LocalOnlyItemList.title(of: item) == "\(RecordingText.recording), \(RecordingText.addedDay(noon))")
    }
}
