import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneStore

@Test(.timeLimit(.minutes(1))) func lockingWritesRefusesEveryLaterWrite() async throws {
    let root = TemporaryRoot()
    let store = try root.open()

    try await store.lockWrites()

    #expect(store.isClosed)
    await #expect(throws: CrosstuneStore.StoreError.writesLocked) {
        try await store.write { writer in try writer.put(Tune(createdAt: noon, title: "Too late")) }
    }
    await #expect(throws: CrosstuneStore.StoreError.writesLocked) { try await store.setMeta(.pullCursor, to: 1) }
    #expect(try await store.read { db in try Tune.fetchCount(db) } == 0)
}
