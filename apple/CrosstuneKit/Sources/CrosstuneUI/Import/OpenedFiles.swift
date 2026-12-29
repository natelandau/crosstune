import Foundation

/// Files that were dropped or picked, sorted to the page that takes them.
enum OpenedFiles: Equatable {
    case photos([URL])
    /// A file of an ``ImportFileKind``.
    case file(URL)
    /// Files of which one is of a kind that no page takes, with its extension when that can be shown.
    case unknownKind(fileExtension: String?)
    /// Files that are not all photos, where only one at a time can be read.
    case tooMany

    init(_ urls: [URL]) {
        let kinds = urls.map(Kind.init)
        if let unknown = zip(urls, kinds).first(where: { $1 == nil })?.0 {
            self = .unknownKind(fileExtension: Self.fileExtension(of: unknown))
        } else if kinds.allSatisfy({ $0 == .photo }) {
            self = .photos(urls)
        } else if urls.count > 1 {
            self = .tooMany
        } else {
            self = .file(urls[0])
        }
    }

    private enum Kind {
        case photo, file

        init?(_ url: URL) {
            switch OpenedFiles.fileExtension(of: url) {
            case "jpg", "jpeg", "png", "webp", "heic", "heif": self = .photo
            case _ where ImportFileKind(url) != nil: self = .file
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
