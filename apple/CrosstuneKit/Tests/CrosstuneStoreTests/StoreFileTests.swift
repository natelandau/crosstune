import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneStore

@Test(.timeLimit(.minutes(1))) func eachUserHasTheirOwnFolder() async throws {
    let root = TemporaryRoot()
    let alice = try root.open("user_a")
    let bob = try root.open("user_b")

    try await alice.write { writer in try writer.put(Tune(title: "Angeline the Baker")) }

    #expect(alice.folder != bob.folder)
    #expect(FileManager.default.fileExists(atPath: alice.folder.appending(path: "crosstune.sqlite").path()))
    #expect(FileManager.default.fileExists(atPath: bob.audioFolder.path()))
    #expect(try await alice.read { db in try Tune.fetchCount(db) } == 1)
    #expect(try await bob.read { db in try Tune.fetchCount(db) } == 0)
}

@Test(arguments: ["", "..", "user_a/../user_b", "user a", "ユーザー"])
func refusesAUserIDThatIsNotAPlainName(_ userID: String) {
    let root = TemporaryRoot()
    #expect(throws: CrosstuneStore.StoreError.invalidUserID(userID)) {
        try root.open(userID)
    }
}

@Test func clearingAUserRemovesTheirFolder() throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try store.close()

    #expect(try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .keepWorkServerLacks) == .cleared)
    #expect(try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .keepWorkServerLacks) == .cleared)

    #expect(FileManager.default.fileExists(atPath: store.folder.path()) == false)
}

@Test(.timeLimit(.minutes(1))) func clearingAUserMovesTheirFolderAsideThenRemovesIt() async throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try store.close()

    try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .keepWorkServerLacks)

    #expect(FileManager.default.fileExists(atPath: store.folder.path()) == false)
    try await eventually { try folderNames(in: root.url).isEmpty }
}

/// Work in a user's folder that the server does not hold.
enum WorkServerLacks: CaseIterable {
    case unsentRecording, planHeldRecording, recordingOverQuota, refusedRecording, unsentScan, unsentEdit
    /// Deleted here before it uploaded, with the delete not yet confirmed: kept, but nothing to review.
    case deletedUnsentRecording

    func put(in store: CrosstuneStore) async throws {
        try await store.write { writer in
            switch self {
            case .unsentRecording:
                try RecordingFile(id: "r1", localState: .captured).insert(writer.db)
            case .planHeldRecording:
                try writer.put(Recording(id: "r1", tuneID: nil, source: "link", state: "processing"))
                try writer.addLocalOnlyRows(["r1"])
            case .recordingOverQuota:
                try RecordingFile(id: "r1", localState: .blockedQuota).insert(writer.db)
            case .refusedRecording:
                try Recording(id: "r1", tuneID: nil, source: "recorded", state: "processing").insert(writer.db)
                try RecordingFile(id: "r1", localState: .failedUpload).insert(writer.db)
            case .unsentScan:
                try Tune(id: "t1", title: "Soldier's Joy").insert(writer.db)
                try ScanRecord(id: "p1", tuneID: "t1", width: 600, height: 800).insert(writer.db)
                try ScanFile(scanID: "p1", fileName: "p1-a.jpg", origin: .captured).insert(writer.db)
            case .unsentEdit:
                try writer.put(Tune(title: "Leather Britches"))
            case .deletedUnsentRecording:
                try Recording(id: "r1", deletedAt: .now, tuneID: nil, source: "recorded").insert(writer.db)
                try RecordingFile(id: "r1", localState: .captured).insert(writer.db)
            }
        }
    }
}

@Test(arguments: WorkServerLacks.allCases)
func clearingKeepsAFolderThatHoldsWorkTheServerLacks(_ work: WorkServerLacks) async throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try await work.put(in: store)
    try store.close()

    #expect(CrosstuneStore.holdsWorkServerLacks(userID: "user_a", root: root.url))
    #expect(
        CrosstuneStore.holdsFilesServerLacks(userID: "user_a", root: root.url)
            == ![.unsentEdit, .deletedUnsentRecording].contains(work))
    #expect(try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .keepWorkServerLacks) == .kept)
}

