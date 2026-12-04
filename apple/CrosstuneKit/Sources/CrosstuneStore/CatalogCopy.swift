import Foundation
import GRDB

/// The reason a push result gives for a row whose ID another account already holds, as after a
/// device backup restored to a second phone copied the same catalog into a second account.
public let ownedByAnotherAccountReason = "id is not yours"

/// Moves the device catalog into an account: every row and file is copied into the account's
/// store, where sync uploads them, and the device catalog is deleted only once the account's
/// store has sent everything. Safe to run again after a crash or a stop.
public enum CatalogCopy {
    /// A copy into one account asked of a device catalog whose copy belongs to another. A copy
    /// that started continues only into the account it started for.
    public struct BoundToAnotherAccount: Error, Equatable, CustomStringConvertible {
        public let boundUserID: String
        public let requestedUserID: String

        public var description: String {
            "expected the device catalog to be bound to \(requestedUserID) or to none, got \(boundUserID)"
        }
    }

    /// Stores that do not fit the call: `device` must be the device catalog, and `account` the
    /// store of the account named.
    public struct WrongStores: Error, Equatable, CustomStringConvertible {
        public let deviceUserID: String
        public let accountUserID: String
        public let requestedUserID: String

        public var description: String {
            "expected the \(CrosstuneStore.deviceStoreID) store and \(requestedUserID)'s store, got "
                + "\(deviceUserID) and \(accountUserID)"
        }
    }

    /// A store other than the device catalog handed to ``finish(device:root:forgetStartedWithoutAccount:)``,
    /// which would delete an account's folder.
    public struct NotTheDeviceCatalog: Error, Equatable, CustomStringConvertible {
        public let userID: String

        public var description: String { "expected the \(CrosstuneStore.deviceStoreID) store, got \(userID)" }
    }

    /// Copies every row and file of the device catalog into the account's store, queued for sync
    /// with its own ID and `updated_at`. Call when a person with tunes on the device signs in,
    /// and again on each launch until ``isSettled(device:account:)`` is true.
    ///
    /// Binds the device catalog to `accountUserID` first, then writes one table at a time, so a
    /// stop leaves whole tables and a second run copies only what the first did not. The account's
    /// own settings row wins over the device's.
    ///
    /// - Throws: ``BoundToAnotherAccount`` when a copy into another account started earlier, and
    ///   ``WrongStores`` when the stores do not match the call.
    public static func copy(from device: CrosstuneStore, into account: CrosstuneStore, accountUserID: String)
        async throws
    {
        try await copy(from: device, into: account, accountUserID: accountUserID, afterEachTable: { _ in })
    }

    /// ``copy(from:into:accountUserID:)``, calling `afterEachTable` once each table's write commits,
    /// so a test can stop the copy between two tables.
    static func copy(
        from device: CrosstuneStore, into account: CrosstuneStore, accountUserID: String,
        afterEachTable: @escaping (SyncTable) throws -> Void
    ) async throws {
        guard device.isDevice, account.userID == accountUserID else {
            throw WrongStores(
                deviceUserID: device.userID, accountUserID: account.userID, requestedUserID: accountUserID)
        }
        try await bind(device, to: accountUserID)
        let tables = Tables(device: device, account: account, afterEachTable: afterEachTable)
        try await tables.copySettings(accountUserID: accountUserID)
        try await tables.copyRows(SavedPlace.self)
        try await tables.copyRows(Tune.self)
        try await tables.copyRows(UserTune.self)
        try await tables.copyRows(TuneList.self)
        try await tables.copyRows(ListItem.self)
        try await tables.copyRows(RecordingLink.self)
        try await tables.copyRecordings()
        try await tables.copyRows(RecordingLoop.self)
        try await tables.copyScans()
        try await tables.copyEvents(PlayEvent.self)
        try await tables.copyEvents(PracticeSession.self)
        try await tables.copyEvents(ScanView.self)
    }

