import Foundation
import GRDB
import Synchronization
import os

/// The store module's one log category, shared by every file in it.
let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "store")

/// One user's on-device catalog: the synced tables, the outbox of unsent changes, and `meta`.
///
/// Each user has a folder, `<root>/<user ID>/`, holding `crosstune.sqlite`, an `audio/` folder,
/// and a `scans/` folder, so two accounts on one device never share data and one clear removes
/// them together. ``clear(userID:root:consent:)`` removes every user's folder, and its keep rule
/// guards every other folder the sign-in sweep removes.
/// Screens read only this store. Every write goes through ``write(_:)``, which stores a row
/// and queues its change in one transaction.
public final class CrosstuneStore: Sendable {
    public enum StoreError: Error, Equatable {
        /// A user ID that is not safe as a folder name.
        case invalidUserID(String)
        /// A write after ``lockWrites()`` locked the store's writes.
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
    /// Where audio files and scan images no row names wait, so nothing is deleted on a guess.
    /// Scan images go in its `scans` folder. Export includes it.
    public var recoveredFolder: URL { Self.recoveredFolder(in: folder) }

    private static func recoveredFolder(in folder: URL) -> URL {
        folder.appending(path: "Recovered", directoryHint: .isDirectory)
    }

    /// The extension of a capture still being written, which launch recovery finds and finishes
    /// even when no row names it.
    public static let captureExtension = "aac"
    /// The extension of a finished capture, which recovery writes before the row names it.
    public static let finishedExtension = "m4a"

    /// The files each folder held when the store opened, the only ones ``recoverUnnamedFiles()``
    /// may move, since anything written after is still settling.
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

    /// A store that a newer build wrote. This build neither opens nor deletes it, and asks for an
    /// update instead.
    public struct WrittenByNewerBuild: Error, Equatable {
        /// The device catalog's format on disk, nil when the newer build changed the schema.
        public let format: Int?
    }

    /// Opens the user's store, creating it on first use.
    ///
    /// A store from a newer build, as after installing an older TestFlight build, throws
    /// ``WrittenByNewerBuild`` and stays as it is: it may hold recordings the server lacks. One
    /// from an older build is migrated in place, as ``Schema`` describes.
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
        dropConfirmedClear(of: folder)
        let database = try openDatabase(in: folder)
        do {
            if userID == deviceStoreID {
                try DeviceCatalog.migrate(database, with: migrator)
            } else {
                if try database.read(migrator.hasBeenSuperseded) { throw WrittenByNewerBuild(format: nil) }
                try migrator.migrate(database)
            }
        } catch {
            try? database.close()
            throw error
        }
        return CrosstuneStore(
            userID: userID, folder: folder, database: database, onCascadedRowsCut: onCascadedRowsCut)
    }

