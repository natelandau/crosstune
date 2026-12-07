import Foundation
import GRDB
import Synchronization

/// One user's on-device catalog: the synced tables, the outbox of unsent changes, and `meta`.
///
/// Each user has a folder, `<root>/<user ID>/`, holding `crosstune.sqlite`, an `audio/` folder,
/// and a `scans/` folder, so two accounts on one device never share data and sign-out removes
/// them together.
/// Screens read only this store. Every write goes through ``write(_:)``, which stores a row
/// and queues its change in one transaction.
public final class CrosstuneStore: Sendable {
    public enum StoreError: Error, Equatable {
        /// A user ID that is not safe as a folder name.
        case invalidUserID(String)
        /// A write after ``lockWritesUnlessUnsent()`` locked the store's writes.
        case writesLocked
    }

    public let userID: String
    public let folder: URL
    /// Read queries, including `ValueObservation`, run against this.
    public let database: DatabasePool
    private let closed = Mutex(false)
    private let writesLocked = Mutex(false)
    private let onCascadedRowsCut: @Sendable (CascadedRowsCut) -> Void

    public var audioFolder: URL { folder.appending(path: "audio", directoryHint: .isDirectory) }
    public var scansFolder: URL { folder.appending(path: "scans", directoryHint: .isDirectory) }

    /// The extension of a capture still being written, which launch recovery finds and finishes
    /// even when no row names it.
    public static let captureExtension = "aac"
    /// The extension of a finished capture, which recovery writes before the row names it.
    public static let finishedExtension = "m4a"

    /// The files each folder held when the store opened, the only ones ``deleteUnnamedFiles()``
    /// may delete, since anything written after is still settling.
    private let audioAtOpen: Set<String>
    private let scansAtOpen: Set<String>

    private init(
        userID: String, folder: URL, database: DatabasePool,
        onCascadedRowsCut: @escaping @Sendable (CascadedRowsCut) -> Void
    ) {
        self.userID = userID
        self.folder = folder
        self.database = database
        self.onCascadedRowsCut = onCascadedRowsCut
        audioAtOpen = Self.fileNames(in: folder.appending(path: "audio", directoryHint: .isDirectory))
        scansAtOpen = Self.fileNames(in: folder.appending(path: "scans", directoryHint: .isDirectory))
    }

