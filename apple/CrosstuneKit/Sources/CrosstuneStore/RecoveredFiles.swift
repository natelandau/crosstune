import Foundation

/// A file the store moved aside because no row names it, kept so no recording is lost on a guess.
public struct RecoveredFile: Hashable, Sendable, Identifiable {
    /// The path under the recovered folder: the file name, or `scans/` and the name for a scan image.
    public let relativePath: String
    public let url: URL
    public let modifiedAt: Date

    public var id: String { relativePath }
    public var fileName: String { url.lastPathComponent }
}

extension CrosstuneStore {
    /// The audio files and scan images kept in ``recoveredFolder``, oldest first. Call it to show
    /// what a sweep set aside, since no row names these files. A folder that cannot be read is
    /// logged and lists nothing.
    public func recoveredFiles() -> [RecoveredFile] {
        do {
            return try Self.recoveredFiles(in: recoveredFolder)
        } catch {
            logger.error(
                "The recovered files in \(self.recoveredFolder.path(percentEncoded: false), privacy: .private) could not be listed: \(error, privacy: .private)"
            )
            return []
        }
    }

    /// The same list for a `Recovered` folder, for callers that hold only its path. A missing
    /// folder holds nothing.
    ///
    /// - Throws: The file system's error when a folder that exists cannot be read, so a caller
    ///   that decides whether to keep or remove it never takes an unreadable folder for an empty one.
    public static func recoveredFiles(in recoveredFolder: URL) throws -> [RecoveredFile] {
        try recoveredFiles(in: recoveredFolder) { url in try url.resourceValues(forKeys: resourceKeys) }
    }

    /// - Parameter readDetails: Reads a file's type and date. A file whose details cannot be read
    ///   is still listed, dated as the oldest, since it may be the only copy of a recording.
    static func recoveredFiles(
        in recoveredFolder: URL, readDetails: (URL) throws -> URLResourceValues
    ) throws -> [RecoveredFile] {
        let audio = try regularFiles(in: recoveredFolder, prefix: "", readDetails: readDetails)
        let scansFolder = recoveredFolder.appending(path: "scans", directoryHint: .isDirectory)
        let scans = try regularFiles(in: scansFolder, prefix: "scans/", readDetails: readDetails)
        return (audio + scans).sorted { ($0.modifiedAt, $0.relativePath) < ($1.modifiedAt, $1.relativePath) }
    }

    private static let resourceKeys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey]

    private static func regularFiles(
        in folder: URL, prefix: String, readDetails: (URL) throws -> URLResourceValues
    ) throws -> [RecoveredFile] {
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return [] }
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(resourceKeys))
        return urls.compactMap { url in
            let details: URLResourceValues?
            do {
                details = try readDetails(url)
            } catch {
                logger.error(
                    "A recovered file's details could not be read, so it is listed undated: \(error, privacy: .private)"
                )
                details = nil
            }
            guard !isFolder(url, details: details) else { return nil }
            return RecoveredFile(
                relativePath: prefix + url.lastPathComponent, url: url,
                modifiedAt: details?.contentModificationDate ?? .distantPast)
        }
    }

    /// Whether `url` is a folder, such as `scans` inside the recovered folder, which is not a file
    /// of its own. Asks the file system again when its details could not be read.
    private static func isFolder(_ url: URL, details: URLResourceValues?) -> Bool {
        if let isDirectory = details?.isDirectory { return isDirectory }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory)
            && isDirectory.boolValue
    }
}
