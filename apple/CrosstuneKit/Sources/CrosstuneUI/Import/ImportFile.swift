import CrosstuneCommands
import Foundation
import UniformTypeIdentifiers

/// Reads a file of tunes that the person dropped or picked. Photos have a limit of their own.
enum ImportFile {
    static let maximumBytes = 10_000_000

    /// What the file picker offers.
    static let contentTypes = ["xlsx", "csv", "tsv", "txt"].compactMap { UTType(filenameExtension: $0) }

    /// Why a file was refused. No case holds anything from the file.
    enum ReadError: LocalizedError, Equatable {
        /// The file itself is over ``ImportFile/maximumBytes``.
        case tooLarge
        /// A text file holds more than its reader takes.
        case tooMuchText
        /// An Excel file holds more than its reader takes.
        case tooMuchInWorkbook
        case passwordProtected
        /// The file is damaged, is no longer there, or is not the kind that its name says.
        case unreadable
        case noTunes

        var errorDescription: String? {
            switch self {
            case .tooLarge: ImportCopy.fileTooLarge(maximumBytes: ImportFile.maximumBytes)
            case .tooMuchText: ImportCopy.textFileTooLarge
            case .tooMuchInWorkbook: ImportCopy.workbookTooLarge
            case .passwordProtected: ImportCopy.fileLocked
            case .unreadable: ImportCopy.fileNotReadable
            case .noTunes: ImportCopy.noTunesInFile
            }
        }

        /// Says why a file could not be read, whatever reader found it.
        init(_ error: any Error) {
            self =
                switch error {
                case let error as ReadError: error
                case ImportTextError.tooLarge: .tooMuchText
                case WorkbookError.tooLarge: .tooMuchInWorkbook
                case WorkbookError.passwordProtected: .passwordProtected
                default: .unreadable
                }
        }
    }

    /// Gives the file's bytes. Throws ``ReadError/tooLarge`` before it reads a file over the limit.
    static func read(_ url: URL) throws -> Data {
        // A file with no size to ask for is checked once it is read.
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maximumBytes {
            throw ReadError.tooLarge
        }
        let data = try Data(contentsOf: url)
        guard data.count <= maximumBytes else { throw ReadError.tooLarge }
        return data
    }

    /// Reads what the file holds with ``FoundData``.
    ///
    /// - Throws: ``ReadError``, or `CancellationError` once the task is cancelled.
    static func found(
        in url: URL, played: Set<String>, readFile: (URL) async throws -> Data,
        readList: (String) async throws -> ListRead
    ) async throws -> FoundData {
        // A file from the picker is outside the app's sandbox until access is asked for.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try await readFile(url)
            try Task.checkCancellation()
            return try await FoundData.inFile(data, at: url, played: played, readList: readList)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw ReadError(error)
        }
    }
}