@Test func clearingRemovesAFolderWhoseWorkTheServerHolds() async throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try await store.write { writer in
        try writer.put(Tune(title: "Leather Britches"))
        try RecordingFile(id: "r1", localState: .uploaded).insert(writer.db)
        _ = try OutboxEntry.deleteAll(writer.db)
    }
    try store.close()

    #expect(CrosstuneStore.holdsWorkServerLacks(userID: "user_a", root: root.url) == false)
    #expect(try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .keepWorkServerLacks) == .cleared)
    #expect(FileManager.default.fileExists(atPath: store.folder.path()) == false)
}

@Test func aClearThePersonConfirmedRemovesWorkTheServerLacks() async throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try await WorkServerLacks.unsentRecording.put(in: store)
    try store.close()

    #expect(try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .personConfirmed) == .cleared)
    #expect(FileManager.default.fileExists(atPath: store.folder.path()) == false)
}

/// How a later cleanup reaches a folder whose confirmed clear did not finish.
enum CleanupAfterUnfinishedClear: CaseIterable {
    case launch, signInSweep, unconfirmedClear

    func run(root: URL) async throws {
        switch self {
        case .launch: CrosstuneStore.finishInterruptedClears(root: root)
        case .signInSweep: try await deleteOthers(keeping: [], root: root)
        case .unconfirmedClear: try CrosstuneStore.clear(userID: "user_a", root: root, consent: .keepWorkServerLacks)
        }
    }
}

/// A confirmed clear whose folder could not move aside, as when the app quits or the rename
/// fails, still removes the folder at the next cleanup, work the server lacks and all.
@Test(.timeLimit(.minutes(1)), arguments: CleanupAfterUnfinishedClear.allCases)
func aConfirmedClearThatDidNotFinishIsFinishedLater(_ cleanup: CleanupAfterUnfinishedClear) async throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try await WorkServerLacks.unsentRecording.put(in: store)
    try store.close()
    try failRenames(in: root.url) {
        #expect(throws: (any Error).self) {
            try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .personConfirmed)
        }
    }
    #expect(FileManager.default.fileExists(atPath: store.folder.path()))

    try await cleanup.run(root: root.url)

    #expect(FileManager.default.fileExists(atPath: store.folder.path()) == false)
}

/// A store that opens again makes its folder live, so a confirmation recorded before no longer
/// stands, and work the server lacks is kept again.
@Test func reopeningAFolderDropsAnUnfinishedConfirmation() async throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try await WorkServerLacks.unsentRecording.put(in: store)
    try store.close()
    try failRenames(in: root.url) {
        _ = try? CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .personConfirmed)
    }

    try root.open("user_a").close()
    CrosstuneStore.finishInterruptedClears(root: root.url)

    #expect(FileManager.default.fileExists(atPath: store.folder.path()))
    #expect(try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .keepWorkServerLacks) == .kept)
}

/// Makes `root` read-only while `body` runs, so no folder in it can be renamed.
private func failRenames(in root: URL, _ body: () throws -> Void) throws {
    let path = root.path(percentEncoded: false)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }
    try body()
}