    /// Moves every audio file no recording file row names, and every scan image no scan file row
    /// names, into ``recoveredFolder``, as a crash leaves between a file and its row landing or
    /// going. A waveform cache file no row names is deleted, since it can be rebuilt. A file that
    /// cannot move is logged and left, and the rest still move. Call once launch recovery has run.
    ///
    /// Only files already there when the store opened are candidates, so an import, download,
    /// scan, or recording written since, whose row lands after its file, is never touched. A capture
    /// is left for recovery, and so is the finished file of a row still capturing, which
    /// recovery records.
    public func recoverUnnamedFiles() async {
        let audioAtOpen = audioAtOpen
        let scansAtOpen = scansAtOpen
        let audioFolder = audioFolder
        let scansFolder = scansFolder
        let recoveredFolder = recoveredFolder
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
                if file.pathExtension == "peaks" {
                    do {
                        try FileManager.default.removeItem(at: file)
                    } catch {
                        logger.error(
                            "A waveform file \(name, privacy: .private) could not be deleted: \(error, privacy: .private)"
                        )
                    }
                } else {
                    Self.moveToRecovered(file, into: recoveredFolder)
                }
            }
            for name in scansAtOpen where !namedScans.contains(name) {
                Self.moveToRecovered(
                    scansFolder.appending(path: name),
                    into: recoveredFolder.appending(path: "scans", directoryHint: .isDirectory))
            }
        }
    }

    /// Moves `file` into `recovered` under a name no file there has, so a recovered file is never
    /// overwritten. A failure is logged with the file name, and the file stays where it is.
    private static func moveToRecovered(_ file: URL, into recovered: URL) {
        do {
            try moveWithoutOverwriting(file, into: recovered)
        } catch {
            logger.error(
                "The unnamed file \(file.lastPathComponent, privacy: .private) could not move to the recovered folder: \(error, privacy: .private)"
            )
        }
    }

    /// Moves `file` into `folder`, made if missing, under a name no file there has.
    private static func moveWithoutOverwriting(_ file: URL, into folder: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var destination = folder.appending(path: file.lastPathComponent)
        if manager.fileExists(atPath: destination.path(percentEncoded: false)) {
            destination = folder.appending(path: "\(UUID().uuidString)-\(file.lastPathComponent)")
        }
        try manager.moveItem(at: file, to: destination)
    }

    /// Keeps a file in or out of device backups. A file the server holds stays out, where a
    /// backup would only duplicate it.
    public static func setExcludedFromBackup(_ url: URL, _ excluded: Bool) throws {
        var values = URLResourceValues()
        values.isExcludedFromBackup = excluded
        var url = url
        try url.setResourceValues(values)
    }

    /// Clears a user's folder: their database, every audio file, and every scan file. Every path
    /// that removes a user's local data calls this, so nothing the server lacks goes without the
    /// person's consent. Close their open store first. A cleared folder is gone from its path on
    /// return; its contents are removed in the background.
    ///
    /// - Parameter consent: ``ClearConsent/keepWorkServerLacks`` keeps the whole folder while it
    ///   holds work the server lacks. ``ClearConsent/personConfirmed`` clears it regardless, and
    ///   records that in the folder first, so a clear that does not finish ends at the next
    ///   cleanup.
    /// - Throws: ``StoreError/invalidUserID(_:)`` for a user ID that is not a folder name, and the
    ///   file system's error when the folder cannot be moved aside.
    @discardableResult
    public static func clear(userID: String, root: URL = defaultRoot, consent: ClearConsent) throws -> ClearOutcome {
        try clear(folder(for: userID, in: root), isDevice: userID == deviceStoreID, consent: consent)
    }

    /// Clears `folder` unless `consent` keeps it. The one rule every clear obeys, including the
    /// sweep's for a folder whose name is no user ID, so a change reaches both.
    private static func clear(_ folder: URL, isDevice: Bool, consent: ClearConsent) throws -> ClearOutcome {
        switch consent {
        case .personConfirmed:
            try recordConfirmedClear(of: folder)
        case .keepWorkServerLacks:
            if !isConfirmedClear(folder), holdsWorkServerLacks(in: folder, isDevice: isDevice, countsEdits: true) {
                return .kept
            }
        }
        try discard(folder)
        return .cleared
    }

    /// The file in a user's folder that records the person confirmed its clear. It moves aside
    /// with the folder, so a removed folder leaves no record behind.
    static let confirmedClearFileName = ".clear-confirmed"

    /// Records in `folder` that the person confirmed its clear, before the folder moves aside, so
    /// a clear that a quit or a failed rename stops still finishes later without the keep check.
    private static func recordConfirmedClear(of folder: URL) throws {
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
        try Data().write(to: folder.appending(path: confirmedClearFileName))
    }

    private static func isConfirmedClear(_ folder: URL) -> Bool {
        let record = folder.appending(path: confirmedClearFileName)
        return FileManager.default.fileExists(atPath: record.path(percentEncoded: false))
    }

    /// Drops a confirmation an unfinished clear left, since a store opening makes its folder live
    /// again and a later clear must keep work the server lacks. A failure is logged: the open still
    /// goes ahead.
    private static func dropConfirmedClear(of folder: URL) {
        do {
            try FileManager.default.removeItem(at: folder.appending(path: confirmedClearFileName))
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            logger.error(
                "The confirmed clear of \(folder.lastPathComponent, privacy: .private) could not be dropped: \(error, privacy: .private)"
            )
        }
    }

    /// Clears the device catalog once its copy into an account settled, first moving its recovered
    /// files into that account's recovered folder, since they are the only copy of their audio and
    /// no copy carries them. A catalog whose copy has not settled stays, and so does one whose
    /// recovered files did not all move.
    ///
    /// - Throws: The file system's error when a recovered file could not move, and the clear's.
    public static func clearSettledDeviceCatalog(root: URL = defaultRoot) throws -> ClearOutcome {
        let state = try DeviceCatalog.copyState(root: root)
        guard state.isSettled, let accountUserID = state.boundUser else { return .kept }
        let catalogRecovered = recoveredFolder(in: try folder(for: deviceStoreID, in: root))
        let accountRecovered = recoveredFolder(in: try folder(for: accountUserID, in: root))
        for file in try recoveredFiles(in: catalogRecovered) {
            let isScan = file.relativePath.hasPrefix("scans/")
            try moveWithoutOverwriting(
                file.url,
                into: isScan ? accountRecovered.appending(path: "scans", directoryHint: .isDirectory) : accountRecovered
            )
        }
        return try clear(userID: deviceStoreID, root: root, consent: .keepWorkServerLacks)
    }

    /// Whether a user's folder holds work the server lacks: a recording or scan it never received,
    /// or an edit still waiting to send. The device catalog never syncs, so it holds such work
    /// until a copy into an account settles. A deleted account's folder holds only work the server
    /// lacks, since the server keeps none of it. Reads the database without opening it as a store.
    /// A folder that cannot be read, or that a newer build wrote, answers true, since it may hold
    /// anything.
    public static func holdsWorkServerLacks(userID: String, root: URL = defaultRoot) -> Bool {
        guard let folder = try? folder(for: userID, in: root) else { return true }
        return holdsWorkServerLacks(in: folder, isDevice: userID == deviceStoreID, countsEdits: true)
    }

    /// Whether a user's folder holds a file the server lacks: a recording or scan it never
    /// received and not deleted here, or a recovered file. Unlike
    /// ``holdsWorkServerLacks(userID:root:)``, edits waiting to send do not count, a delete among
    /// them, so call it to decide whether a kept folder has anything to review. A
    /// deleted account's folder, one that cannot be read, or one a newer build wrote answers true.
    public static func holdsFilesServerLacks(userID: String, root: URL = defaultRoot) -> Bool {
        guard let folder = try? folder(for: userID, in: root) else { return true }
        return holdsWorkServerLacks(in: folder, isDevice: userID == deviceStoreID, countsEdits: false)
    }

    /// Whether a user's folder holds a file the server lacks, as
    /// ``holdsFilesServerLacks(userID:root:)`` answers, and when the server said their account was
    /// deleted, as ``accountDeletedAt(userID:root:)`` answers, reading both through one connection
    /// to the database. Call it to list kept folders, which needs both of each.
    public static func filesServerLacksAndDeletedMark(
        userID: String, root: URL = defaultRoot
    ) -> (holdsFiles: Bool, deletedAt: Result<Timestamp?, any Error>) {
        guard let folder = try? folder(for: userID, in: root) else {
            return (true, .failure(StoreError.invalidUserID(userID)))
        }
        var deletedAt: Result<Timestamp?, any Error>?
        let holdsFiles = holdsWorkServerLacks(in: folder, isDevice: userID == deviceStoreID, countsEdits: false) { db in
            deletedAt = Result {
                try db.tableExists("meta") ? Meta.value(db, .accountDeletedAt, as: Timestamp.self) : nil
            }
        }
        // The read never ran, as when there is no database or it could not open: read the mark
        // alone, so its answer or its error is the one `accountDeletedAt` gives.
        return (holdsFiles, deletedAt ?? Result { try accountDeletedAt(userID: userID, root: root) })
    }

    /// - Parameter alongside: Runs first inside the database's read, so a caller reads more of the
    ///   folder through the same connection. Not called when the folder has no database or the
    ///   read fails to start.
    private static func holdsWorkServerLacks(
        in folder: URL, isDevice: Bool, countsEdits: Bool, alongside: (Database) -> Void = { _ in }
    ) -> Bool {
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return false }
        // First, so a device catalog's copy decides before its recovered files do.
        if databaseHoldsWorkServerLacks(in: folder, isDevice: isDevice, countsEdits: countsEdits, alongside: alongside)
        {
            return true
        }
        // A recovered file is the only copy of its audio, and no row names it. A settled device
        // catalog moves them into its account before it goes.
        do {
            return try !recoveredFiles(in: recoveredFolder(in: folder)).isEmpty
        } catch {
            let path = recoveredFolder(in: folder).path(percentEncoded: false)
            logger.error(
                "A folder was kept because \(path, privacy: .private) could not be read: \(error, privacy: .private)"
            )
            return true
        }
    }

    private static func databaseHoldsWorkServerLacks(
        in folder: URL, isDevice: Bool, countsEdits: Bool, alongside: (Database) -> Void
    ) -> Bool {
        let file = folder.appending(path: databaseFileName)
        // A crash between making the folder and its database leaves no rows, but maybe files.
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
            return ["audio", "scans"].contains { !fileNames(in: folder.appending(path: $0)).isEmpty }
        }
        do {
            let database = try readOnlyQueue(path: file.path(percentEncoded: false))
            defer { try? database.close() }
            return try database.read { db in
                alongside(db)
                // A newer build may keep work in a way this build cannot read.
                if try Schema.migrator.hasBeenSuperseded(db) { return true }
                if isDevice {
                    return try DeviceCatalog.hasNewerFormat(db) || !DeviceCatalog.copyState(in: db).isSettled
                }
                let unsent = try countsEdits ? UnsentWork.exists(in: db) : UnsentWork.reviewableFileExists(in: db)
                return try Meta.text(db, .accountDeletedAt) != nil || unsent
                    || !rowlessCaptureIDs(in: folder.appending(path: "audio"), db: db).isEmpty
            }
        } catch {
            logger.error("A folder was kept because its work could not be read: \(error, privacy: .private)")
            return true
        }
    }

    /// Records in a user's closed folder that the server deleted their account, so the folder waits
    /// for the account-deleted screen and no clear the person did not confirm removes it. Does
    /// nothing when the folder has no database. Write through ``setMeta(_:to:)`` instead while the
    /// store is open.
    ///
    /// - Returns: Whether the mark was written, or why the store could not hold it yet.
    /// - Throws: ``StoreError/invalidUserID(_:)`` for a user ID that is not a folder name, and the
    ///   database's error when the mark cannot be written.
    @discardableResult
    public static func markAccountDeleted(
        userID: String, root: URL = defaultRoot, at time: Timestamp = .now
    ) throws -> DeletedMarkWrite {
        guard let path = try databasePath(userID: userID, root: root) else { return .noDatabase }
        // Another connection, such as a store closing, may still hold the file for a moment.
        let database = try DatabaseQueue(path: path, configuration: waitingConfiguration(readonly: false))
        defer { try? database.close() }
        return try database.write { db in
            guard try db.tableExists("meta") else { return .noMetaTable }
            try Meta.set(db, .accountDeletedAt, to: time)
            return .written
        }
    }

    /// What ``markAccountDeleted(userID:root:at:)`` did. The two misses mean a store not yet
    /// created, which a later attempt, once the store has opened, can mark.
    public enum DeletedMarkWrite: Equatable, Sendable {
        case written
        /// The folder has no database file yet.
        case noDatabase
        /// The database has no meta table yet.
        case noMetaTable
    }

    /// When the server said a user's account was deleted, nil when it has not or the folder has no
    /// database. Reads the database without opening it as a store.
    ///
    /// - Throws: ``StoreError/invalidUserID(_:)`` for a user ID that is not a folder name, and the
    ///   database's error when it cannot be read.
    public static func accountDeletedAt(userID: String, root: URL = defaultRoot) throws -> Timestamp? {
        guard let path = try databasePath(userID: userID, root: root) else { return nil }
        let database = try readOnlyQueue(path: path)
        defer { try? database.close() }
        return try database.read { db in
            guard try db.tableExists("meta") else { return nil }
            return try Meta.value(db, .accountDeletedAt, as: Timestamp.self)
        }
    }

    /// The users whose account folder is under `root`, sorted, leaving out the device catalog and
    /// any folder being deleted. Call it to find what a sign-out or a deleted account kept. A
    /// missing root holds none.
    ///
    /// - Throws: The file system's error when `root` exists but cannot be listed, so no caller
    ///   takes a failed listing for a device with no accounts.
    public static func accountUserIDs(root: URL = defaultRoot) throws -> [String] {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
        return names.filter { name in name != deviceStoreID && (try? folder(for: name, in: root)) != nil }.sorted()
    }

    /// A read-only connection to a folder's database that waits out a lock another connection holds
    /// for a moment, such as a deleted mark landing or the last connection closing, rather than
    /// failing the read.
    static func readOnlyQueue(path: String) throws -> DatabaseQueue {
        try DatabaseQueue(path: path, configuration: waitingConfiguration(readonly: true))
    }

    /// A connection to a folder's database, apart from its store, that waits out another
    /// connection's lock for a moment rather than failing.
    private static func waitingConfiguration(readonly: Bool) -> Configuration {
        var configuration = Configuration()
        configuration.readonly = readonly
        configuration.busyMode = .timeout(5)
        return configuration
    }

    /// The path of a user's database, nil when there is none, so a read or mark never creates one.
    private static func databasePath(userID: String, root: URL) throws -> String? {
        let path = try folder(for: userID, in: root).appending(path: databaseFileName).path(percentEncoded: false)
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    /// Clears every user's folder except those `inUse` lists, such as one a failed sign-out left
    /// behind, keeping each that holds work the server lacks for its account's next sign-in, without
    /// blocking the main actor with each folder's database. The device catalog always stays: only a
    /// settled copy or the person's choice clears it. `inUse` is read again before each folder
    /// goes, so a store that started opening meanwhile keeps its folder. It returns nil once the
    /// cleanup no longer applies, which stops it.
    ///
    /// - Parameter clearStarted: Gets each folder's name and its clear, in the same main-actor turn
    ///   as the `inUse` read, so an open that starts after that read can wait for the clear.
    /// - Returns: The users whose folders were cleared.
    @MainActor
    @discardableResult
    public static func deleteOthers(
        root: URL = defaultRoot, inUse: @MainActor () -> Set<String>?,
        clearStarted: @MainActor (_ name: String, _ clear: Task<Void, Never>) -> Void = { _, _ in }
    ) async throws -> [String] {
        guard let before = inUse() else { return [] }
        var cleared: [String] = []
        for folder in try otherFolders(keeping: before, root: root) {
            guard let now = inUse() else { break }
            guard !(try folderNames(of: now, in: root)).contains(folder.lastPathComponent) else { continue }
            let clear = Task { try await clearOtherOffMainActor(folder) }
            clearStarted(folder.lastPathComponent, Task { _ = await clear.result })
            if let userID = try await clear.value { cleared.append(userID) }
        }
        return cleared
    }

    /// The folders under `root` other than those of `userIDs` and the device catalog, trash
    /// included.
    private static func otherFolders(keeping userIDs: Set<String>, root: URL) throws -> [URL] {
        let keep = try folderNames(of: userIDs, in: root)
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.filter { !keep.contains($0.lastPathComponent) }
    }

    @concurrent
    private static func clearOtherOffMainActor(_ folder: URL) async throws -> String? {
        try clearOther(folder)
    }

    /// Clears one folder ``otherFolders(keeping:root:)`` listed, keeping it while it holds work the
    /// server lacks. Trash goes directly.
    ///
    /// - Returns: The folder's name when it was cleared, nil for trash or a kept folder.
    private static func clearOther(_ folder: URL) throws -> String? {
        let name = folder.lastPathComponent
        if name.hasPrefix(trashPrefix) {
            removeInBackground(folder)
            return nil
        }
        // `otherFolders` never lists the device catalog.
        return try clear(folder, isDevice: false, consent: .keepWorkServerLacks) == .cleared ? name : nil
    }

    private static func folderNames(of userIDs: Set<String>, in root: URL) throws -> Set<String> {
        Set(try userIDs.union([deviceStoreID]).map { try folder(for: $0, in: root).lastPathComponent })
    }

    /// Removes every folder a quit left half deleted, and every folder whose clear the person
    /// confirmed but that a quit or a failed rename left in place, the device catalog included.
    /// Call at launch, before any store opens: a store that opens drops its folder's confirmation.
    public static func finishInterruptedClears(root: URL = defaultRoot) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for folder in folders {
            if folder.lastPathComponent.hasPrefix(trashPrefix) {
                removeInBackground(folder)
            } else if isConfirmedClear(folder) {
                do {
                    try discard(folder)
                } catch {
                    logger.error(
                        "A confirmed clear of \(folder.lastPathComponent, privacy: .private) did not finish: \(error, privacy: .private)"
                    )
                }
            }
        }
    }

    /// The name prefix of a folder being deleted. No user ID can start with it, so
    /// ``deleteOthers(root:inUse:clearStarted:)`` also removes one a quit left half deleted.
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

    /// Refuses every later write, so a check of the folder that follows holds until it is cleared
    /// or kept. Writes run one at a time, so none can land between the lock and a later check.
    public func lockWrites() async throws {
        try await database.write { [self] _ in writesLocked.withLock { $0 = true } }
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
            try Self.pendingEntries(
                db, limit: limit, recordingLimit: recordingLimit, skipping: skipping, holdingBack: holdingBack)
        }
    }

    /// The next batch to push, chosen as ``pendingChanges(limit:recordingLimit:skipping:holdingBack:)``
    /// chooses it, each upsert with the `server_seq` its row holds in the same read.
    public func pushBatch(
        limit: Int, recordingLimit: Int? = nil, skipping: Set<String> = [], holdingBack: Set<RowRef> = []
    ) async throws -> [PendingChange] {
        try await database.read { db in
            try Self.pendingEntries(
                db, limit: limit, recordingLimit: recordingLimit, skipping: skipping, holdingBack: holdingBack
            ).map { entry in
                guard entry.op == .upsert else { return PendingChange(entry: entry, baseServerSeq: nil) }
                // An event row has no `server_seq` until its push result lands.
                let serverSeq = try Int64.fetchOne(
                    db, sql: "SELECT server_seq FROM \(entry.tableName.rawValue) WHERE id = ?",
                    arguments: [entry.rowID])
                return PendingChange(entry: entry, baseServerSeq: serverSeq ?? 0)
            }
        }
    }

    private static func pendingEntries(
        _ db: Database, limit: Int, recordingLimit: Int?, skipping: Set<String>, holdingBack: Set<RowRef>
    ) throws -> [OutboxEntry] {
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
    ///
    /// - Parameter changed: The ``SyncedRecord/pushedOnlyWhenChanged`` fields that the person gave a
    ///   value in this write, by wire name. The push also holds the ones that waited already.
    @discardableResult
    public func put<Record: SyncedRecord>(
        _ row: Record, changed: Set<String> = [], at time: Timestamp = .now
    ) throws -> Record {
        try put(row, changed: changed, at: time, isRevivalResend: false)
    }

    /// Stores a row and queues its upsert, marked as a revival's re-send when `isRevivalResend`
    /// is true. Call with true only to send a revived tune's rows again.
    @discardableResult
    func put<Record: SyncedRecord>(
        _ row: Record, changed: Set<String> = [], at time: Timestamp, isRevivalResend: Bool
    ) throws -> Record {
        let stored = try Record.fetchOne(db, key: row.id)
        var stamped = row
        stamped.updatedAt = time.stamped(after: stored?.updatedAt)
        if let stored { stamped.extra = stored.extra }
        try stamped.upsert(db)
        let waiting = try waitingChanges(of: Record.self, id: row.id)
        try Outbox.enqueue(
            db, table: Record.table, rowID: row.id, op: .upsert, updatedAt: stamped.updatedAt,
            data: stamped.changeData(changed: changed.union(waiting)), isRevivalResend: isRevivalResend)
        return stamped
    }

    /// The ``SyncedRecord/pushedOnlyWhenChanged`` fields that the row's queued change holds, by wire
    /// name: the ones the person changed since the last push.
    public func waitingChanges<Record: SyncedRecord>(of _: Record.Type, id: String) throws -> Set<String> {
        guard !Record.pushedOnlyWhenChanged.isEmpty,
            let data = try Outbox.entry(db, table: Record.table, rowID: id)?.data
        else { return [] }
        return Record.pushedOnlyWhenChanged.intersection(data.keys)
    }

    /// Takes ``SyncedRecord/pushedOnlyWhenChanged`` fields out of the row's queued change, so the
    /// server keeps its own values. Call when the person takes back what they changed. The row and
    /// the change's time stay.
    public func leaveOutOfPush<Record: SyncedRecord>(_ fields: Set<String>, of _: Record.Type, id: String) throws {
        let left = Record.pushedOnlyWhenChanged.intersection(fields)
        guard !left.isEmpty, var entry = try Outbox.entry(db, table: Record.table, rowID: id),
            entry.data != nil
        else { return }
        for field in left { entry.data?[field] = nil }
        try entry.update(db)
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
