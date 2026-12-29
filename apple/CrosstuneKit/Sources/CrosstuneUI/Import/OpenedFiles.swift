import Foundation

/// Files that were dropped or picked, sorted to the page that takes them.
enum OpenedFiles {
    case photos([DroppedItem])
    /// A file of an ``ImportFileKind``.
    case file(URL)
    /// Files of which one is of a kind that no page takes, with its extension when that can be shown.
    case unknownKind(fileExtension: String?)
    /// Files that are not all photos, where only one at a time can be read.
    case tooMany

    init(_ items: [DroppedItem]) {
        var files: [URL] = []
        for case .url(let url) in items {
            switch Self.fileExtension(of: url) {
            case "jpg", "jpeg", "png", "webp", "heic", "heif": continue
            case _ where ImportFileKind(url) != nil: files.append(url)
            case let unknown:
                self = .unknownKind(fileExtension: unknown)
                return
            }
        }
        if let file = files.first {
            self = items.count > 1 ? .tooMany : .file(file)
        } else {
            self = .photos(items)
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