/// A database this build cannot read may hold anything, as one an older or newer build wrote.
@Test func aFolderThatCannotBeReadCountsAsHoldingWorkTheServerLacks() throws {
    let root = TemporaryRoot()
    let folder = try root.folder().appending(path: "user_a", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(repeating: 1, count: 4_096).write(to: folder.appending(path: CrosstuneStore.databaseFileName))

    #expect(CrosstuneStore.holdsWorkServerLacks(userID: "user_a", root: root.url))
    #expect(try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .keepWorkServerLacks) == .kept)
}

/// The device catalog never syncs, so all of it is work the server lacks until a copy into an
/// account settles.
@Test func theDeviceCatalogIsKeptUntilItsCopySettles() async throws {
    let root = TemporaryRoot()
    let device = try root.open(CrosstuneStore.deviceStoreID)
    try await device.write { writer in try writer.put(Tune(title: "Cluck Old Hen")) }
    try await device.setMeta(.deviceCatalogBoundUser, to: "user_a")
    try device.close()
    let deviceID = CrosstuneStore.deviceStoreID

    #expect(try CrosstuneStore.clear(userID: deviceID, root: root.url, consent: .keepWorkServerLacks) == .kept)

    let settled = try root.open(deviceID)
    try await settled.setMeta(.deviceCatalogSettledInto, to: "user_a")
    try settled.close()
    #expect(try CrosstuneStore.clear(userID: deviceID, root: root.url, consent: .keepWorkServerLacks) == .cleared)
    #expect(DeviceCatalog.exists(root: root.url) == false)
}

/// A newer build may keep work in a way this build cannot read, so its folder always counts as
/// holding work the server lacks, even with nothing this build would call unsent.
@Test(
    .timeLimit(.minutes(1)),
    arguments: [
        (CrosstuneStore.deviceStoreID, NewerDeviceCatalog.schema), (CrosstuneStore.deviceStoreID, .format),
        ("user_a", .schema),
    ])
func aFolderANewerBuildWroteIsKept(userID: String, newer: NewerDeviceCatalog) async throws {
    let root = TemporaryRoot()
    let future = migrator(plus: "future") { db in try db.execute(sql: "CREATE TABLE future (id TEXT PRIMARY KEY)") }
    let written = try root.open(userID, migrator: newer == .schema ? future : Schema.migrator)
    if userID == CrosstuneStore.deviceStoreID {
        try await written.setMeta(.deviceCatalogBoundUser, to: "user_b")
        try await written.setMeta(.deviceCatalogSettledInto, to: "user_b")
    }
    if newer == .format { try await written.setMeta(.deviceCatalogFormat, to: DeviceCatalog.formatVersion + 1) }
    try written.close()

    #expect(CrosstuneStore.holdsWorkServerLacks(userID: userID, root: root.url))
    #expect(try CrosstuneStore.clear(userID: userID, root: root.url, consent: .keepWorkServerLacks) == .kept)
}

@Test(.timeLimit(.minutes(1))) func deletingOthersClearsAFolderLeftHalfDeleted() async throws {
    let root = TemporaryRoot()
    let kept = try root.open("user_a")
    let trash = root.url.appending(path: "\(CrosstuneStore.trashPrefix)left", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: trash.appending(path: "audio"), withIntermediateDirectories: true)

    try await deleteOthers(keeping: ["user_a"], root: root.url)

    try await eventually { try folderNames(in: root.url) == ["user_a"] }
    #expect(FileManager.default.fileExists(atPath: kept.folder.path()))
}

@Test(.timeLimit(.minutes(1))) func removingTrashLeavesEveryUserFolder() async throws {
    let root = TemporaryRoot()
    let kept = try root.open("user_a")
    let other = try root.open("user_b")
    try other.close()
    let trash = root.url.appending(path: "\(CrosstuneStore.trashPrefix)left", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: trash.appending(path: "audio"), withIntermediateDirectories: true)

    CrosstuneStore.finishInterruptedClears(root: root.url)

    try await eventually { try folderNames(in: root.url).sorted() == ["user_a", "user_b"] }
    #expect(FileManager.default.fileExists(atPath: kept.folder.path()))
}

/// Runs the sign-in sweep with `userIDs` in use the whole time.
@MainActor
private func deleteOthers(keeping userIDs: Set<String>, root: URL) async throws {
    try await CrosstuneStore.deleteOthers(root: root) { userIDs }
}

private func folderNames(in root: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))
}

@Test func deletingOthersKeepsOnlyTheSignedInUser() async throws {
    let root = TemporaryRoot()
    let kept = try root.open("user_a")
    let stale = try root.open("user_b")
    try stale.close()

    try await deleteOthers(keeping: ["user_a"], root: root.url)

    #expect(FileManager.default.fileExists(atPath: kept.folder.path()))
    #expect(FileManager.default.fileExists(atPath: stale.folder.path()) == false)
}

@Test func deletingOthersKeepsEveryListedUser() async throws {
    let root = TemporaryRoot()
    let first = try root.open("user_a")
    let second = try root.open("user_b")
    let stale = try root.open("user_c")
    try stale.close()

    try await deleteOthers(keeping: ["user_a", "user_b"], root: root.url)

    #expect(FileManager.default.fileExists(atPath: first.folder.path()))
    #expect(FileManager.default.fileExists(atPath: second.folder.path()))
    #expect(FileManager.default.fileExists(atPath: stale.folder.path()) == false)
}

