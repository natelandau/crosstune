import Foundation
import GRDB

/// Who allowed a clear of a user's folder, and so what it may remove.
public enum ClearConsent: Sendable {
    /// No one asked the person: the folder is kept whole while it holds work the server lacks.
    case keepWorkServerLacks
    /// The person confirmed the removal on a screen that listed what only this device holds.
    case personConfirmed
}

/// What ``CrosstuneStore/clear(userID:root:consent:)`` did with a user's folder.
public enum ClearOutcome: Sendable {
    case cleared
    /// Left whole for the account's next sign-in, because it holds work the server lacks.
    case kept
}

/// A recording, scan, recovered file, or item shared into the app a screen can name to the person
/// before anything removes it.
public struct LocalOnlyItem: Hashable, Sendable, Identifiable {
    public enum Kind: Sendable {
        case recording, scan
        /// A file moved aside because no row names it. Its title is the file name.
        case recoveredFile
        /// Something shared into the app from another app and not yet added. Its title is the
        /// shared file's name, or the link.
        case sharedItem
    }

    public let kind: Kind
    public let id: String
    /// The recording's own name, or its tune's title. Empty when it has neither.
    public let title: String
    /// Nil for a scan, and for a recording whose length is not known yet.
    public let durationMs: Int64?
    public let addedAt: Timestamp

    public init(kind: Kind, id: String, title: String, durationMs: Int64?, addedAt: Timestamp) {
        self.kind = kind
        self.id = id
        self.title = title
        self.durationMs = durationMs
        self.addedAt = addedAt
    }
}

extension CrosstuneStore {
    /// The recordings and scans whose file the server does not hold: not uploaded yet, held by the
    /// plan's limit, or refused. Call it to show what a kept folder holds, since these exist only on
    /// this device. A row deleted here is not listed.
    public func listWorkServerLacks() async throws -> [LocalOnlyItem] {
        let (audioFolder, recovered) = (audioFolder, LocalOnlyItem.recovered(recoveredFiles()))
        return try await read { db in
            let files = try UnsentWork.filesServerLacks(in: db)
            return try LocalOnlyItem.recordings(files.recordingIDs, in: db)
                + LocalOnlyItem.rowlessCaptures(in: audioFolder, db: db) + LocalOnlyItem.scans(files.scanIDs, in: db)
                + recovered
        }
    }

    /// Every live recording and scan whose file is on this device, uploaded or not. Call it to show
    /// what clearing a deleted account's folder removes, since the server no longer holds any of it.
    public func listAudioOnDevice() async throws -> [LocalOnlyItem] {
        let (audioFolder, scansFolder) = (audioFolder, scansFolder)
        let recovered = LocalOnlyItem.recovered(recoveredFiles())
        return try await read { db in
            let named = try RecordingFile.filter(RecordingFile.CodingKeys.fileName != nil).fetchAll(db)
            let recordingIDs = named.filter { $0.fileName.map { isOnDisk($0, in: audioFolder) } ?? false }.map(\.id)
            let scanIDs = try ScanFile.fetchAll(db).filter { isOnDisk($0.fileName, in: scansFolder) }.map(\.scanID)
            return try LocalOnlyItem.recordings(Set(recordingIDs), in: db)
                + LocalOnlyItem.rowlessCaptures(in: audioFolder, db: db) + LocalOnlyItem.scans(Set(scanIDs), in: db)
                + recovered
        }
    }

    /// The recording IDs of the capture files in `audioFolder` that no row names, as when a crash
    /// came before a capture's first row landed. Only the file holds that audio. A capture is named
    /// by its recording ID alone, so a file such as an AAC import, named otherwise, is never one.
    public static func rowlessCaptureIDs(in audioFolder: URL, db: Database) throws -> Set<String> {
        let suffix = ".\(captureExtension)"
        let captures = fileNames(in: audioFolder).filter {
            $0.hasSuffix(suffix) && UUID(uuidString: String($0.dropLast(suffix.count))) != nil
        }
        guard !captures.isEmpty else { return [] }
        let named = try String.fetchSet(
            db,
            sql:
                "SELECT file_name FROM recording_files WHERE file_name IS NOT NULL UNION SELECT id || ? FROM recording_files",
            arguments: [suffix])
        return Set(captures.subtracting(named).map { String($0.dropLast(suffix.count)) })
    }
}

