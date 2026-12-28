import Foundation

/// Files that were dropped or picked, sorted to the page that takes them.
enum OpenedFiles: Equatable {
    case photos([URL])
    case textFile(URL)
    /// An Excel, CSV, or TSV file.
    case table(URL)
    /// Files that no page takes, with the reason to show.
    case refused(String)

    init(_ urls: [URL]) {
        let kinds = urls.map(Kind.init)
        if let unknown = zip(urls, kinds).first(where: { $1 == nil })?.0 {
            self = .refused(ImportCopy.unknownFileKind(fileExtension: Self.fileExtension(of: unknown)))
        } else if kinds.allSatisfy({ $0 == .photo }) {
            self = .photos(urls)
        } else if urls.count > 1 {
            self = .refused(ImportCopy.oneFileOnly)
        } else {
            self = kinds[0] == .text ? .textFile(urls[0]) : .table(urls[0])
        }
    }

    private enum Kind {
        case photo, text, table

        init?(_ url: URL) {
            switch OpenedFiles.fileExtension(of: url) {
            case "jpg", "jpeg", "png", "webp", "heic", "heif": self = .photo
            case "txt": self = .text
            case "xlsx", "csv", "tsv": self = .table
            default: return nil
            }
        }
    }

    /// The extension of the file's name in lowercase. Nil when it has none, or one that is not
    /// plain letters and digits, which a message could not name well.
    private static func fileExtension(of url: URL) -> String? {
        let fileExtension = url.pathExtension.lowercased()
        let isPlain = fileExtension.utf8.allSatisfy { (0x61...0x7A).contains($0) || (0x30...0x39).contains($0) }
        return fileExtension.isEmpty || !isPlain ? nil : fileExtension
    }
}