/// As a folder kept at sign-out, with no saved token or other trace of the account.
@Test func deletingOthersKeepsAFolderThatHoldsWorkTheServerLacks() async throws {
    let root = TemporaryRoot()
    _ = try root.open("user_a")
    let kept = try root.open("user_b")
    try await WorkServerLacks.unsentRecording.put(in: kept)
    try kept.close()

    try await deleteOthers(keeping: ["user_a"], root: root.url)

    #expect(FileManager.default.fileExists(atPath: kept.folder.path()))
    #expect(CrosstuneStore.holdsWorkServerLacks(userID: "user_b", root: root.url))
}

/// The sweep clears through the guarded clear, so work that lands after the folders were listed
/// still keeps its folder.
@MainActor
@Test(.timeLimit(.minutes(1))) func theSweepKeepsAFolderThatGainedWorkAfterItWasListed() async throws {
    let root = TemporaryRoot()
    let stale = try root.open("user_c")
    try stale.close()
    let database = stale.folder.appending(path: CrosstuneStore.databaseFileName).path(percentEncoded: false)
    var calls = 0

    let cleared = try await CrosstuneStore.deleteOthers(root: root.url) {
        calls += 1
        if calls == 2 {
            do {
                try DatabaseQueue(path: database).write { db in
                    try RecordingFile(id: "r1", localState: .captured).insert(db)
                }
            } catch {
                Issue.record(error)
            }
        }
        return ["user_a"]
    }

    #expect(cleared.isEmpty)
    #expect(CrosstuneStore.holdsWorkServerLacks(userID: "user_c", root: root.url))
}

/// A missing root holds no account, and one that cannot be listed is an error rather than none,
/// so no caller takes a listing failure for an empty device.
@Test func listingAccountsTellsAMissingRootFromAnUnreadableOne() throws {
    let root = TemporaryRoot()
    let file = root.url.appending(path: "not-a-folder")
    try FileManager.default.createDirectory(at: root.url, withIntermediateDirectories: true)
    try Data().write(to: file)

    #expect(try CrosstuneStore.accountUserIDs(root: root.url.appending(path: "missing")) == [])
    #expect(throws: (any Error).self) { try CrosstuneStore.accountUserIDs(root: file) }
}

/// The account-deleted screen waits on the folder, so only the person's Delete removes it, even
/// when the server holds everything in it.
@Test func aFolderMarkedAccountDeletedStaysUntilThePersonConfirms() async throws {
    let root = TemporaryRoot()
    let store = try root.open("user_b")
    try store.close()
    let marked = Timestamp(iso: "2026-12-06T10:00:00.000Z")!

    try CrosstuneStore.markAccountDeleted(userID: "user_b", root: root.url, at: marked)
    try await deleteOthers(keeping: ["user_a"], root: root.url)

    #expect(try CrosstuneStore.accountDeletedAt(userID: "user_b", root: root.url) == marked)
    #expect(try CrosstuneStore.clear(userID: "user_b", root: root.url, consent: .keepWorkServerLacks) == .kept)
    #expect(try CrosstuneStore.clear(userID: "user_b", root: root.url, consent: .personConfirmed) == .cleared)
}

/// A mark never brings back a folder that is gone.
@Test func markingAMissingFolderMakesNone() throws {
    let root = TemporaryRoot()

    #expect(try CrosstuneStore.markAccountDeleted(userID: "user_b", root: root.url) == .noDatabase)

    #expect(FileManager.default.fileExists(atPath: root.url.appending(path: "user_b").path()) == false)
    #expect(try CrosstuneStore.accountDeletedAt(userID: "user_b", root: root.url) == nil)
}

/// A database a store is still creating has no meta table yet: the mark says so, rather than
/// failing, so it can try again once the store has opened.
@Test func markingADatabaseWithNoTablesSaysSo() throws {
    let root = TemporaryRoot()
    let folder = root.url.appending(path: "user_b")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try DatabaseQueue(path: folder.appending(path: CrosstuneStore.databaseFileName).path(percentEncoded: false))
        .close()

    #expect(try CrosstuneStore.markAccountDeleted(userID: "user_b", root: root.url) == .noMetaTable)
}

private func migrator(plus identifier: String, _ body: @escaping @Sendable (Database) throws -> Void)
    -> DatabaseMigrator
{
    var migrator = Schema.migrator
    migrator.registerMigration(identifier, migrate: body)
    return migrator
}