private func isOnDisk(_ fileName: String, in folder: URL) -> Bool {
    FileManager.default.fileExists(atPath: folder.appending(path: fileName).path(percentEncoded: false))
}

extension LocalOnlyItem {
    /// The live recordings among `ids`, oldest first, and each file with no recording row, as a
    /// capture a crash cut short leaves.
    fileprivate static func recordings(_ ids: Set<String>, in db: Database) throws -> [LocalOnlyItem] {
        guard !ids.isEmpty else { return [] }
        let rows = Dictionary(uniqueKeysWithValues: try Recording.fetchAll(db, keys: ids).map { ($0.id, $0) })
        let files = Dictionary(uniqueKeysWithValues: try RecordingFile.fetchAll(db, keys: ids).map { ($0.id, $0) })
        let tuneTitles = try titles(ofTunes: Set(rows.values.compactMap(\.tuneID)), in: db)
        let items = ids.compactMap { id -> LocalOnlyItem? in
            let file = files[id]
            guard let row = rows[id] else {
                guard let file else { return nil }
                return LocalOnlyItem(
                    kind: .recording, id: id, title: "", durationMs: file.localDurationMs, addedAt: file.updatedAt)
            }
            guard row.deletedAt == nil else { return nil }
            let label = row.label.flatMap { $0.isEmpty ? nil : $0 }
            return LocalOnlyItem(
                kind: .recording, id: id, title: label ?? row.tuneID.flatMap { tuneTitles[$0] } ?? "",
                durationMs: file?.localDurationMs ?? row.durationMs, addedAt: row.addedAt)
        }
        return items.sorted(by: isAddedBefore)
    }

    /// One untitled recording per capture file no row names, dated when the file last changed.
    fileprivate static func rowlessCaptures(in audioFolder: URL, db: Database) throws -> [LocalOnlyItem] {
        try CrosstuneStore.rowlessCaptureIDs(in: audioFolder, db: db).map { id in
            let file = audioFolder.appending(path: "\(id).\(CrosstuneStore.captureExtension)")
            let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            return LocalOnlyItem(
                kind: .recording, id: id, title: "", durationMs: nil, addedAt: Timestamp(changed ?? .distantPast))
        }
        .sorted(by: isAddedBefore)
    }

    /// One item per recovered file, titled by its file name, since no row names it.
    fileprivate static func recovered(_ files: [RecoveredFile]) -> [LocalOnlyItem] {
        files.map {
            LocalOnlyItem(
                kind: .recoveredFile, id: $0.relativePath, title: $0.fileName, durationMs: nil,
                addedAt: Timestamp($0.modifiedAt))
        }
    }

    /// The live scans among `ids`, oldest first, each named by its tune.
    fileprivate static func scans(_ ids: Set<String>, in db: Database) throws -> [LocalOnlyItem] {
        guard !ids.isEmpty else { return [] }
        let live = try String.fetchSet(db, sql: ScanRecord.liveIDsSQL).intersection(ids)
        let scans = try ScanRecord.fetchAll(db, keys: live)
        let tuneTitles = try titles(ofTunes: Set(scans.map(\.tuneID)), in: db)
        return scans.map { scan in
            LocalOnlyItem(
                kind: .scan, id: scan.id, title: tuneTitles[scan.tuneID] ?? "", durationMs: nil,
                addedAt: scan.createdAt)
        }
        .sorted(by: isAddedBefore)
    }

    private static func titles(ofTunes ids: Set<String>, in db: Database) throws -> [String: String] {
        guard !ids.isEmpty else { return [:] }
        return Dictionary(uniqueKeysWithValues: try Tune.fetchAll(db, keys: ids).map { ($0.id, $0.title) })
    }

    private static func isAddedBefore(_ first: LocalOnlyItem, _ second: LocalOnlyItem) -> Bool {
        (first.addedAt, first.id) < (second.addedAt, second.id)
    }
}