    /// The names in `folder`, empty when it is missing.
    public static func fileNames(in folder: URL) -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
    }

    /// Where every user's folder lives: `Application Support/Users/`.
    public static var defaultRoot: URL {
        URL.applicationSupportDirectory.appending(path: "Users", directoryHint: .isDirectory)
    }

    /// The reserved ID of the device catalog, the store used without an account. No Clerk user
    /// ID has this form, and ``DeviceCatalog`` holds its rules.
    public static let deviceStoreID = "device"

    /// Whether this is the device catalog, which has no account and no sync engine.
    public var isDevice: Bool { userID == Self.deviceStoreID }

    /// Opens the user's store, creating it on first use.
    ///
    /// A store from a newer build, as after installing an older TestFlight build, is deleted
    /// with its folder and the next sync pulls everything again. One from an older build is
    /// migrated in place, as ``Schema`` describes. The device catalog is the exception: nothing
    /// else holds its tunes, so a newer one throws ``DeviceCatalog/WrittenByNewerBuild`` and stays.
    ///
    /// - Parameter onCascadedRowsCut: Called when a write cuts a queued change's `cascaded`
    ///   list, so the app can report it: this module has no crash reporter of its own.
    public static func open(
        userID: String, root: URL = defaultRoot,
        onCascadedRowsCut: @escaping @Sendable (CascadedRowsCut) -> Void = { _ in }
    ) throws -> CrosstuneStore {
        try open(userID: userID, root: root, migrator: Schema.migrator, onCascadedRowsCut: onCascadedRowsCut)
    }

    static func open(
        userID: String, root: URL, migrator: DatabaseMigrator,
        onCascadedRowsCut: @escaping @Sendable (CascadedRowsCut) -> Void = { _ in }
    ) throws -> CrosstuneStore {
        let folder = try folder(for: userID, in: root)
        var database = try openDatabase(in: folder)
        do {
            if userID == deviceStoreID {
                try DeviceCatalog.migrate(database, with: migrator)
            } else {
                if try database.read(migrator.hasBeenSuperseded) {
                    try database.close()
                    try FileManager.default.removeItem(at: folder)
                    database = try openDatabase(in: folder)
                }
                try migrator.migrate(database)
            }
        } catch {
            try? database.close()
            throw error
        }
        return CrosstuneStore(
            userID: userID, folder: folder, database: database, onCascadedRowsCut: onCascadedRowsCut)
    }

    /// Deletes every audio file no recording file row names and every scan image no scan file
    /// row names, as a crash leaves between a file and its row landing or going. Call once launch
    /// recovery has run.
    ///
    /// Only files already there when the store opened are candidates, so an import, download,
    /// scan, or recording written since, whose row lands after its file, is never touched. A capture
    /// is left for recovery, and so is the finished file of a row still capturing, which
    /// recovery records.
    public func deleteUnnamedFiles() async {
        let audioAtOpen = audioAtOpen
        let scansAtOpen = scansAtOpen
        let audioFolder = audioFolder
        let scansFolder = scansFolder
        // A write, not a read, so no row naming one of these files can commit between reading the
        // names and removing the files.
        try? await database.write { [self] db in
            try ensureWritable()
            let files = try String.fetchAll(
                db, sql: "SELECT file_name FROM recording_files WHERE file_name IS NOT NULL")
            let peaks = try String.fetchAll(
                db, sql: "SELECT peaks_file_name FROM recording_files WHERE peaks_file_name IS NOT NULL")
            let capturing = try String.fetchAll(
                db, sql: "SELECT id FROM recording_files WHERE local_state = ?",
                arguments: [LocalFileState.capturing.rawValue])
            let named = Set(files + peaks + capturing.map { "\($0).\(Self.finishedExtension)" })
            let namedScans = try String.fetchSet(db, sql: "SELECT file_name FROM scan_files")
            for name in audioAtOpen where !named.contains(name) {
                let file = audioFolder.appending(path: name)
                guard file.pathExtension != Self.captureExtension else { continue }
                try? FileManager.default.removeItem(at: file)
            }
            for name in scansAtOpen where !namedScans.contains(name) {
                try? FileManager.default.removeItem(at: scansFolder.appending(path: name))
            }
        }
    }

    /// Keeps a file in or out of device backups. A file the server holds stays out, where a
    /// backup would only duplicate it.
    public static func setExcludedFromBackup(_ url: URL, _ excluded: Bool) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        var url = url
        try url.setResourceValues(values)
    }

    /// Deletes a user's folder: their database, every audio file, and every scan file. Close
    /// their open store first. The folder is gone from its path on return; its contents are
    /// removed in the background.
    public static func delete(userID: String, root: URL = defaultRoot) throws {
        try discard(folder(for: userID, in: root))
    }

    /// Deletes every user's folder except `userID`'s, such as one a failed sign-out left behind.
    public static func deleteOthers(keeping userID: String, root: URL = defaultRoot) throws {
        try deleteOthers(keeping: [userID], root: root)
    }

    /// Deletes every user's folder except those of `userIDs`. The device catalog always stays:
    /// only ``delete(userID:root:)`` removes it, once its tunes are in an account or the person
    /// chose to delete them.
    public static func deleteOthers(keeping userIDs: Set<String>, root: URL = defaultRoot) throws {
        let keep = Set(try userIDs.union([deviceStoreID]).map { try folder(for: $0, in: root).lastPathComponent })
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where !keep.contains(folder.lastPathComponent) {
            if folder.lastPathComponent.hasPrefix(trashPrefix) {
                removeInBackground(folder)
            } else {
                try discard(folder)
            }
        }
    }

    /// Removes every folder a quit left half deleted. Safe in any sign-in state, since no store
    /// ever opens a trash folder.
    public static func removeTrash(root: URL = defaultRoot) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent.hasPrefix(trashPrefix) {
            removeInBackground(folder)
        }
    }

    /// The name prefix of a folder being deleted. No user ID can start with it, so
    /// ``deleteOthers(keeping:root:)`` also clears one a quit left half deleted.
    static let trashPrefix = ".deleting-"

    /// Renames `url` to a trash name, which is quick and atomic, then removes it off the
    /// caller's thread, since a folder of audio can take a while to delete.
    private static func discard(_ url: URL) throws {
        let trash = url.deletingLastPathComponent()
            .appending(path: trashPrefix + UUID().uuidString, directoryHint: .isDirectory)
        do {
            try FileManager.default.moveItem(at: url, to: trash)
        } catch CocoaError.fileNoSuchFile {
            return
        }
        removeInBackground(trash)
    }

    /// A recursive delete blocks its thread for as long as the folder takes, so it runs here
    /// rather than on Swift's cooperative pool, where a few at once could hold every thread.
    private static let trashQueue = DispatchQueue(
        label: "app.crosstune.store.trash", qos: .utility, attributes: .concurrent)

    private static func removeInBackground(_ url: URL) {
        trashQueue.async { try? FileManager.default.removeItem(at: url) }
    }

    /// Closes the database. The store cannot be used after this. A close that throws leaves the
    /// store open and usable.
    public func close() throws {
        closed.withLock { $0 = true }
        do {
            try database.close()
        } catch {
            closed.withLock { $0 = false }
            throw error
        }
    }

    /// Whether ``close()`` has been called or writes are locked, so a late write can tell a
    /// store being left from a real failure.
    public var isClosed: Bool { closed.withLock { $0 } || writesLocked.withLock { $0 } }

    /// Refuses every later write, unless the store still holds work that exists only on this
    /// device, and says whether it locked them. One write transaction checks and locks, and writes
    /// run one at a time, so no write can land between the check and the lock.
    ///
    /// - Parameter unsendableFiles: Unsendable files the person agreed to lose. The store locks when they
    ///   are all it holds, and exactly these rows, so a recording held since the ask keeps the store.
    public func lockWritesUnlessUnsent(allowing unsendableFiles: UnsendableFiles? = nil) async throws -> Bool {
        try await database.write { [self] db in
            switch try UnsentWork.first(in: db) {
            case nil: break
            case .onlyUnsendableFiles(let found) where found == unsendableFiles: break
            default: return false
            }
            writesLocked.withLock { $0 = true }
            return true
        }
    }

    private func ensureWritable() throws {
        if writesLocked.withLock({ $0 }) { throw StoreError.writesLocked }
    }

    /// Runs `body` in one write transaction: every row it stores and every change it queues
    /// land together, or none do.
    @discardableResult
    public func write<Value: Sendable>(_ body: @escaping @Sendable (StoreWriter) throws -> Value) async throws
        -> Value
    {
        try await database.write { [self] db in
            try ensureWritable()
            return try body(StoreWriter(db: db, onCascadedRowsCut: onCascadedRowsCut))
        }
    }

    /// Runs `body` as ``write(_:)`` does, then deletes every file a row named before it and none
    /// names after it, whether the row was dropped or its file let go: audio named by recording
    /// file rows and scan images named by scan file rows. The files go only after the
    /// transaction commits, so a write that fails keeps every file its rows still point to.
    @discardableResult
    public func writeDroppingFiles<Value: Sendable>(_ body: @escaping @Sendable (StoreWriter) throws -> Value)
        async throws -> Value
    {
        let namedAudio =
            """
            SELECT file_name FROM recording_files WHERE file_name IS NOT NULL
            UNION SELECT peaks_file_name FROM recording_files WHERE peaks_file_name IS NOT NULL
            """
        let namedScans = "SELECT file_name FROM scan_files"
        let (value, droppedAudio, droppedScans) = try await write { writer in
            let audioBefore = try String.fetchSet(writer.db, sql: namedAudio)
            let scansBefore = try String.fetchSet(writer.db, sql: namedScans)
            let value = try body(writer)
            let audioAfter = try String.fetchSet(writer.db, sql: namedAudio)
            let scansAfter = try String.fetchSet(writer.db, sql: namedScans)
            return (value, audioBefore.subtracting(audioAfter), scansBefore.subtracting(scansAfter))
        }
        for name in droppedAudio {
            try? FileManager.default.removeItem(at: audioFolder.appending(path: name))
        }
        for name in droppedScans {
            try? FileManager.default.removeItem(at: scansFolder.appending(path: name))
        }
        return value
    }

    public func read<Value: Sendable>(_ body: @escaping @Sendable (Database) throws -> Value) async throws -> Value {
        try await database.read(body)
    }

    /// How many changes are waiting to be pushed.
    public func pendingChangeCount() async throws -> Int {
        try await database.read { db in try OutboxEntry.fetchCount(db) }
    }

    /// The first kind of work that exists only on this device, nil when a sign-out would lose none. Any
    /// answer but nil also keeps ``lockWritesUnlessUnsent()`` from locking.
    public func unsentWork() async throws -> UnsentWork? {
        try await database.read { db in try UnsentWork.first(in: db) }
    }

    /// The oldest pending changes, in the order they were first queued. `recordingLimit` is the plan's,
    /// nil without one. The room it leaves beside the server's recordings is read with the changes, so a
    /// write never comes between them: the upserts of the held recordings past it are left out, and held
    /// scans go. The upserts of the rows in `skipping` are left out too, but such a recording keeps its
    /// place in the room, so a newer one never passes an older one. Every
    /// upsert that names a recording left out in `recording_id` is left out with it, since the server
    /// would refuse it. A delete never is, so deleting a local-only row still reaches the server. Every
    /// change to a row in `holdingBack` is left out, such as a user tune edit waiting for its tune to
    /// go first.
    public func pendingChanges(
        limit: Int, recordingLimit: Int? = nil, skipping: Set<String> = [], holdingBack: Set<RowRef> = []
    ) async throws -> [OutboxEntry] {
        try await database.read { db in
            typealias Column = OutboxEntry.CodingKeys
            var request = OutboxEntry.order(Column.seq)
            for (table, refs) in Dictionary(grouping: holdingBack, by: \.table) {
                request = request.filter(!(Column.tableName == table.rawValue && refs.map(\.id).contains(Column.rowID)))
            }
            let leftOut = try HeldRows.read(db, recordingLimit: recordingLimit).waiting.union(skipping)
            if !leftOut.isEmpty {
                let upsert = Column.op == OutboxEntry.Operation.upsert.rawValue
                let recordingID = SQL("json_extract(\(Column.data), '$.recording_id')").sqlExpression
                request = request.filter(
                    !(SyncTable.fileTables.map(\.rawValue).contains(Column.tableName) && upsert
                        && leftOut.contains(Column.rowID)))
                request = request.filter(
                    !(SyncTable.recordingDependents.map(\.rawValue).contains(Column.tableName) && upsert
                        && leftOut.contains(recordingID)))
            }
            return try request.limit(limit).fetchAll(db)
        }
    }
    public func meta<Value: Decodable & Sendable>(_ key: MetaKey, as _: Value.Type = Value.self) async throws
        -> Value?
    {
        try await database.read { db in try Meta.value(db, key) }
    }

    public func setMeta(_ key: MetaKey, to value: some Encodable & Sendable) async throws {
        try await database.write { [self] db in
            try ensureWritable()
            try Meta.set(db, key, to: value)
        }
    }

    static func folder(for userID: String, in root: URL) throws -> URL {
        // Clerk IDs are letters, digits, and underscores; anything else could leave the root.
        guard !userID.isEmpty, userID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
        else { throw StoreError.invalidUserID(userID) }
        return root.appending(path: userID, directoryHint: .isDirectory)
    }

    static let databaseFileName = "crosstune.sqlite"

    private static func openDatabase(in folder: URL) throws -> DatabasePool {
        for name in ["audio", "scans"] {
            try FileManager.default.createDirectory(
                at: folder.appending(path: name, directoryHint: .isDirectory), withIntermediateDirectories: true)
        }
        return try DatabasePool(path: folder.appending(path: databaseFileName).path(percentEncoded: false))
    }
}

