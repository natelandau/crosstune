import Foundation
import GRDB

/// The reason a push result gives for a row whose ID another account already holds, as after a
/// device backup restored to a second phone copied the same catalog into a second account.
public let ownedByAnotherAccountReason = "id is not yours"

/// Moves the device catalog into an account: every row and file is copied into the account's
/// store, where sync uploads them, and the device catalog is deleted only once the server has
/// accepted everything. Safe to run again after a crash or a stop.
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

    /// A store other than the device catalog handed to ``finish(device:account:root:)``,
    /// which would delete an account's folder.
    public struct NotTheDeviceCatalog: Error, Equatable, CustomStringConvertible {
        public let userID: String

        public var description: String { "expected the \(CrosstuneStore.deviceStoreID) store, got \(userID)" }
    }

    /// A finish asked before the server accepted everything the copy gave `accountUserID`'s store.
    public struct NotSettled: Error, Equatable, CustomStringConvertible {
        public let accountUserID: String

        public init(accountUserID: String) {
            self.accountUserID = accountUserID
        }

        public var description: String {
            "expected every copied row and file to be accepted into \(accountUserID)'s account, but some are not"
        }
    }

    /// The device catalog's meta values that carry over to an account that has none of its own.
    private static let copiedPreferences: [MetaKey] = [.keepOffline, .catalogFilters, .listShowArchived]

    /// Copies every row and file of the device catalog into the account's store, queued for sync
    /// with its own ID and `updated_at`. Call when a person with tunes on the device signs in,
    /// and again on each launch until ``isSettled(device:account:)`` is true.
    ///
    /// Binds the device catalog to `accountUserID` first, then writes one table at a time, so a
    /// stop leaves whole tables and a second run copies only what the first did not. A row that
    /// took a new ID in the account is written to that ID. The account's own settings row and
    /// preferences win over the device's.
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
        // A copy that starts drops what a finished earlier copy into this account left, so those
        // rows never hold this one back. Before the bind, so a stop between the two clears again.
        if try await device.meta(.deviceCatalogBoundUser, as: String.self) == nil {
            try await account.write { writer in _ = try CopiedRow.deleteAll(writer.db) }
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

    /// Where a copy into an account stands, as sign-out weighs it.
    public struct Progress: Equatable, Sendable {
        /// See ``hasWorkUnderWay(in:)``.
        public let hasWorkUnderWay: Bool
        /// See ``isSettled(device:account:)``.
        public let isSettled: Bool
    }

    /// Whether the server has accepted everything the copy gave the account's store, so the device
    /// catalog can go. A copied row counts once the server has stored it, or while it holds it back
    /// for the plan, and never while the server refuses it. A copied file counts once uploaded, held
    /// for the plan, or blocked for quota. False until a copy into `account` has copied every live
    /// row.
    public static func isSettled(device: CrosstuneStore, account: CrosstuneStore) async throws -> Bool {
        try await progress(device: device, account: account).isSettled
    }

    /// Both ``hasWorkUnderWay(in:)`` and ``isSettled(device:account:)``, reading the account's
    /// copied rows and outbox once for both.
    public static func progress(device: CrosstuneStore, account: CrosstuneStore) async throws -> Progress {
        let (boundUser, deviceIDs, isCapturing) = try await device.read { db in
            (
                try Meta.value(db, .deviceCatalogBoundUser, as: String.self), try liveRowIDs(db),
                try RecordingFile.filter(RecordingFile.CodingKeys.localState == LocalFileState.capturing)
                    .fetchCount(db) > 0
            )
        }
        let isBound = boundUser == account.userID && !isCapturing
        return try await account.read { db in
            let copied = try CopiedRow.fetchAll(db)
            let queued = try queuedEntries(db)
            let hasWork = try hasWorkUnderWay(db, copied: copied, queued: queued)
            let isSettled =
                try isBound && !hasWork && deviceIDs.isSubset(of: copied.map(\.deviceID))
                && copied.allSatisfy({ $0.refusedReason == nil }) && isAccepted(db, copied: copied, queued: queued)
            return Progress(hasWorkUnderWay: hasWork, isSettled: isSettled)
        }
    }

    /// Whether the server has stored every copied row that is not queued to send.
    private static func isAccepted(
        _ db: Database, copied: [CopiedRow], queued: [StoreWriter.RowKey: OutboxEntry]
    ) throws -> Bool {
        for table in Set(copied.map(\.table)) {
            let unaccepted = try unacceptedCopiedIDs(db, table: table)
            if unaccepted.contains(where: { queued[StoreWriter.RowKey(table: table, id: $0)] == nil }) { return false }
        }
        return true
    }

    /// Whether the account's store still sends or uploads something the copy gave it: a copied row
    /// queued to send that the plan does not hold back, or a copied file neither uploaded nor held.
    /// A row the server refuses, and its file, is not under way, since nothing sends it again.
    /// Sign-out waits for this, where deleting the device catalog waits for
    /// ``isSettled(device:account:)``.
    public static func hasWorkUnderWay(in account: CrosstuneStore) async throws -> Bool {
        try await account.read { db in
            try hasWorkUnderWay(db, copied: try CopiedRow.fetchAll(db), queued: try queuedEntries(db))
        }
    }

    private static func queuedEntries(_ db: Database) throws -> [StoreWriter.RowKey: OutboxEntry] {
        Dictionary(
            try OutboxEntry.fetchAll(db).map { (StoreWriter.RowKey(table: $0.tableName, id: $0.rowID), $0) },
            uniquingKeysWith: { first, _ in first })
    }

    private static func hasWorkUnderWay(
        _ db: Database, copied: [CopiedRow], queued: [StoreWriter.RowKey: OutboxEntry]
    ) throws -> Bool {
        let held = try StoreWriter.localOnlyRows(in: db)
        let live = copied.filter { $0.refusedReason == nil }
        for row in live {
            guard let entry = queued[StoreWriter.RowKey(table: row.table, id: row.accountID)] else { continue }
            let heldRowID = SyncTable.fileTables.contains(row.table) ? entry.rowID : entry.recordingID
            guard entry.op == .upsert, let heldRowID, held.contains(heldRowID) else { return true }
        }
        let accountIDs = Set(live.map(\.accountID))
        let movedStates: Set<LocalFileState> = [.uploaded, .downloaded, .blockedQuota]
        for file in try RecordingFile.fetchAll(db) where accountIDs.contains(file.id) {
            guard movedStates.contains(file.localState) || held.contains(file.id) else { return true }
        }
        for file in try ScanFile.fetchAll(db) where accountIDs.contains(file.scanID) {
            let isMoved =
                file.origin == .downloaded || file.error == ScanFile.storageFullError || held.contains(file.scanID)
            guard isMoved else { return true }
        }
        return false
    }

    /// Closes and deletes the device catalog once ``isSettled(device:account:)`` is true, then
    /// forgets what was copied. The catalog's recovered files move into the account's.
    ///
    /// - Throws: ``NotSettled`` while the server has not accepted everything, since the device
    ///   catalog may hold the only copy of a person's tunes, and ``NotTheDeviceCatalog`` for any
    ///   other store.
    public static func finish(
        device: CrosstuneStore, account: CrosstuneStore, root: URL = CrosstuneStore.defaultRoot
    ) async throws {
        guard device.isDevice else { throw NotTheDeviceCatalog(userID: device.userID) }
        guard try await isSettled(device: device, account: account) else {
            throw NotSettled(accountUserID: account.userID)
        }
        // A catalog whose delete fails is then deleted on its next open rather than copied again.
        try await device.setMeta(.deviceCatalogSettledInto, to: account.userID)
        try device.close()
        // A catalog the clear cannot read as settled stays, with what the copy recorded.
        let outcome = try CrosstuneStore.clearSettledDeviceCatalog(root: root)
        guard outcome == .cleared else { throw NotSettled(accountUserID: account.userID) }
        // After the delete: with the device catalog still there, a run without these rows would
        // copy a row that took a new ID under its old one again.
        try await account.write { writer in
            _ = try CopiedRow.deleteAll(writer.db)
            // The recovered files moved in change no row, so what counts them reads again.
            try writer.db.notifyChanges(in: .fullDatabase)
        }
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

    /// The IDs of every live row the device catalog holds, but its settings row, which an account
    /// with settings of its own never takes.
    private static func liveRowIDs(_ db: Database) throws -> Set<String> {
        var ids = Set<String>()
        for table in SyncTable.allCases where table != .userSettings && table != .entitlements {
            let live = table.isEvent ? "" : " WHERE deleted_at IS NULL"
            ids.formUnion(try String.fetchAll(db, sql: "SELECT id FROM \(table.rawValue)\(live)"))
        }
        return ids
    }

    /// The account IDs of rows copied into `table` that the server has not stored. A stored row is
    /// one it wrote back with a `server_seq`, or one deleted here before the server took it, which
    /// the person no longer wants.
    private static func unacceptedCopiedIDs(_ db: Database, table: SyncTable) throws -> [String] {
        let accepted = table.isEvent ? "t.server_seq > 0" : "(t.server_seq > 0 OR t.deleted_at IS NOT NULL)"
        return try String.fetchAll(
            db,
            sql: """
                SELECT c.account_id FROM copied_rows c
                LEFT JOIN \(table.rawValue) t ON t.id = c.account_id AND \(accepted)
                WHERE c.table_name = ? AND t.id IS NULL
                """, arguments: [table.rawValue])
    }

    /// `row` with its ID and every ID it names replaced by the account's ID for a row that took a
    /// new one, so a run after a move writes to the moved row.
    fileprivate static func mapped<Row: Codable>(_ row: Row, table: SyncTable, moved: [String: String]) throws -> Row {
        guard !moved.isEmpty else { return row }
        var object = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(row))
        var changed = false
        let columns = ["id"] + StoreWriter.idReferences.filter { $0.childTable == table }.map(\.column)
        for column in columns {
            guard case .string(let id) = object[column], let to = moved[id] else { continue }
            object[column] = .string(to)
            changed = true
        }
        if table == .practiceSessions, case .array(let loops) = object["loop_ids"] {
            let mappedLoops = loops.map { loop in
                guard case .string(let id) = loop, let to = moved[id] else { return loop }
                changed = true
                return JSONValue.string(to)
            }
            object["loop_ids"] = .array(mappedLoops)
        }
        guard changed else { return row }
        return try JSONDecoder().decode(Row.self, from: JSONEncoder().encode(object))
    }
}