    /// Whether the account's store has sent everything the copy gave it, so the device catalog can
    /// go. A copied row counts once the account's outbox no longer holds it, or while the server
    /// holds it back for the plan. A copied file counts once uploaded, held for the plan, or
    /// blocked for quota. False until a copy into `account` has copied every live row.
    public static func isSettled(device: CrosstuneStore, account: CrosstuneStore) async throws -> Bool {
        let (boundUser, deviceIDs, isCapturing) = try await device.read { db in
            (
                try Meta.value(db, .deviceCatalogBoundUser, as: String.self), try liveRowIDs(db),
                try RecordingFile.filter(RecordingFile.CodingKeys.localState == LocalFileState.capturing).fetchCount(db)
                    > 0
            )
        }
        guard boundUser == account.userID, !isCapturing else { return false }
        return try await account.read { db in
            let copied = try copiedRowIDs(in: db)
            guard deviceIDs.isSubset(of: copied) else { return false }
            let held = try StoreWriter.localOnlyRows(in: db)
            for entry in try OutboxEntry.fetchAll(db) where copied.contains(entry.rowID) {
                let heldRowID = SyncTable.fileTables.contains(entry.tableName) ? entry.rowID : entry.recordingID
                guard entry.op == .upsert, let heldRowID, held.contains(heldRowID) else { return false }
            }
            let movedStates: Set<LocalFileState> = [.uploaded, .downloaded, .blockedQuota]
            for file in try RecordingFile.fetchAll(db) where copied.contains(file.id) {
                guard movedStates.contains(file.localState) || held.contains(file.id) else { return false }
            }
            for file in try ScanFile.fetchAll(db) where copied.contains(file.scanID) {
                let isMoved =
                    file.origin == .downloaded || file.error == ScanFile.storageFullError || held.contains(file.scanID)
                guard isMoved else { return false }
            }
            return true
        }
    }

    /// Closes and deletes the device catalog, then calls `forgetStartedWithoutAccount` so the next
    /// launch opens the account rather than an empty device catalog. Call only once
    /// ``isSettled(device:account:)`` is true: the device catalog may hold the only copy of a
    /// person's tunes.
    public static func finish(
        device: CrosstuneStore, root: URL = CrosstuneStore.defaultRoot, forgetStartedWithoutAccount: () -> Void
    ) throws {
        guard device.isDevice else { throw NotTheDeviceCatalog(userID: device.userID) }
        try device.close()
        try CrosstuneStore.delete(userID: CrosstuneStore.deviceStoreID, root: root)
        forgetStartedWithoutAccount()
    }

    private static func bind(_ device: CrosstuneStore, to accountUserID: String) async throws {
        try await device.write { writer in
            if let bound = try writer.meta(.deviceCatalogBoundUser, as: String.self) {
                guard bound == accountUserID else {
                    throw BoundToAnotherAccount(boundUserID: bound, requestedUserID: accountUserID)
                }
            } else {
                try writer.setMeta(.deviceCatalogBoundUser, to: accountUserID)
            }
        }
    }

    /// The IDs of every live row the device catalog holds that a copy carries under its own ID:
    /// every table but settings, whose row takes the account's ID.
    private static func liveRowIDs(_ db: Database) throws -> Set<String> {
        var ids = Set<String>()
        for table in SyncTable.allCases where table != .userSettings && table != .entitlements {
            let live = table.isEvent ? "" : " WHERE deleted_at IS NULL"
            ids.formUnion(try String.fetchAll(db, sql: "SELECT id FROM \(table.rawValue)\(live)"))
        }
        return ids
    }

    static func copiedRowIDs(in db: Database) throws -> Set<String> {
        Set(try Meta.value(db, .copiedRowIDs, as: [String].self) ?? [])
    }

    static func setCopiedRowIDs(_ ids: Set<String>, in db: Database) throws {
        try Meta.set(db, .copiedRowIDs, to: ids.sorted())
    }
}

