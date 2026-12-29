import CoreGraphics
import CrosstuneCommands
import Foundation
import ImageIO

/// One photo of a list, ready to send and to show. All of it stays in memory, so nothing is left
/// behind once the import lets it go.
struct PageImage: Sendable {
    /// Upright, within the size that AI reads, and with none of the photo's metadata.
    let jpeg: Data
    let width: Int
    let height: Int
    /// A small copy for the page of the photos.
    let preview: CGImage

    private static let previewEdge = 720

    private init(_ prepared: PreparedScan) throws {
        guard let preview = Self.decode(prepared.jpeg, longestEdge: Self.previewEdge) else {
            throw PreparedScan.Error.undecodable
        }
        jpeg = prepared.jpeg
        width = prepared.width
        height = prepared.height
        self.preview = preview
    }

    /// Prepares the photo of a file. It takes a moment, so call it off the main actor.
    ///
    /// - Throws: ``PreparedScan/Error`` when the data holds no image, or only the first part of a JPEG.
    static func make(from data: Data) throws -> PageImage {
        // The system would draw the missing part gray, and reading it would use one of the person's reads.
        guard !data.isJPEGWithNoEnd else { throw PreparedScan.Error.undecodable }
        return try PageImage(PreparedScan.make(from: data, within: .aiRead))
    }

    /// Prepares a page of the document camera, off the main actor as ``make(from:)-(Data)``.
    static func make(from image: CGImage) throws -> PageImage {
        try PageImage(PreparedScan.make(from: image, within: .aiRead))
    }

    /// The whole photo at its full size.
    func decoded() -> CGImage? { Self.decode(jpeg, longestEdge: max(width, height)) }

    private static func decode(_ jpeg: Data, longestEdge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: longestEdge,
            // Decodes here, not when the image is first drawn on the main actor.
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

extension Data {
    /// Whether the data starts as a JPEG and stops before the marker that ends its image.
    fileprivate var isJPEGWithNoEnd: Bool {
        guard starts(with: [0xFF, 0xD8]) else { return false }
        // The segments before the image can hold a small copy of it, with an end of its own.
        var segment = startIndex + 2
        while segment + 3 < endIndex {
            guard self[segment] == 0xFF else { return false }
            switch self[segment + 1] {
            case 0xFF: segment += 1
            case 0xDA: return range(of: Data([0xFF, 0xD9]), in: segment..<endIndex) == nil
            default: segment += 2 + Int(self[segment + 2]) << 8 + Int(self[segment + 3])
            }
        }
        return true
    }
}
