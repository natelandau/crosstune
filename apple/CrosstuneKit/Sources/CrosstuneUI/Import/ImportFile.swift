import CrosstuneCommands
import Foundation
import UniformTypeIdentifiers

/// The kinds of file that can hold tunes, by the extension of the file's name.
enum ImportFileKind: String, CaseIterable {
    case xlsx, csv, tsv, txt

    init?(_ url: URL) { self.init(rawValue: url.pathExtension.lowercased()) }
}

/// Reads a file of tunes that the person dropped or picked. Photos have a limit of their own.
enum ImportFile {
    static let maximumBytes = 10_000_000

    /// What the file picker offers.
    static let contentTypes = ImportFileKind.allCases.compactMap { UTType(filenameExtension: $0.rawValue) }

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

    private static let zipStart: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
    /// How a PNG, a JPEG, and a PDF start.
    private static let startsOfOtherFiles: [[UInt8]] = [
        [0x89, 0x50, 0x4E, 0x47], [0xFF, 0xD8, 0xFF], [0x25, 0x50, 0x44, 0x46, 0x2D],
    ]
    private static let startsOfUTF16: [[UInt8]] = [[0xFF, 0xFE], [0xFE, 0xFF]]

    /// Gives the kind to read a file as, since its name can be wrong: a zip file is an Excel file under
    /// every name. Nil is a text of no known kind.
    ///
    /// - Throws: ``ReadError/unreadable`` when the name says that the file holds text and it does not.
    static func kind(of data: Data, at url: URL) throws(ReadError) -> ImportFileKind? {
        let named = ImportFileKind(url)
        if named == .xlsx || data.starts(with: zipStart) { return .xlsx }
        // Only a text in UTF-16 holds zeros.
        let canHoldZeros = startsOfUTF16.contains { data.starts(with: $0) }
        guard !startsOfOtherFiles.contains(where: { data.starts(with: $0) }), canHoldZeros || !data.contains(0)
        else { throw .unreadable }
        return named
    }

    /// Asks for a file that is outside the app's sandbox, as every file from the picker is.
    struct Access: Sendable {
        /// Gives false for a file that needs no access, which must then not be closed.
        var open: @Sendable (URL) -> Bool = { $0.startAccessingSecurityScopedResource() }
        var close: @Sendable (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }
    }

    /// Reads what the file holds with ``FoundData``, and tells the file apart from others.
    ///
    /// - Throws: ``ReadError``, or `CancellationError` once the task is cancelled.
    static func found(
        in bytes: Task<Data, any Error>, of url: URL, played: Set<String>, parser: ImportParser,
        readList: (String) async throws -> ListRead
    ) async throws -> (FoundData, ListIdentity) {
        do {
            return try await FoundData.inFile(
                try await bytes.value, at: url, played: played, parser: parser, readList: readList)
        } catch let error as CancellationError {
            throw error
        } catch {
            ImportLog.failure("A file could not be read", error)
            throw ReadError(error)
        }
    }

    /// Starts to read the file's bytes into memory at once, since the access to a dropped file can end
    /// while the person reads a question. Cancel the task when nothing needs the bytes any more.
    static func bytes(
        of url: URL, access: Access = Access(), readFile: @escaping @Sendable (URL) async throws -> Data
    ) -> Task<Data, any Error> {
        Task.detached {
            let isOpen = access.open(url)
            defer { if isOpen { access.close(url) } }
            return try await readFile(url)
        }
    }
}