extension CatalogCopy {
    /// One copy's work, table by table. Each table lands in one account write with the IDs it
    /// copied, so `copied_row_ids` always names exactly the rows that landed.
    fileprivate struct Tables {
        let device: CrosstuneStore
        let account: CrosstuneStore
        let afterEachTable: (SyncTable) throws -> Void

        /// Writes the device's settings under the account's settings ID, unless the account has
        /// a settings row.
        func copySettings(accountUserID: String) async throws {
            let deviceSettingsID = UserSettings.rowID(clerkUserID: CrosstuneStore.deviceStoreID)
            let settings = try await device.read { db in try UserSettings.fetchOne(db, key: deviceSettingsID) }
            if var settings, settings.deletedAt == nil {
                settings.id = UserSettings.rowID(clerkUserID: accountUserID)
                try await account.write { [settings] writer in
                    guard try !UserSettings.exists(writer.db, key: settings.id) else { return }
                    try writer.put(settings, at: settings.updatedAt)
                    var copied = try CatalogCopy.copiedRowIDs(in: writer.db)
                    copied.insert(settings.id)
                    try CatalogCopy.setCopiedRowIDs(copied, in: writer.db)
                }
            }
            try afterEachTable(.userSettings)
        }

        func copyRows<Record: SyncedRecord>(_: Record.Type) async throws {
            let rows = try await device.read { db in try Record.fetchAll(db) }
            try await account.write { writer in
                var copied = try CatalogCopy.copiedRowIDs(in: writer.db)
                for row in rows { try Self.copy(row, with: writer, copied: &copied) }
                try CatalogCopy.setCopiedRowIDs(copied, in: writer.db)
            }
            try afterEachTable(Record.table)
        }

        /// Copies the recordings and, in the same write, the rows of the audio files copied
        /// before it, so a file row never names a file that is not there.
        func copyRecordings() async throws {
            let (rows, files) = try await device.read { db in
                (try Recording.fetchAll(db), try RecordingFile.fetchAll(db))
            }
            let inAccount = try await account.read { db in
                try String.fetchSet(db, RecordingFile.select(RecordingFile.CodingKeys.id))
            }
            let live = Set(rows.filter { $0.deletedAt == nil }.map(\.id))
            var copiedFiles: [RecordingFile] = []
            for file in files
            where live.contains(file.id) && !inAccount.contains(file.id) && file.localState != .capturing {
                guard let fileName = file.fileName,
                    try Self.copyFile(named: fileName, from: device.audioFolder, to: account.audioFolder)
                else { continue }
                var peaksFileName = file.peaksFileName
                if let peaks = peaksFileName,
                    try !Self.copyFile(named: peaks, from: device.audioFolder, to: account.audioFolder)
                {
                    peaksFileName = nil
                }
                copiedFiles.append(
                    RecordingFile(
                        id: file.id, localState: .captured, fileName: fileName, contentType: file.contentType,
                        bytes: file.bytes, localDurationMs: file.localDurationMs, blobRev: file.blobRev,
                        blobStartMs: file.blobStartMs, peaksFileName: peaksFileName,
                        peaksRev: peaksFileName == nil ? nil : file.peaksRev, tuneID: file.tuneID,
                        recordedAt: file.recordedAt, updatedAt: file.updatedAt))
            }
            try await account.write { [copiedFiles] writer in
                var copied = try CatalogCopy.copiedRowIDs(in: writer.db)
                for row in rows { try Self.copy(row, with: writer, copied: &copied) }
                for file in copiedFiles where try !RecordingFile.exists(writer.db, key: file.id) {
                    try file.insert(writer.db)
                }
                try CatalogCopy.setCopiedRowIDs(copied, in: writer.db)
            }
            try afterEachTable(.recordings)
        }

        /// Copies the scans and, in the same write, the rows of the images copied before it.
        func copyScans() async throws {
            let (rows, files) = try await device.read { db in
                (try ScanRecord.fetchAll(db), try ScanFile.fetchAll(db))
            }
            let inAccount = try await account.read { db in
                try String.fetchSet(db, ScanFile.select(ScanFile.CodingKeys.scanID))
            }
            let live = Set(rows.filter { $0.deletedAt == nil }.map(\.id))
            var copiedFiles: [ScanFile] = []
            for file in files where live.contains(file.scanID) && !inAccount.contains(file.scanID) {
                guard try Self.copyFile(named: file.fileName, from: device.scansFolder, to: account.scansFolder)
                else { continue }
                copiedFiles.append(ScanFile(scanID: file.scanID, fileName: file.fileName, origin: .captured))
            }
            try await account.write { [copiedFiles] writer in
                var copied = try CatalogCopy.copiedRowIDs(in: writer.db)
                for row in rows { try Self.copy(row, with: writer, copied: &copied) }
                for file in copiedFiles where try !ScanFile.exists(writer.db, key: file.scanID) {
                    try file.insert(writer.db)
                }
                try CatalogCopy.setCopiedRowIDs(copied, in: writer.db)
            }
            try afterEachTable(.scans)
        }

        func copyEvents<Event: EventRecord>(_: Event.Type) async throws {
            let rows = try await device.read { db in try Event.fetchAll(db) }
            try await account.write { writer in
                var copied = try CatalogCopy.copiedRowIDs(in: writer.db)
                for row in rows where try !Event.exists(writer.db, key: row.id) {
                    try writer.record(row)
                    copied.insert(row.id)
                }
                try CatalogCopy.setCopiedRowIDs(copied, in: writer.db)
            }
            try afterEachTable(Event.table)
        }

        /// Queues `row` in the account's store unless the account already holds it as new or
        /// newer, so a second run queues nothing. A row this device deleted after an earlier run
        /// copied it is deleted in the account too.
        private static func copy<Record: SyncedRecord>(
            _ row: Record, with writer: StoreWriter, copied: inout Set<String>
        ) throws {
            let stored = try Record.fetchOne(writer.db, key: row.id)
            if let deletedAt = row.deletedAt {
                if let stored, stored.deletedAt == nil, copied.contains(row.id) {
                    try writer.tombstone(Record.self, id: row.id, at: deletedAt)
                }
                return
            }
            if let stored, stored.updatedAt >= row.updatedAt {
                copied.insert(row.id)
                return
            }
            try writer.put(row, at: row.updatedAt)
            copied.insert(row.id)
        }

        /// Copies one file between the stores' folders, and returns false when the device has no
        /// such file. `FileManager` clones on APFS, so a copy takes no more disk until one side
        /// changes. A copy a crash cut short has no row naming it and is replaced whole.
        private static func copyFile(named name: String, from source: URL, to destination: URL) throws -> Bool {
            let from = source.appending(path: name)
            let to = destination.appending(path: name)
            guard FileManager.default.fileExists(atPath: from.path(percentEncoded: false)) else { return false }
            do {
                try FileManager.default.removeItem(at: to)
            } catch CocoaError.fileNoSuchFile {
                // Nothing left from an earlier run.
            }
            try FileManager.default.copyItem(at: from, to: to)
            // Until the server holds it, the account's copy is the one a backup must keep.
            try CrosstuneStore.setExcludedFromBackup(to, false)
            return true
        }
    }
}