/// An account store a newer build wrote may hold recordings the server lacks, so an older build
/// refuses it and leaves the folder and every row as they were.
@Test(.timeLimit(.minutes(1))) func aNewerStoreIsKept() async throws {
    let root = TemporaryRoot()
    let newer = try root.open(
        migrator: migrator(plus: "future") { db in
            try db.execute(sql: "CREATE TABLE future (id TEXT PRIMARY KEY)")
        })
    try await newer.write { writer in
        try writer.put(Tune(title: "Billy in the Lowground"))
        try writer.setMeta(.keepOffline, to: true)
    }
    try newer.close()

    #expect(throws: CrosstuneStore.WrittenByNewerBuild.self) { try root.open() }

    let file = newer.folder.appending(path: CrosstuneStore.databaseFileName).path(percentEncoded: false)
    let database = try DatabaseQueue(path: file)
    defer { try? database.close() }
    let left = try await database.read { db in
        (
            tunes: try Tune.fetchCount(db), keepOffline: try Meta.value(db, .keepOffline, as: Bool.self),
            hasFutureTable: try db.tableExists("future")
        )
    }
    #expect(left.tunes == 1)
    #expect(left.keepOffline == true)
    #expect(left.hasFutureTable)
}

@Test(.timeLimit(.minutes(1))) func aNewMigrationKeepsRowsOutboxAndPreferences() async throws {
    let root = TemporaryRoot()
    let old = try root.open()
    try await old.write { writer in
        try writer.put(Tune(title: "Arkansas Traveler"))
        try writer.setMeta(.pullCursor, to: 99)
        try writer.setMeta(.keepOffline, to: true)
    }
    try old.close()

    let store = try root.open(
        migrator: migrator(plus: "next") { db in
            try db.alter(table: "tunes") { t in t.add(column: "nickname", .text) }
        })

    #expect(try await store.read { db in try Tune.fetchCount(db) } == 1)
    #expect(try await store.pendingChangeCount() == 1)
    #expect(try await store.meta(.pullCursor, as: Int.self) == 99)
    #expect(try await store.meta(.keepOffline, as: Bool.self) == true)
}

@Test(.timeLimit(.minutes(1))) func aFailingMigrationKeepsTheStore() async throws {
    struct Refused: Error {}
    let root = TemporaryRoot()
    let old = try root.open()
    try await old.write { writer in try writer.put(Tune(title: "Sally Goodin")) }
    let audio = "\(newID()).m4a"
    try Data([1]).write(to: old.audioFolder.appending(path: audio))
    try old.close()

    #expect(throws: Refused.self) {
        try root.open(
            migrator: migrator(plus: "broken") { db in
                try db.alter(table: "tunes") { t in t.add(column: "nickname", .text) }
                throw Refused()
            })
    }

    let store = try root.open()
    #expect(try await store.read { db in try Tune.fetchCount(db) } == 1)
    #expect(try await store.pendingChangeCount() == 1)
    #expect(
        try await store.read { db in try Schema.migrator.appliedIdentifiers(db) } == [
            "v4", "v5", "v6", "v7", "v8", "v9", "v10", "v11", "v12", "v13", "v14", "v15", "v16", "v17", "v18",
            "v19", "v20", "v21", "v22", "v23", "v24", "v25", "v26", "v27", "v28", "v29", "v30", "v31",
            "v32", "v33", "v34",
        ])
    #expect(try await store.read { db in try db.columns(in: "tunes").map(\.name) }.contains("nickname") == false)
    #expect(FileManager.default.fileExists(atPath: store.audioFolder.appending(path: audio).path()))
}

@Test(.timeLimit(.minutes(1))) func repullForgetsOnlyThePullCursor() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    try await store.write { writer in
        try writer.put(Tune(title: "Forked Deer"))
        try writer.setMeta(.pullCursor, to: 12)
        try writer.setMeta(.invalidChanges, to: 2)
    }

    try await store.database.write { db in try Schema.repull(db) }

    #expect(try await store.meta(.pullCursor, as: Int.self) == nil)
    #expect(try await store.meta(.invalidChanges, as: Int.self) == 2)
    #expect(try await store.read { db in try Tune.fetchCount(db) } == 1)
    #expect(try await store.pendingChangeCount() == 1)
}

