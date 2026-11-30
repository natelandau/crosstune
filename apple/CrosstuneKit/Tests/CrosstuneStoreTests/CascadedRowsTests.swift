import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import GRDB
import Synchronization
import Testing

@testable import CrosstuneStore

private func loopRefs(from start: Int, count: Int) -> [RowRef] {
    (start..<start + count).map { RowRef(table: .recordingLoops, id: "loop-\($0)") }
}

@Test(.timeLimit(.minutes(1))) func keepsAtMostTheRefsOneChangeMayCarryAndReportsTheCutOnce() async throws {
    let root = TemporaryRoot()
    let cuts = Mutex<[CascadedRowsCut]>([])
    let store = try root.open(onCascadedRowsCut: { cut in cuts.withLock { $0.append(cut) } })
    let tune = Tune(createdAt: noon, title: "Soldier's Joy")
    try await store.write { writer in
        try writer.put(tune, at: noon)
        try writer.tombstone(Tune.self, id: tune.id, at: later(1))
    }

    try await store.write { writer in
        try writer.nameCascaded(loopRefs(from: 0, count: Vocabulary.maxCascadedRows - 1), on: Tune.self, id: tune.id)
        try writer.nameCascaded(loopRefs(from: Vocabulary.maxCascadedRows - 1, count: 3), on: Tune.self, id: tune.id)
        try writer.nameCascaded(loopRefs(from: Vocabulary.maxCascadedRows + 2, count: 5), on: Tune.self, id: tune.id)
    }

    let entry = try #require(try await store.pendingChanges(limit: 10).first)
    #expect(entry.cascaded == loopRefs(from: 0, count: Vocabulary.maxCascadedRows))
    let expected = CascadedRowsCut(table: .tunes, rowID: tune.id, count: Vocabulary.maxCascadedRows + 2)
    #expect(cuts.withLock { $0 } == [expected])
}

@Test(.timeLimit(.minutes(1))) func reportsNoCutFromAWriteThatRollsBack() async throws {
    let root = TemporaryRoot()
    let cuts = Mutex<[CascadedRowsCut]>([])
    let store = try root.open(onCascadedRowsCut: { cut in cuts.withLock { $0.append(cut) } })
    let tune = Tune(createdAt: noon, title: "Soldier's Joy")
    try await store.write { writer in
        try writer.put(tune, at: noon)
        try writer.tombstone(Tune.self, id: tune.id, at: later(1))
    }

    await #expect(throws: Deliberate.self) {
        try await store.write { writer in
            try writer.nameCascaded(
                loopRefs(from: 0, count: Vocabulary.maxCascadedRows + 1), on: Tune.self, id: tune.id)
            throw Deliberate()
        }
    }

    #expect(cuts.withLock { $0 }.isEmpty)
}

@Test(.timeLimit(.minutes(1)), arguments: [true, false])
func refusesToNameRowsOnARootThatIsLiveOrMissingNamingItsTableAndID(stored: Bool) async throws {
    let root = TemporaryRoot()
    let store = try root.open()
    let tune = Tune(createdAt: noon, title: "Cluck Old Hen")
    try await store.write { writer in
        try writer.put(tune, at: noon)
        try OutboxEntry.deleteAll(writer.db)
    }
    let id = stored ? tune.id : "missing-tune"

    let error = await #expect(throws: CascadeRootNotDeleted.self) {
        try await store.write { writer in
            try writer.nameCascaded([RowRef(table: .userTunes, id: "u1")], on: Tune.self, id: id)
        }
    }
    #expect(error?.description.contains("tunes \(id)") == true)
}