extension StoreWriter {
    /// One column that names a row of `parent` by ID. `child` is a table name, local tables
    /// included, and `childTable` the synced table it is, nil for a local one.
    private struct IDReference {
        let parent: SyncTable
        let child: String
        let column: String
        let childTable: SyncTable?
    }

    /// Every column that names a copied row, which a new ID must rewrite.
    private static let idReferences: [IDReference] = [
        IDReference(parent: .tunes, child: "user_tunes", column: "tune_id", childTable: .userTunes),
        IDReference(parent: .tunes, child: "recording_links", column: "tune_id", childTable: .recordingLinks),
        IDReference(parent: .tunes, child: "recordings", column: "tune_id", childTable: .recordings),
        IDReference(parent: .tunes, child: "scans", column: "tune_id", childTable: .scans),
        IDReference(parent: .tunes, child: "play_events", column: "tune_id", childTable: .playEvents),
        IDReference(parent: .tunes, child: "practice_sessions", column: "tune_id", childTable: .practiceSessions),
        IDReference(parent: .tunes, child: "scan_views", column: "tune_id", childTable: .scanViews),
        IDReference(parent: .tunes, child: RecordingFile.databaseTableName, column: "tune_id", childTable: nil),
        IDReference(parent: .userTunes, child: "list_items", column: "user_tune_id", childTable: .listItems),
        IDReference(parent: .lists, child: "list_items", column: "list_id", childTable: .listItems),
        IDReference(parent: .lists, child: "play_events", column: "list_id", childTable: .playEvents),
        IDReference(parent: .lists, child: "scan_views", column: "list_id", childTable: .scanViews),
        IDReference(parent: .recordingLinks, child: "user_tunes", column: "play_link_id", childTable: .userTunes),
        IDReference(parent: .recordingLinks, child: "play_events", column: "link_id", childTable: .playEvents),
        IDReference(parent: .places, child: "recordings", column: "place_id", childTable: .recordings),
        IDReference(parent: .recordings, child: "recording_loops", column: "recording_id", childTable: .recordingLoops),
        IDReference(parent: .recordings, child: "play_events", column: "recording_id", childTable: .playEvents),
        IDReference(
            parent: .recordings, child: "practice_sessions", column: "recording_id", childTable: .practiceSessions),
        IDReference(parent: .recordings, child: "user_tunes", column: "play_recording_id", childTable: .userTunes),
        IDReference(parent: .recordings, child: "recordings", column: "split_from_id", childTable: .recordings),
        IDReference(parent: .recordings, child: RecordingFile.databaseTableName, column: "id", childTable: nil),
        IDReference(parent: .scans, child: ScanFile.databaseTableName, column: "scan_id", childTable: nil),
    ]

