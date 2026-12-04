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

@Test func deletingAUserRemovesTheirFolder() throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try store.close()

    try CrosstuneStore.delete(userID: "user_a", root: root.url)
    try CrosstuneStore.delete(userID: "user_a", root: root.url)

    #expect(FileManager.default.fileExists(atPath: store.folder.path()) == false)
}

@Test(.timeLimit(.minutes(1))) func deletingAUserMovesTheirFolderAsideThenRemovesIt() async throws {
    let root = TemporaryRoot()
    let store = try root.open("user_a")
    try store.close()

    try CrosstuneStore.delete(userID: "user_a", root: root.url)

    #expect(FileManager.default.fileExists(atPath: store.folder.path()) == false)
    try await eventually { try folderNames(in: root.url).isEmpty }
}

@Test(.timeLimit(.minutes(1))) func deletingOthersClearsAFolderLeftHalfDeleted() async throws {
    let root = TemporaryRoot()
    let kept = try root.open("user_a")
    let trash = root.url.appending(path: "\(CrosstuneStore.trashPrefix)left", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: trash.appending(path: "audio"), withIntermediateDirectories: true)

    try CrosstuneStore.deleteOthers(keeping: "user_a", root: root.url)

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

    CrosstuneStore.removeTrash(root: root.url)

    try await eventually { try folderNames(in: root.url).sorted() == ["user_a", "user_b"] }
    #expect(FileManager.default.fileExists(atPath: kept.folder.path()))
}

private func folderNames(in root: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))
}

@Test func deletingOthersKeepsOnlyTheSignedInUser() throws {
    let root = TemporaryRoot()
    let kept = try root.open("user_a")
    let stale = try root.open("user_b")
    try stale.close()

    try CrosstuneStore.deleteOthers(keeping: "user_a", root: root.url)

    #expect(FileManager.default.fileExists(atPath: kept.folder.path()))
    #expect(FileManager.default.fileExists(atPath: stale.folder.path()) == false)
}

@Test func deletingOthersKeepsEveryListedUser() throws {
    let root = TemporaryRoot()
    let first = try root.open("user_a")
    let second = try root.open("user_b")
    let stale = try root.open("user_c")
    try stale.close()

    try CrosstuneStore.deleteOthers(keeping: ["user_a", "user_b"], root: root.url)

    #expect(FileManager.default.fileExists(atPath: first.folder.path()))
    #expect(FileManager.default.fileExists(atPath: second.folder.path()))
    #expect(FileManager.default.fileExists(atPath: stale.folder.path()) == false)
}

private func migrator(plus identifier: String, _ body: @escaping @Sendable (Database) throws -> Void)
    -> DatabaseMigrator
{
    var migrator = Schema.migrator
    migrator.registerMigration(identifier, migrate: body)
    return migrator
}

@Test(.timeLimit(.minutes(1))) func aNewerStoreIsDeleted() async throws {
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

    let store = try root.open()

    #expect(try await store.read { db in try Tune.fetchCount(db) } == 0)
    #expect(try await store.meta(.keepOffline, as: Bool.self) == nil)
    #expect(
        try await store.read { db in try Schema.migrator.appliedIdentifiers(db) } == [
            "v4", "v5", "v6", "v7", "v8", "v9", "v10", "v11", "v12", "v13", "v14", "v15", "v16", "v17", "v18",
            "v19", "v20", "v21", "v22", "v23", "v24", "v25", "v26", "v27", "v28", "v29",
        ])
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
            "v19", "v20", "v21", "v22", "v23", "v24", "v25", "v26", "v27", "v28", "v29",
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
    await store.deleteUnnamedFiles()

    let left = try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path(percentEncoded: false))
    #expect(
        Set(left) == [kept, names[3], names[4], later],
        "a capture, a capturing row's finished file, and a file written after open stay")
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
    await store.deleteUnnamedFiles()

    let left = try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path(percentEncoded: false))
    #expect(Set(left) == [audio, keptPeaks], "a row's peaks file stays and an unnamed one goes")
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
