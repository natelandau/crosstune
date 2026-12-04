import Foundation
import GRDB

/// The rules of the device catalog: the store someone uses without an account. It never syncs,
/// so its tunes exist nowhere else, and nothing deletes it until they are in an account.
public enum DeviceCatalog {
    /// The format this build writes. Raise it when a change means an older build would lose or
    /// misread something on copying the catalog into an account.
    public static let formatVersion = 1

    /// A device catalog that a newer build wrote. This build neither opens nor deletes it, and
    /// asks for an update instead.
    public struct WrittenByNewerBuild: Error, Equatable {
        /// The format on disk, nil when the newer build changed the schema.
        public let format: Int?
    }

    /// Whether this device holds a device catalog under `root`.
    public static func exists(root: URL = CrosstuneStore.defaultRoot) -> Bool {
        let folder = root.appending(path: CrosstuneStore.deviceStoreID, directoryHint: .isDirectory)
        return FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
    }

    /// Migrates the catalog and records its format, after refusing one a newer build wrote. The
    /// check runs before any migration, so a refused catalog is left exactly as it was.
    static func migrate(_ database: DatabasePool, with migrator: DatabaseMigrator) throws {
        try database.read { db in
            if try migrator.hasBeenSuperseded(db) { throw WrittenByNewerBuild(format: nil) }
            // A new catalog has no meta table until it migrates.
            guard try db.tableExists("meta") else { return }
            if let format = try Meta.value(db, .deviceCatalogFormat, as: Int.self), format > formatVersion {
                throw WrittenByNewerBuild(format: format)
            }
        }
        try migrator.migrate(database)
        try database.write { db in try Meta.set(db, .deviceCatalogFormat, to: formatVersion) }
    }
}