    /// Gives each copied row the server refused with ``ownedByAnotherAccountReason`` a new ID,
    /// rewrites every reference to it, and queues the moved row and every row below it again, so
    /// none of them is refused for naming a row the account does not own. Returns how many rows
    /// moved. Only a row whose sent upsert is still the queued one moves; a later edit goes out
    /// under the old ID and moves when the server refuses it.
    func moveCopiedRowsOwnedElsewhere(
        _ results: [PushResult], sent: [OutboxEntry], pending: [RowKey: PendingEntry]
    ) throws -> Int {
        let refused = results.filter { result in
            result.status == .invalid && result.reason == ownedByAnotherAccountReason
                && result.table != .userSettings && result.table != .entitlements
        }
        guard !refused.isEmpty else { return 0 }
        var copied = try CatalogCopy.copiedRowIDs(in: db)
        let sentByKey = Dictionary(
            sent.map { (RowKey(table: $0.tableName, id: $0.rowID), $0) }, uniquingKeysWith: { _, latest in latest })
        var moved = 0
        for result in refused where copied.contains(result.id) {
            let key = RowKey(table: result.table, id: result.id)
            guard let entry = sentByKey[key], entry.op == .upsert, let current = pending[key],
                current.seq == entry.seq, current.updatedAt == entry.updatedAt
            else { continue }
            let newRowID = newID()
            try moveRow(result.table, from: result.id, to: newRowID)
            try OutboxEntry.filter(
                OutboxEntry.CodingKeys.tableName == result.table.rawValue && OutboxEntry.CodingKeys.rowID == result.id
            ).deleteAll(db)
            copied.insert(newRowID)
            moved += 1
        }
        if moved > 0 { try CatalogCopy.setCopiedRowIDs(copied, in: db) }
        return moved
    }

    private func moveRow(_ table: SyncTable, from oldID: String, to newRowID: String) throws {
        try db.execute(sql: "UPDATE \(table.rawValue) SET id = ? WHERE id = ?", arguments: [newRowID, oldID])
        if table == .recordingLoops {
            let sessions = try PracticeSession.fetchAll(
                db,
                sql: "SELECT * FROM practice_sessions WHERE EXISTS (SELECT 1 FROM json_each(loop_ids) WHERE value = ?)",
                arguments: [oldID])
            for var session in sessions {
                session.loopIDs = session.loopIDs.map { $0 == oldID ? newRowID : $0 }
                try session.update(db)
                try requeue(.practiceSessions, id: session.id)
            }
        }
        try requeue(table, id: newRowID, evenIfSent: true)
        var visited: Set<RowKey> = [RowKey(table: table, id: newRowID)]
        for reference in Self.idReferences where reference.parent == table {
            // A local table's row is never queued, so only a synced child is read before the rewrite.
            let children =
                reference.childTable == nil
                ? []
                : try String.fetchAll(
                    db, sql: "SELECT id FROM \(reference.child) WHERE \(reference.column) = ?", arguments: [oldID])
            try db.execute(
                sql: "UPDATE \(reference.child) SET \(reference.column) = ? WHERE \(reference.column) = ?",
                arguments: [newRowID, oldID])
            guard let childTable = reference.childTable else { continue }
            for child in children { try requeueWithDescendants(childTable, id: child, visited: &visited) }
        }
        if (try meta(.localOnlyRows, as: [String].self) ?? []).contains(oldID) {
            try releaseLocalOnlyRows([oldID])
            try addLocalOnlyRows([newRowID])
        }
    }

    /// Queues a row and every row below it again, so a row the server refused alongside a moved
    /// parent goes out after it rather than being dropped.
    private func requeueWithDescendants(_ table: SyncTable, id: String, visited: inout Set<RowKey>) throws {
        guard visited.insert(RowKey(table: table, id: id)).inserted else { return }
        try requeue(table, id: id)
        for reference in Self.idReferences where reference.parent == table {
            guard let childTable = reference.childTable else { continue }
            let children = try String.fetchAll(
                db, sql: "SELECT id FROM \(reference.child) WHERE \(reference.column) = ?", arguments: [id])
            for child in children { try requeueWithDescendants(childTable, id: child, visited: &visited) }
        }
    }

    /// Queues a live row's upsert again, one millisecond past its stamp. A deleted row stays as it
    /// is, since an upsert would bring it back. An event is queued again only while it waits to
    /// be pushed, or when `evenIfSent`: the server keeps a pushed event as it first arrived.
    private func requeue(_ table: SyncTable, id: String, evenIfSent: Bool = false) throws {
        func requeueRow<Record: SyncedRecord>(_: Record.Type) throws {
            guard let row = try Record.fetchOne(db, key: id), row.deletedAt == nil else { return }
            try put(row, at: row.updatedAt)
        }
        func requeueEvent<Event: EventRecord>(_: Event.Type) throws {
            guard try evenIfSent || Outbox.hasEntry(db, table: table, rowID: id),
                let event = try Event.fetchOne(db, key: id)
            else { return }
            try record(event)
        }
        switch table {
        case .playEvents: try requeueEvent(PlayEvent.self)
        case .practiceSessions: try requeueEvent(PracticeSession.self)
        case .scanViews: try requeueEvent(ScanView.self)
        case .entitlements: return
        default:
            guard let type = table.recordType else { return }
            try requeueRow(type)
        }
    }
}
