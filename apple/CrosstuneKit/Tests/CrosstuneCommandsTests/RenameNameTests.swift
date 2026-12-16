import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneCommands

private func fetch<Record: SyncedRecord>(
    _: Record.Type, _ store: CrosstuneStore, _ id: String, sourceLocation: SourceLocation = #_sourceLocation
) async throws -> Record {
    try #require(try await store.read { db in try Record.fetchOne(db, key: id) }, sourceLocation: sourceLocation)
}

@Suite(.timeLimit(.minutes(1))) struct RenameNameTests {
    @Test func renamesTheNameInEveryFieldAndCountsATuneOnce() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", playerNames: ["Bruce", "Ann"]))
            try writer.put(Recording(id: "r2", tuneID: nil, source: "microphone", playerNames: ["Ann"]))
        }
        let tune = try await commands.createTune(
            TuneInput(title: "Sally Ann", composerNames: ["bruce"]),
            userTune: UserTuneInput(status: "known", learnedFromNames: ["Bruce"]))
        let queuedBefore = try await store.pendingChangeCount()

        let result = try await commands.renameName("Bruce", to: "Bruce Molsky")

        #expect(result == NameRenameResult(recordings: 1, tunes: 1))
        let recording = try await fetch(Recording.self, store, "r1")
        #expect(recording.playerNames == ["Bruce Molsky", "Ann"])
        #expect(recording.players == "Bruce Molsky, Ann")
        #expect(try await fetch(Recording.self, store, "r2").playerNames == ["Ann"])
        let renamedTune = try await fetch(Tune.self, store, tune.tuneID)
        #expect(renamedTune.composerNames == ["Bruce Molsky"])
        #expect(renamedTune.composer == "Bruce Molsky")
        let userTune = try await fetch(UserTune.self, store, tune.userTuneID)
        #expect(userTune.learnedFromNames == ["Bruce Molsky"])
        #expect(userTune.learnedFrom == "Bruce Molsky")
        // Each changed row syncs as an ordinary edit: its queued change is replaced, never added.
        let queued = Dictionary(
            try await store.pendingChanges(limit: 20).map { ($0.rowID, $0) }, uniquingKeysWith: { _, last in last })
        #expect(queued.count == queuedBefore)
        let renamed = JSONValue.array([.string("Bruce Molsky")])
        #expect(queued["r1"]?.data?["player_names"] == .array([.string("Bruce Molsky"), .string("Ann")]))
        #expect(queued[tune.tuneID]?.data?["composer_names"] == renamed)
        #expect(queued[tune.userTuneID]?.data?["learned_from_names"] == renamed)
    }

    @Test func leavesADeletedRowUntouched() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let deletedAt = Timestamp.now
        try await store.write { writer in
            try writer.put(
                Recording(id: "r1", deletedAt: deletedAt, tuneID: nil, source: "microphone", playerNames: ["Bruce"]))
        }

        let result = try await commands.renameName("Bruce", to: "Bruce Molsky")

        #expect(result == NameRenameResult(recordings: 0, tunes: 0))
        #expect(try await fetch(Recording.self, store, "r1").playerNames == ["Bruce"])
    }

    @Test(arguments: ["", "  ", "Bruce, Ann", "Bruce\nAnn"])
    func refusesANewNameThatIsNotExactlyOneName(_ newName: String) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", playerNames: ["Bruce"]))
        }

        await #expect(throws: RenameNameError(newName: newName)) {
            try await commands.renameName("Bruce", to: newName)
        }
        #expect(try await fetch(Recording.self, store, "r1").playerNames == ["Bruce"])
    }

    /// Renaming into a name the list already holds keeps one copy, in the first position either
    /// held, and moves no other name.
    @Test(arguments: [
        (["Rayna Gellert", "Ann", "rayna gellert"], "Rayna Gellert", "rayna gellert", ["rayna gellert", "Ann"]),
        (["Rayna Gellert", "Ann", "Bruce"], "Bruce", "Rayna Gellert", ["Rayna Gellert", "Ann"]),
        (["Bruce", "Ann", "Rayna Gellert"], "Bruce", "Rayna Gellert", ["Rayna Gellert", "Ann"]),
    ])
    func renamingIntoANameTheListHoldsKeepsOneCopy(
        names: [String], from: String, to: String, expected: [String]
    ) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", playerNames: names))
        }

        let result = try await commands.renameName(from, to: to)

        #expect(result.recordings == 1)
        #expect(try await fetch(Recording.self, store, "r1").playerNames == expected)
    }
}