@Test(.timeLimit(.minutes(1))) func reopeningTheCurrentVersionKeepsEverything() async throws {
    let root = TemporaryRoot()
    let first = try root.open()
    try await first.write { writer in
        try writer.put(Tune(title: "Whiskey Before Breakfast"))
        try writer.setMeta(.pullCursor, to: 7)
    }
    try first.close()

    let store = try root.open()

    #expect(try await store.read { db in try Tune.fetchCount(db) } == 1)
    #expect(try await store.pendingChangeCount() == 1)
    #expect(try await store.meta(.pullCursor, as: Int.self) == 7)
}

@Test(.timeLimit(.minutes(1))) func theSweepDeletesOnlyUnnamedAudioThatWasThereAtOpen() async throws {
    let root = TemporaryRoot()
    let first = try root.open()
    let kept = "\(newID()).m4a"
    let capturing = newID()
    try await first.write { writer in
        try RecordingFile(id: newID(), localState: .captured, fileName: kept, updatedAt: noon).insert(writer.db)
        try RecordingFile(id: capturing, localState: .capturing, fileName: "\(capturing).aac", updatedAt: noon)
            .insert(writer.db)
    }
    let names = [kept, "\(newID()).m4a", "\(newID()).mp3", "\(newID()).aac", "\(capturing).m4a"]
    for name in names {
        try Data([1]).write(to: first.audioFolder.appending(path: name))
    }
    try first.close()

    let store = try root.open()
    let later = "\(newID()).m4a"
    try Data([1]).write(to: store.audioFolder.appending(path: later))
    await store.recoverUnnamedFiles()

    let left = try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path(percentEncoded: false))
    #expect(
        Set(left) == [kept, names[3], names[4], later],
        "a capture, a capturing row's finished file, and a file written after open stay")
    #expect(
        store.recoveredFiles().map(\.relativePath).sorted() == [names[1], names[2]].sorted(),
        "finished files no row names are kept, not deleted")
}

@Test func aRecoveredFileNeverOverwritesOneWithTheSameName() async throws {
    let root = TemporaryRoot()
    let first = try root.open()
    let name = "\(newID()).m4a"
    try Data([1]).write(to: first.audioFolder.appending(path: name))
    try FileManager.default.createDirectory(at: first.recoveredFolder, withIntermediateDirectories: true)
    try Data([2]).write(to: first.recoveredFolder.appending(path: name))
    try first.close()

    let store = try root.open()
    await store.recoverUnnamedFiles()

    let recovered = CrosstuneStore.fileNames(in: store.recoveredFolder)
    #expect(store.recoveredFiles().count == 2)
    #expect(try Data(contentsOf: store.recoveredFolder.appending(path: name)) == Data([2]))
    let other = try #require(recovered.first { $0 != name })
    #expect(try Data(contentsOf: store.recoveredFolder.appending(path: other)) == Data([1]))
}

@Test func anUnnamedScanMovesToRecoveredScansAndNeverOverwrites() async throws {
    let root = TemporaryRoot()
    let first = try root.open()
    try FileManager.default.createDirectory(at: first.scansFolder, withIntermediateDirectories: true)
    try Data([1]).write(to: first.scansFolder.appending(path: "lost.jpg"))
    let recoveredScans = first.recoveredFolder.appending(path: "scans", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: recoveredScans, withIntermediateDirectories: true)
    try Data([2]).write(to: recoveredScans.appending(path: "lost.jpg"))
    try first.close()

    let store = try root.open()
    await store.recoverUnnamedFiles()

    #expect(store.recoveredFiles().count == 2)
    #expect(store.recoveredFiles().allSatisfy { $0.relativePath.hasPrefix("scans/") })
    #expect(try Data(contentsOf: recoveredScans.appending(path: "lost.jpg")) == Data([2]))
    #expect(FileManager.default.fileExists(atPath: store.scansFolder.appending(path: "lost.jpg").path()) == false)
}

