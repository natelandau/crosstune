import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// Where a tune was read on a photo.
struct PhotoLine: Equatable, Sendable {
    /// The number of the page, from 1.
    let page: Int
    let position: PagePosition?

    /// Nil for a tune that came from no photo.
    init?(_ tune: FoundTune) {
        guard let page = tune.page else { return nil }
        self.page = page
        position = tune.position
    }
}

/// The line of a photo that a tune was read from, to compare it with the title. It shows nothing
/// where the photos are not in the environment, such as beside the whole page.
struct WrittenLine: View {
    let line: PhotoLine
    /// Whether the whole page shows when the place of the line is not known.
    var showsWholePage = false

    @Environment(PhotoPages.self) private var photos: PhotoPages?

    var body: some View {
        if let photos, photos.pages.indices.contains(line.page - 1),
            let image = photos.pages[line.page - 1].image
        {
            let id = photos.pages[line.page - 1].id
            if let area = line.position.flatMap(PageCrop.area) {
                PhotoPart(area: area, id: id, image: image, decoder: photos.decoder)
                    // A short line would else show far larger than a long one.
                    .frame(maxWidth: 480, maxHeight: 96, alignment: .leading)
                    .accessibilityLabel(ImportCopy.lineAsWritten)
            } else if showsWholePage {
                PhotoPart(
                    area: CGRect(x: 0, y: 0, width: 1, height: 1), id: id, image: image, decoder: photos.decoder
                )
                .frame(maxWidth: 480, alignment: .leading)
                .accessibilityLabel(ImportCopy.page(line.page))
            }
        }
    }
}

/// A part of a photo, which has its size from the start so nothing moves when it is there.
struct PhotoPart: View {
    let area: CGRect
    let id: PhotoPage.ID
    let image: PageImage
    let decoder: PhotoDecoder

    @State private var part: CGImage?

    private struct Request: Equatable {
        let area: CGRect
        let id: PhotoPage.ID
    }

    var body: some View {
        Rectangle()
            .fill(Palette.border)
            .aspectRatio(
                area.width * CGFloat(image.width) / max(area.height * CGFloat(image.height), 1), contentMode: .fit
            )
            .overlay {
                if let part {
                    Image(decorative: part, scale: 1)
                        .resizable()
                        .contentMask()
                }
            }
            .clipShape(.rect(cornerRadius: PageStyle.attributeRowRadius))
            .accessibilityElement()
            .accessibilityAddTraits(.isImage)
            .task(id: Request(area: area, id: id)) {
                part = nil
                let loaded = await decoder.part(area, of: id, image)
                if !Task.isCancelled { part = loaded }
            }
    }
}