/// The one way to change synced rows, handed to ``CrosstuneStore/write(_:)``.
public struct StoreWriter {
    public let db: Database
    let onCascadedRowsCut: @Sendable (CascadedRowsCut) -> Void

    /// Stores a row and queues its upsert.
    ///
    /// `updated_at` becomes `time`, or one millisecond past the stored row's when that is not
    /// earlier. The stored row's `extra` is kept whatever the given row holds, since only a
    /// pull may change fields this build does not know.
    @discardableResult
    public func put<Record: SyncedRecord>(_ row: Record, at time: Timestamp = .now) throws -> Record {
        try put(row, at: time, isRevivalResend: false)
    }

    /// Stores a row and queues its upsert, marked as a revival's re-send when `isRevivalResend`
    /// is true. Call with true only to send a revived tune's rows again.
    @discardableResult
    func put<Record: SyncedRecord>(_ row: Record, at time: Timestamp, isRevivalResend: Bool) throws -> Record {
        let stored = try Record.fetchOne(db, key: row.id)
        var stamped = row
        stamped.updatedAt = time.stamped(after: stored?.updatedAt)
        if let stored { stamped.extra = stored.extra }
        try stamped.upsert(db)
        try Outbox.enqueue(
            db, table: Record.table, rowID: row.id, op: .upsert, updatedAt: stamped.updatedAt,
            data: stamped.changeData(), isRevivalResend: isRevivalResend)
        return stamped
    }

