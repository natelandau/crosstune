import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// One thing that was dropped on the import.
enum DroppedItem: Transferable {
    /// A file, or a link to a page on the web.
    case url(URL)
    /// An image that another app gives without a file of its own, such as Photos.
    case image(ChosenPhoto)

    static var transferRepresentation: some TransferRepresentation {
        // The file comes first, so its name decides what it is. An image file gives both.
        ProxyRepresentation(importing: { (url: URL) in DroppedItem.url(url) })
        FileRepresentation(importedContentType: .image) { received in
            // The system deletes this file as soon as the import of the item ends. Mapped bytes stay
            // readable after that, and many large photos do not fill the memory.
            let bytes = try Data(contentsOf: received.file, options: .mappedIfSafe)
            return .image(
                ChosenPhoto(name: received.file.lastPathComponent) { try PageImage.make(from: bytes) })
        }
    }

    /// Whether the import can open it. A link dragged from a browser has no file to open.
    var isOpenable: Bool {
        switch self {
        case .url(let url): url.isFileURL
        case .image: true
        }
    }

    /// The photo to add. It starts to open a file at once, as ``ChosenPhoto/file(_:access:)`` does.
    func photo() -> ChosenPhoto {
        switch self {
        case .url(let url): .file(url)
        case .image(let photo): photo
        }
    }
}
