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
        // The device catalog's ID always passes the folder's check.
        guard let folder = try? CrosstuneStore.folder(for: CrosstuneStore.deviceStoreID, in: root) else { return false }
        return FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
    }

    /// Whether `db` is the device catalog's database, which always records its format.
    public static func isDeviceCatalog(_ db: Database) throws -> Bool {
        try Meta.value(db, .deviceCatalogFormat, as: Int.self) != nil
    }

    /// The account a copy bound the catalog to, nil when there is no catalog or it is unbound. Reads
    /// the file without opening the catalog as a store, so it works on a catalog this build cannot
    /// open, such as one a newer build wrote.
    public static func boundUser(root: URL = CrosstuneStore.defaultRoot) throws -> String? {
        let file = try CrosstuneStore.folder(for: CrosstuneStore.deviceStoreID, in: root)
            .appending(path: CrosstuneStore.databaseFileName)
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return nil }
        var configuration = Configuration()
        configuration.readonly = true
        let database = try DatabaseQueue(path: file.path(percentEncoded: false), configuration: configuration)
        defer { try? database.close() }
        return try database.read { db in
            guard try db.tableExists("meta") else { return nil }
            return try Meta.value(db, .deviceCatalogBoundUser, as: String.self)
        }
    }

    /// Unbinds the open device catalog from `accountUserID`, whose account is gone, so its tunes can
    /// move into a later account. A catalog bound to another account stays bound.
    public static func unbind(_ device: CrosstuneStore, from accountUserID: String) async throws {
        try await device.write { writer in
            guard try Meta.value(writer.db, .deviceCatalogBoundUser, as: String.self) == accountUserID else { return }
            try writer.db.execute(
                sql: "DELETE FROM meta WHERE key = ?", arguments: [MetaKey.deviceCatalogBoundUser.rawValue])
        }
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
        try database.write { db in
            if let format = try Meta.value(db, .deviceCatalogFormat, as: Int.self), format >= formatVersion { return }
            try Meta.set(db, .deviceCatalogFormat, to: formatVersion)
        }
    }
}