    /// Changes this device's file row for a recording and stamps it `time`. A recording with no
    /// file row here is left as it is. File rows are local, so nothing is queued.
    public func updateFile(
        _ id: String, at time: Timestamp = .now, _ change: (inout RecordingFile) throws -> Void
    ) throws {
        guard var file = try RecordingFile.fetchOne(db, key: id) else { return }
        try change(&file)
        file.updatedAt = time
        try file.update(db)
    }

    /// Changes this device's file row only while it is still handed off to the upload at
    /// `handoff.url`, and returns whether it changed. Call it when a background worker's result
    /// arrives, so a result for a hand-off the app has since replaced or taken back writes nothing.
    @discardableResult
    public func updateFile(
        _ id: String, whileHolding handoff: UploadHandoff, at time: Timestamp = .now,
        _ change: (inout RecordingFile) throws -> Void
    ) throws -> Bool {
        guard let file = try RecordingFile.fetchOne(db, key: id), file.handoff?.url == handoff.url else {
            return false
        }
        try updateFile(id, at: time, change)
        return true
    }

    /// Stores an event, such as a play, and queues its insert, stamped with its creation time.
    public func record(_ event: some EventRecord) throws {
        try event.upsert(db)
        try Outbox.enqueue(
            db, table: type(of: event).table, rowID: event.id, op: .upsert, updatedAt: event.createdAt,
            data: event.changeData())
    }

