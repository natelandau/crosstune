import GRDB

/// Live rows in a signed-in user's account: the tunes they keep, the lists they made, and the
/// recordings they hold, the same tables the web client counts before it warns of a delete.
public struct AccountCounts: Equatable, Sendable {
    public let tunes: Int
    public let lists: Int
    public let recordings: Int

    public init(tunes: Int, lists: Int, recordings: Int) {
        self.tunes = tunes
        self.lists = lists
        self.recordings = recordings
    }
}

extension CrosstuneStore {
    /// How many tunes, lists, and recordings a delete would erase, counting live rows only so a
    /// soft-deleted row already gone from every screen is not counted again.
    public func accountCounts() async throws -> AccountCounts {
        try await read { db in
            AccountCounts(
                tunes: try UserTune.liveCount(db),
                lists: try TuneList.filter(TuneList.CodingKeys.deletedAt == nil).fetchCount(db),
                recordings: try Recording.liveCount(db)
            )
        }
    }
}

extension UserTune {
    /// How many tunes the catalog keeps, leaving out soft-deleted rows.
    public static func liveCount(_ db: Database) throws -> Int {
        try filter(CodingKeys.deletedAt == nil).fetchCount(db)
    }
}

extension Recording {
    /// How many recordings the account holds, leaving out soft-deleted rows.
    public static func liveCount(_ db: Database) throws -> Int {
        try filter(CodingKeys.deletedAt == nil).fetchCount(db)
    }
}

/// The tunes, recordings, and scans a catalog holds, which a person signing in from the device
/// catalog weighs when both it and the account hold some.
public struct CatalogContentCounts: Equatable, Sendable {
    public let tunes: Int
    public let recordings: Int
    public let scans: Int

    public init(tunes: Int, recordings: Int, scans: Int) {
        self.tunes = tunes
        self.recordings = recordings
        self.scans = scans
    }

    /// Whether the catalog holds no tune, recording, or scan.
    public var isEmpty: Bool { tunes == 0 && recordings == 0 && scans == 0 }
}

extension CrosstuneStore {
    /// How many live tunes, recordings, and scans the catalog holds.
    public func contentCounts() async throws -> CatalogContentCounts {
        try await read { db in
            CatalogContentCounts(
                tunes: try UserTune.liveCount(db),
                recordings: try Recording.liveCount(db),
                scans: try ScanRecord.filter(ScanRecord.CodingKeys.deletedAt == nil).fetchCount(db)
            )
        }
    }
}
