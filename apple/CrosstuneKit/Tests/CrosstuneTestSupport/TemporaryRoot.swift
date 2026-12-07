import Foundation
import GRDB

@testable import CrosstuneStore

/// A folder of user stores that removes itself when the test ends.
///
/// Bind this to a name for the test's whole scope (`let root = TemporaryRoot()`) rather than
/// chaining `TemporaryRoot().open()`: with nothing holding the instance, it is released, and its
/// `deinit` removes the folder, before the store it just opened is done with the files in it.
public final class TemporaryRoot {
    public let url = FileManager.default.temporaryDirectory
        .appending(path: "crosstune-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

    public init() {}

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    /// The folder itself, made if missing, for a test that writes files with no store.
    public func folder() throws -> URL {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    public func open(
        _ userID: String = "user_a", onCascadedRowsCut: @escaping @Sendable (CascadedRowsCut) -> Void = { _ in }
    ) throws -> CrosstuneStore {
        try StoreTemplate.copyMigrated(userID: userID, into: url)
        return try CrosstuneStore.open(userID: userID, root: url, onCascadedRowsCut: onCascadedRowsCut)
    }

    /// Opens a store with `migrator` in place of the app's, for tests that simulate a newer or
    /// failing build.
    public func open(_ userID: String = "user_a", migrator: DatabaseMigrator) throws -> CrosstuneStore {
        try CrosstuneStore.open(userID: userID, root: url, migrator: migrator)
    }
}

public let noon = Timestamp(iso: "2026-09-25T12:00:00.000Z")!

public func later(_ milliseconds: Int64, than time: Timestamp = noon) -> Timestamp {
    Timestamp(milliseconds: time.milliseconds + milliseconds)
}

extension CrosstuneStore {
    /// Whether a clear that keeps work the server lacks would keep this store's folder, read from
    /// the folder as the clear reads it.
    public var isKeptByAClear: Bool {
        Self.holdsWorkServerLacks(userID: userID, root: folder.deletingLastPathComponent())
    }

    /// The IDs of the recordings and scans whose file the server lacks.
    public func idsServerLacks() async throws -> Set<String> {
        Set(try await listWorkServerLacks().map(\.id))
    }
}