@Test func oneFileThatCannotMoveDoesNotStopTheRest() async throws {
    let root = TemporaryRoot()
    let first = try root.open()
    let names = (0..<4).map { _ in "\(newID()).m4a" }
    for name in names { try Data([1]).write(to: first.audioFolder.appending(path: name)) }
    try first.close()
    let store = try root.open()
    // An immutable file cannot be renamed, so its move fails.
    var stuck = store.audioFolder.appending(path: names[0])
    var values = URLResourceValues()
    values.isUserImmutable = true
    try stuck.setResourceValues(values)
    defer {
        values.isUserImmutable = false
        try? stuck.setResourceValues(values)
    }

    await store.recoverUnnamedFiles()

    #expect(store.recoveredFiles().map(\.fileName).sorted() == names.dropFirst().sorted())
}

@Test func anUnreadableRecoveredFolderIsKeptNotTakenForEmpty() async throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try FileManager.default.createDirectory(at: store.recoveredFolder, withIntermediateDirectories: true)
    try store.close()
    let path = store.recoveredFolder.path(percentEncoded: false)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }

    #expect(CrosstuneStore.holdsWorkServerLacks(userID: "user_a", root: root.url))
    #expect(try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .keepWorkServerLacks) == .kept)
}

@Test func aRecoveredFileWhoseDetailsCannotBeReadIsStillListed() throws {
    struct Unreadable: Error {}
    let root = TemporaryRoot()
    let folder = root.url.appending(path: "Recovered", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "lost.m4a")
    try Data([1]).write(to: file)

    let listed = try CrosstuneStore.recoveredFiles(in: folder) { _ in throw Unreadable() }

    #expect(listed.map(\.relativePath) == ["lost.m4a"])
    #expect(listed.first?.modifiedAt == .distantPast)
}

@Test func clearingKeepsAFolderThatHoldsRecoveredFiles() async throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try FileManager.default.createDirectory(at: store.recoveredFolder, withIntermediateDirectories: true)
    try Data([1]).write(to: store.recoveredFolder.appending(path: "\(newID()).m4a"))
    try store.close()

    #expect(CrosstuneStore.holdsWorkServerLacks(userID: "user_a", root: root.url))
    #expect(try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .keepWorkServerLacks) == .kept)
    #expect(try CrosstuneStore.clear(userID: "user_a", root: root.url, consent: .personConfirmed) == .cleared)
}

@Test(.timeLimit(.minutes(1))) func theSweepKeepsAPeaksFileItsRowNamesAndDropsAnOrphanOne() async throws {
    let root = TemporaryRoot()
    let first = try root.open()
    let id = newID()
    let audio = "\(id).m4a"
    let keptPeaks = "\(id).peaks"
    try await first.write { writer in
        try RecordingFile(
            id: id, localState: .captured, fileName: audio, peaksFileName: keptPeaks, updatedAt: noon
        ).insert(writer.db)
    }
    let orphanPeaks = "\(newID()).peaks"
    for name in [audio, keptPeaks, orphanPeaks] {
        try Data([1]).write(to: first.audioFolder.appending(path: name))
    }
    try first.close()

    let store = try root.open()
    await store.recoverUnnamedFiles()

    let left = try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path(percentEncoded: false))
    #expect(Set(left) == [audio, keptPeaks], "a row's peaks file stays and an unnamed one goes")
    #expect(CrosstuneStore.fileNames(in: store.recoveredFolder).isEmpty, "a waveform cache is not worth keeping")
}

@MainActor
@Test(.timeLimit(.minutes(1))) func aLiveQueryFollowsWrites() async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    let titles = LiveQuery(store, initial: [String]()) { db in
        try String.fetchAll(db, Tune.select(Tune.CodingKeys.title).order(Tune.CodingKeys.title))
    }

    try await store.write { writer in try writer.put(Tune(title: "Red Haired Boy")) }

    try await eventually { titles.value == ["Red Haired Boy"] }
    #expect(titles.error == nil)
}

@Test func aCloseThatFailsLeavesTheStoreOpen() throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    do {
        // A statement still alive on the writer keeps SQLite from closing the connection.
        let statement = try store.database.writeWithoutTransaction { db in
            try db.makeStatement(sql: "SELECT 1")
        }
        withExtendedLifetime(statement) {
            #expect(throws: DatabaseError.self) { try store.close() }
            #expect(store.isClosed == false)
        }
    }

    try store.close()
    #expect(store.isClosed)
}
