import Foundation

/// Reads a file of tunes that the person dropped or picked. Photos have a limit of their own.
enum ImportFile {
    static let maximumBytes = 10_000_000

    enum ReadError: LocalizedError, Equatable {
        case tooLarge

        var errorDescription: String? { ImportCopy.fileTooLarge(maximumBytes: ImportFile.maximumBytes) }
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
}
