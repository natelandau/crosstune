import CoreGraphics
import CrosstuneCommands
import Foundation

/// A photo that the person chose, which is not prepared yet.
struct ChosenPhoto: Sendable {
    /// Names the photo in the message that says it could not be opened.
    let name: String
    let load: @Sendable () async throws -> PageImage

    /// A dropped file. It is opened at once, since the access to it can end while the person reads the
    /// question about AI.
    static func file(_ url: URL, access: ImportFile.Access = ImportFile.Access()) -> ChosenPhoto {
        let bytes = Task.detached {
            let isOpen = access.open(url)
            defer { if isOpen { access.close(url) } }
            return try Data(contentsOf: url, options: .mappedIfSafe)
        }
        return ChosenPhoto(name: url.lastPathComponent) { try PageImage.make(from: try await bytes.value) }
    }

    /// A page from the document camera.
    static func scanned(_ image: CGImage, place: Int) -> ChosenPhoto {
        ChosenPhoto(name: ScanImport.scannedPageName(place)) { try PageImage.make(from: image) }
    }
}

/// The limit that leaves out photos past the room for more.
enum PhotosLimit: Equatable {
    case freeReads(left: Int)
    case month(left: Int)
    /// The most photos that one import holds.
    case oneImport(Int)
}

/// How the person gives photos on the page of the photos.
public enum PhotoPicker: Hashable, Sendable {
    case camera, library
}
