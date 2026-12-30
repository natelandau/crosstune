import CoreGraphics

/// Decodes the photos of an import at full size, off the main actor and one at a time. It keeps only
/// the last one, since each takes tens of megabytes and rows near each other are of the same page.
actor PhotoDecoder {
    private var last: (id: PhotoPage.ID, photo: CGImage)?

    /// The widest a part is kept. No screen shows a row wider.
    private static let widestPart = 1200

    /// The whole photo. Nil when the caller no longer needs it.
    func photo(_ id: PhotoPage.ID, _ image: PageImage) -> CGImage? {
        if let last, last.id == id { return last.photo }
        guard !Task.isCancelled, let photo = image.decoded() else { return nil }
        last = (id, photo)
        return photo
    }

    /// A part of a photo, given as shares of its size, in memory of its own.
    func part(_ area: CGRect, of id: PhotoPage.ID, _ image: PageImage) -> CGImage? {
        guard !Task.isCancelled, let photo = photo(id, image) else { return nil }
        let (width, height) = (CGFloat(photo.width), CGFloat(photo.height))
        let pixels = CGRect(
            x: area.minX * width, y: area.minY * height, width: area.width * width, height: area.height * height
        ).integral
        guard let part = photo.cropping(to: pixels), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        let scale = min(1, CGFloat(Self.widestPart) / CGFloat(part.width))
        let size = CGSize(
            width: max(1, (CGFloat(part.width) * scale).rounded()),
            height: max(1, (CGFloat(part.height) * scale).rounded()))
        // A cropped image keeps the whole photo in memory.
        guard
            let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.draw(part, in: CGRect(origin: .zero, size: size))
        return context.makeImage()
    }
}