/// One row a copy of the device catalog put in the account's store: its ID in the device catalog,
/// its ID here, which differs once the server said another account owns the first, and the
/// server's refusal while it refuses the row.
struct CopiedRow: Codable, Sendable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "copied_rows"

    var deviceID: String
    var table: SyncTable
    var accountID: String
    var refusedReason: String?

    enum CodingKeys: String, CodingKey, ColumnExpression {
        case deviceID = "device_id"
        case table = "table_name"
        case accountID = "account_id"
        case refusedReason = "refused_reason"
    }

    /// The account ID of every copied row that took a new one, keyed by its device ID.
    static func movedIDs(_ db: Database) throws -> [String: String] {
        let rows = try filter(CodingKeys.deviceID != CodingKeys.accountID).fetchAll(db)
        return Dictionary(rows.map { ($0.deviceID, $0.accountID) }, uniquingKeysWith: { first, _ in first })
    }
}

extension CatalogCopy {
    /// One copy's work, table by table. Each table lands in one account write with the rows it
    /// copied, so `copied_rows` always names exactly the rows that landed.
    fileprivate struct Tables {
        let device: CrosstuneStore
        let account: CrosstuneStore
        let afterEachTable: (SyncTable) throws -> Void

        /// Writes the device's settings under the account's settings ID, and each of its
        /// preferences, unless the account has its own.
        func copySettings(accountUserID: String) async throws {
            let deviceSettingsID = UserSettings.rowID(clerkUserID: CrosstuneStore.deviceStoreID)
            let (settings, queued, preferences, aiReadingTurnedOff) = try await device.read { db in
                (
                    try UserSettings.fetchOne(db, key: deviceSettingsID),
                    try Outbox.entry(db, table: .userSettings, rowID: deviceSettingsID)?.data ?? [:],
                    try CatalogCopy.copiedPreferences.compactMap { key in try Meta.text(db, key).map { (key, $0) } },
                    try Meta.text(db, .aiReadingTurnedOff)
                )
            }
            let accountSettingsID = UserSettings.rowID(clerkUserID: accountUserID)
            try await account.write { writer in
                for (key, text) in preferences { try Meta.setTextIfAbsent(writer.db, key, to: text) }
                guard var settings, settings.deletedAt == nil,
                    try !CopiedRow.exists(writer.db, key: settings.id),
                    try !UserSettings.exists(writer.db, key: accountSettingsID)
                else { return }
                try CopiedRow(deviceID: settings.id, table: .userSettings, accountID: accountSettingsID)
                    .insert(writer.db)
                settings.id = accountSettingsID
                // Before the first pull, an account with its own settings looks like one with none, and its
                // no wins over a yes of this device.
                if try MetaKey.pullCursor.value(in: writer.db, as: Int64.self) == nil {
                    if settings.aiPhotosAllowed == true { settings.aiPhotosAllowed = nil }
                    if settings.aiTextAllowed == true { settings.aiTextAllowed = nil }
                }
                // The device catalog is never pushed, so its queued change holds every answer that the
                // person gave in it.
                try writer.put(settings, changed: Set(queued.keys), at: settings.updatedAt)
                // It explains the answers about AI in these settings, and an account with its own can have
                // allowed AI.
                if let aiReadingTurnedOff {
                    try Meta.setTextIfAbsent(writer.db, .aiReadingTurnedOff, to: aiReadingTurnedOff)
                }
            }
            try afterEachTable(.userSettings)
        }

        func copyRows<Record: SyncedRecord>(_: Record.Type) async throws {
            let rows = try await device.read { db in try Record.fetchAll(db) }
            try await account.write { writer in
                let moved = try CopiedRow.movedIDs(writer.db)
                var known = try KnownRows(writer.db, table: Record.table)
                for row in rows { try Self.copy(row, with: writer, moved: moved, known: &known) }
            }
            try afterEachTable(Record.table)
        }

        /// Copies the recordings and, in the same write, the rows of the audio files copied
        /// before it, so a file row never names a file that is not there, and the recordings
        /// still waiting for a place name.
        func copyRecordings() async throws {
            let (rows, files, placesToName) = try await device.read { db in
                (try Recording.fetchAll(db), try RecordingFile.fetchAll(db), try StoreWriter.placesToName(in: db))
            }
            let (moved, inAccount) = try await account.read { db in
                (
                    try CopiedRow.movedIDs(db),
                    try String.fetchSet(db, RecordingFile.select(RecordingFile.CodingKeys.id))
                )
            }
            let live = Set(rows.filter { $0.deletedAt == nil }.map(\.id))
            var copiedFiles: [(deviceID: String, file: RecordingFile)] = []
            for file in files where live.contains(file.id) && file.localState != .capturing {
                let accountID = moved[file.id] ?? file.id
                guard !inAccount.contains(accountID), let fileName = file.fileName,
                    try Self.copyFile(named: fileName, from: device.audioFolder, to: account.audioFolder)
                else { continue }
                var peaksFileName = file.peaksFileName
                if let peaks = peaksFileName,
                    try !Self.copyFile(named: peaks, from: device.audioFolder, to: account.audioFolder)
                {
                    peaksFileName = nil
                }
                copiedFiles.append(
                    (
                        file.id,
                        RecordingFile(
                            id: accountID, localState: .captured, fileName: fileName, contentType: file.contentType,
                            bytes: file.bytes, localDurationMs: file.localDurationMs, blobRev: file.blobRev,
                            blobStartMs: file.blobStartMs, peaksFileName: peaksFileName,
                            peaksRev: peaksFileName == nil ? nil : file.peaksRev,
                            tuneID: file.tuneID.map { moved[$0] ?? $0 }, recordedAt: file.recordedAt,
                            updatedAt: file.updatedAt)
                    ))
            }
            try await account.write { [copiedFiles] writer in
                let moved = try CopiedRow.movedIDs(writer.db)
                var known = try KnownRows(writer.db, table: .recordings)
                for row in rows { try Self.copy(row, with: writer, moved: moved, known: &known) }
                // A file row copied for an ID a push result has since moved is left for the next run.
                for (deviceID, file) in copiedFiles
                where try (moved[deviceID] ?? deviceID) == file.id && !RecordingFile.exists(writer.db, key: file.id) {
                    try file.insert(writer.db)
                }
                try Self.copyPlacesToName(placesToName, with: writer, moved: moved)
            }
            try afterEachTable(.recordings)
        }

        /// Queues each recording the device has not named yet for naming here, unless it has a
        /// name here already.
        private static func copyPlacesToName(
            _ places: [PlaceToName], with writer: StoreWriter, moved: [String: String]
        ) throws {
            guard !places.isEmpty else { return }
            let queued = try StoreWriter.placesToName(in: writer.db)
            var queuedIDs = Set(queued.map(\.recordingID))
            var added: [PlaceToName] = []
            for place in places {
                let recordingID = moved[place.recordingID] ?? place.recordingID
                guard !queuedIDs.contains(recordingID),
                    let recording = try Recording.fetchOne(writer.db, key: recordingID),
                    recording.placeName == nil
                else { continue }
                added.append(PlaceToName(recordingID: recordingID, place: place.place))
                queuedIDs.insert(recordingID)
            }
            if !added.isEmpty { try writer.setMeta(.placesToName, to: queued + added) }
        }

        /// Copies the scans and, in the same write, the rows of the images copied before it.
        func copyScans() async throws {
            let (rows, files) = try await device.read { db in
                (try ScanRecord.fetchAll(db), try ScanFile.fetchAll(db))
            }
            let (moved, inAccount) = try await account.read { db in
                (try CopiedRow.movedIDs(db), try String.fetchSet(db, ScanFile.select(ScanFile.CodingKeys.scanID)))
            }
            let live = Set(rows.filter { $0.deletedAt == nil }.map(\.id))
            var copiedFiles: [(deviceID: String, file: ScanFile)] = []
            for file in files where live.contains(file.scanID) {
                let accountID = moved[file.scanID] ?? file.scanID
                guard !inAccount.contains(accountID),
                    try Self.copyFile(named: file.fileName, from: device.scansFolder, to: account.scansFolder)
                else { continue }
                copiedFiles.append(
                    (file.scanID, ScanFile(scanID: accountID, fileName: file.fileName, origin: .captured)))
            }
            try await account.write { [copiedFiles] writer in
                let moved = try CopiedRow.movedIDs(writer.db)
                var known = try KnownRows(writer.db, table: .scans)
                for row in rows { try Self.copy(row, with: writer, moved: moved, known: &known) }
                for (deviceID, file) in copiedFiles
                where try (moved[deviceID] ?? deviceID) == file.scanID
                    && !ScanFile.exists(writer.db, key: file.scanID)
                {
                    try file.insert(writer.db)
                }
            }
            try afterEachTable(.scans)
        }

        func copyEvents<Event: EventRecord>(_: Event.Type) async throws {
            let rows = try await device.read { db in try Event.fetchAll(db) }
            try await account.write { writer in
                let moved = try CopiedRow.movedIDs(writer.db)
                var known = try KnownRows(writer.db, table: Event.table)
                for deviceRow in rows where !known.copied.contains(deviceRow.id) {
                    let row = try CatalogCopy.mapped(deviceRow, table: Event.table, moved: moved)
                    try CopiedRow(deviceID: deviceRow.id, table: Event.table, accountID: row.id).insert(writer.db)
                    known.copied.insert(deviceRow.id)
                    if known.inAccount.insert(row.id).inserted { try writer.record(row) }
                }
            }
            try afterEachTable(Event.table)
        }

        /// Queues `deviceRow` in the account's store, at the account's ID for it, unless the account
        /// already holds it as new or newer, so a second run queues nothing. A row this device
        /// deleted after an earlier run copied it is deleted in the account too.
        private static func copy<Record: SyncedRecord>(
            _ deviceRow: Record, with writer: StoreWriter, moved: [String: String], known: inout KnownRows
        ) throws {
            let row = try CatalogCopy.mapped(deviceRow, table: Record.table, moved: moved)
            let stored = known.inAccount.contains(row.id) ? try Record.fetchOne(writer.db, key: row.id) : nil
            let isCopied = known.copied.contains(deviceRow.id)
            if let deletedAt = row.deletedAt {
                if let stored, stored.deletedAt == nil, isCopied {
                    try writer.tombstone(Record.self, id: row.id, at: deletedAt)
                }
                return
            }
            if !isCopied {
                try CopiedRow(deviceID: deviceRow.id, table: Record.table, accountID: row.id).insert(writer.db)
                known.copied.insert(deviceRow.id)
            }
            if let stored, stored.updatedAt >= row.updatedAt { return }
            try writer.put(row, at: row.updatedAt)
            known.inAccount.insert(row.id)
        }

        /// The rows of one table a copy's write starts from, read once before its loop rather than
        /// once per row.
        struct KnownRows {
            /// The device IDs the copy has recorded, in any table, since a device ID names one row.
            var copied: Set<String>
            /// The IDs the account's table holds.
            var inAccount: Set<String>

            init(_ db: Database, table: SyncTable) throws {
                copied = try String.fetchSet(db, sql: "SELECT device_id FROM copied_rows")
                inAccount = try String.fetchSet(db, sql: "SELECT id FROM \(table.rawValue)")
            }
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
    struct IDReference {
        let parent: SyncTable
        let child: String
        let column: String
        let childTable: SyncTable?
    }

    /// Every column that names a copied row, which a new ID must rewrite.
    static let idReferences: [IDReference] = [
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

    /// Records the server's refusal of a copied row, so the copy is not settled while the server
    /// refuses it, and returns whether the row is a copied one.
    func recordCopiedRowRefused(_ table: SyncTable, id: String, reason: String?) throws -> Bool {
        try db.execute(
            sql: "UPDATE copied_rows SET refused_reason = ? WHERE table_name = ? AND account_id = ?",
            arguments: [reason ?? "no reason given", table.rawValue, id])
        return db.changesCount > 0
    }

    /// Clears a copied row's refusal once the server takes a later push of it.
    func clearCopiedRowRefusal(_ table: SyncTable, id: String) throws {
        try db.execute(
            sql: """
                UPDATE copied_rows SET refused_reason = NULL
                WHERE table_name = ? AND account_id = ? AND refused_reason IS NOT NULL
                """,
            arguments: [table.rawValue, id])
    }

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
        let sentByKey = Dictionary(
            sent.map { (RowKey(table: $0.tableName, id: $0.rowID), $0) }, uniquingKeysWith: { _, latest in latest })
        var moved = 0
        for result in refused {
            let key = RowKey(table: result.table, id: result.id)
            let isCopied =
                try CopiedRow.filter(
                    CopiedRow.CodingKeys.table == result.table.rawValue && CopiedRow.CodingKeys.accountID == result.id
                ).fetchCount(db) > 0
            guard isCopied, let entry = sentByKey[key], entry.op == .upsert, let current = pending[key],
                current.seq == entry.seq, current.updatedAt == entry.updatedAt
            else { continue }
            let newRowID = newID()
            try OutboxEntry.filter(
                OutboxEntry.CodingKeys.tableName == result.table.rawValue && OutboxEntry.CodingKeys.rowID == result.id
            ).deleteAll(db)
            try moveRow(result.table, from: result.id, to: newRowID)
            try db.execute(
                sql: "UPDATE copied_rows SET account_id = ? WHERE table_name = ? AND account_id = ?",
                arguments: [newRowID, result.table.rawValue, result.id])
            moved += 1
        }
        return moved
    }

    private func moveRow(_ table: SyncTable, from oldID: String, to newRowID: String) throws {
        try db.execute(sql: "UPDATE \(table.rawValue) SET id = ? WHERE id = ?", arguments: [newRowID, oldID])
        // Every reference is rewritten before any row is queued again, so a row that names the
        // moved row twice is never queued with one name still old.
        var children: [RowKey] = []
        for reference in Self.idReferences where reference.parent == table {
            if let childTable = reference.childTable {
                let ids = try String.fetchAll(
                    db, sql: "SELECT id FROM \(reference.child) WHERE \(reference.column) = ?", arguments: [oldID])
                children += ids.map { RowKey(table: childTable, id: $0) }
            }
            try db.execute(
                sql: "UPDATE \(reference.child) SET \(reference.column) = ? WHERE \(reference.column) = ?",
                arguments: [newRowID, oldID])
        }
        if table == .recordingLoops {
            let sessions = try PracticeSession.fetchAll(
                db,
                sql: "SELECT * FROM practice_sessions WHERE EXISTS (SELECT 1 FROM json_each(loop_ids) WHERE value = ?)",
                arguments: [oldID])
            for var session in sessions {
                session.loopIDs = session.loopIDs.map { $0 == oldID ? newRowID : $0 }
                try session.update(db)
                children.append(RowKey(table: .practiceSessions, id: session.id))
            }
        }
        if table == .recordings {
            let places = try Self.placesToName(in: db)
            if places.contains(where: { $0.recordingID == oldID }) {
                try setMeta(
                    .placesToName,
                    to: places.map {
                        $0.recordingID == oldID ? PlaceToName(recordingID: newRowID, place: $0.place) : $0
                    })
            }
        }
        if (try meta(.localOnlyRows, as: [String].self) ?? []).contains(oldID) {
            try releaseLocalOnlyRows([oldID])
            try addLocalOnlyRows([newRowID])
        }
        try requeue(table, id: newRowID, evenIfSent: true)
        var visited: Set<RowKey> = [RowKey(table: table, id: newRowID)]
        for child in children { try requeueWithDescendants(child.table, id: child.id, visited: &visited) }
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

    /// Queues a live row's upsert again, one millisecond past its stamp, so the batch in flight
    /// cannot settle it. A deleted row stays as it is, since an upsert would bring it back. An
    /// event is queued again only while it waits to be pushed, or when `evenIfSent`: the server
    /// keeps a pushed event as it first arrived.
    private func requeue(_ table: SyncTable, id: String, evenIfSent: Bool = false) throws {
        func requeueRow<Record: SyncedRecord>(_: Record.Type) throws {
            guard let row = try Record.fetchOne(db, key: id), row.deletedAt == nil else { return }
            try put(row, at: row.updatedAt)
        }
        func requeueEvent<Event: EventRecord>(_: Event.Type) throws {
            let queued = OutboxEntry.filter(
                OutboxEntry.CodingKeys.tableName == table.rawValue && OutboxEntry.CodingKeys.rowID == id)
            let refused = CopiedRow.filter(
                CopiedRow.CodingKeys.table == table.rawValue && CopiedRow.CodingKeys.accountID == id
                    && CopiedRow.CodingKeys.refusedReason != nil)
            // A refused copied event left the outbox but is kept for the copy, so it goes again too.
            guard try evenIfSent || queued.fetchCount(db) > 0 || refused.fetchCount(db) > 0,
                let event = try Event.fetchOne(db, key: id)
            else { return }
            // An event's stamp is its creation time, which never moves, so only a new entry, with a
            // new `seq`, tells the batch in flight apart from this one.
            try queued.deleteAll(db)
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
