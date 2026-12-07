import GRDB

extension SyncTable {
    /// The live rows of this table the server refused for good: it never stored them, and no queued
    /// change would send them again. Their file can never upload until the person retries or deletes
    /// them. The upload passes and the sign-out check both read this, so they agree on which files
    /// are stuck.
    public func refusedRowIDs(in db: Database) throws -> Set<String> {
        // A scan under a deleted tune is dead: a tune delete pulled from another device never
        // reaches a scan the server refused.
        let live = self == .scans ? "id IN (\(ScanRecord.liveIDsSQL))" : "deleted_at IS NULL"
        return try String.fetchSet(
            db,
            sql: """
                SELECT id FROM \(rawValue)
                WHERE server_seq = 0 AND \(live)
                AND id NOT IN (SELECT row_id FROM \(OutboxEntry.databaseTableName) WHERE table_name = ?)
                """,
            arguments: [rawValue])
    }
}
