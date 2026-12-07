import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneStore

@Test(.timeLimit(.minutes(1))) func aDeviceCatalogRecordsTheFormatItWasWrittenIn() async throws {
    let root = TemporaryRoot()

    let store = try root.open(CrosstuneStore.deviceStoreID)

    #expect(try await store.meta(.deviceCatalogFormat, as: Int.self) == DeviceCatalog.formatVersion)
}

/// A newer build's device catalog holds tunes that exist nowhere else, so an older build
/// neither opens nor deletes it, whether the newer build changed the schema or the format.
@Test(.timeLimit(.minutes(1)), arguments: [NewerDeviceCatalog.schema, .format])
func anOlderBuildKeepsANewerDeviceCatalog(_ newer: NewerDeviceCatalog) async throws {
    let root = TemporaryRoot()
    var future = Schema.migrator
    future.registerMigration("future") { db in try db.execute(sql: "CREATE TABLE future (id TEXT PRIMARY KEY)") }
    let written = try root.open(CrosstuneStore.deviceStoreID, migrator: newer == .schema ? future : Schema.migrator)
    try await written.write { writer in try writer.put(Tune(title: "Billy in the Lowground")) }
    if newer == .format { try await written.setMeta(.deviceCatalogFormat, to: DeviceCatalog.formatVersion + 1) }
    try written.close()

    #expect(throws: CrosstuneStore.WrittenByNewerBuild.self) { try root.open(CrosstuneStore.deviceStoreID) }

    let file = written.folder.appending(path: "crosstune.sqlite").path(percentEncoded: false)
    let database = try DatabaseQueue(path: file)
    defer { try? database.close() }
    let left = try await database.read { db in
        (
            tunes: try Tune.fetchCount(db), format: try Meta.value(db, .deviceCatalogFormat, as: Int.self),
            hasFutureTable: try db.tableExists("future")
        )
    }
    #expect(left.tunes == 1)
    #expect(left.format == DeviceCatalog.formatVersion + (newer == .format ? 1 : 0))
    #expect(left.hasFutureTable == (newer == .schema))
}

enum NewerDeviceCatalog: CaseIterable, Sendable {
    case schema
    case format
}