    /// Soft-deletes a row and queues its delete. A pending change for the row always becomes a
    /// delete at the tombstone's stamp, never a dropped entry: the server may still hold the row
    /// under another parent, where a parent's cascade never reaches it.
    ///
    /// - Parameter enqueueDelete: False for a dependent that a cascading parent's delete covers
    ///   on the server: such a row with no pending change queues nothing.
    /// - Returns: The stamp the tombstone carries, or nil when the row was not live.
    @discardableResult
    public func tombstone<Record: SyncedRecord>(
        _ type: Record.Type, id: String, at time: Timestamp = .now, enqueueDelete: Bool = true
    ) throws -> Timestamp? {
        guard var row = try Record.fetchOne(db, key: id), row.deletedAt == nil else { return nil }
        let stamp = time.stamped(after: row.updatedAt)
        row.updatedAt = stamp
        row.deletedAt = stamp
        try row.update(db)
        if try enqueueDelete || Outbox.hasEntry(db, table: Record.table, rowID: id) {
            try Outbox.enqueue(db, table: Record.table, rowID: id, op: .delete, updatedAt: stamp, data: nil)
        }
        return stamp
    }

    /// Names the dependents a delete tombstoned locally on the deleted row's queued change, so
    /// the server sends back any of them it still holds live: the local cascade guesses the
    /// server's, and another device's write can make that guess wrong. Call after the dependents
    /// are tombstoned, in the same write.
    ///
    /// - Throws: ``CascadeRootNotDeleted`` when the row has no queued change and is not
    ///   deleted locally.
    public func nameCascaded<Record: SyncedRecord>(_ cascaded: [RowRef], on _: Record.Type, id: String) throws {
        guard !cascaded.isEmpty else { return }
        let change: (op: OutboxEntry.Operation, updatedAt: Timestamp, data: JSONObject?, isRevivalResend: Bool)
        if let pending = try Outbox.entry(db, table: Record.table, rowID: id) {
            change = (pending.op, pending.updatedAt, pending.data, pending.isRevivalResend)
        } else {
            // A row already deleted and pushed has no queued change. A delete at its stored
            // stamp changes nothing on the server and still carries the refs.
            let row = try Record.fetchOne(db, key: id)
            guard let row, row.deletedAt != nil else {
                throw CascadeRootNotDeleted(table: Record.table, id: id, rowExists: row != nil)
            }
            change = (.delete, row.updatedAt, nil, false)
        }
        let cut = try Outbox.enqueue(
            db, table: Record.table, rowID: id, op: change.op, updatedAt: change.updatedAt, data: change.data,
            cascaded: cascaded, isRevivalResend: change.isRevivalResend)
        if let cut {
            // Only a committed cut is reported: a rolled-back write would report a change that
            // never landed, and its retry would report the same row again.
            let report = onCascadedRowsCut
            db.afterNextTransaction(onCommit: { _ in report(cut) })
        }
    }
    public func meta<Value: Decodable>(_ key: MetaKey, as _: Value.Type = Value.self) throws -> Value? {
        try Meta.value(db, key)
    }

    public func setMeta(_ key: MetaKey, to value: some Encodable) throws {
        try Meta.set(db, key, to: value)
    }
}
