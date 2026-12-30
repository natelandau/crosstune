import CrosstuneCommands
import CrosstuneDesign
import Observation
import SwiftUI

/// Which page the panel beside the review shows, and the line that it marks.
@MainActor
@Observable
final class PhotoPanelPlace {
    /// The number of the page, from 1.
    var page = 1
    private(set) var line: PhotoLine?

    /// Marks the line of a tune that the person works on, on its page.
    func show(_ tune: FoundTune) {
        guard let line = PhotoLine(tune) else { return }
        self.line = line
        page = line.page
    }
}

/// The whole page of a photo beside the tunes that were read from it, in a window with the room.
struct PhotoPanel: View {
    let photos: PhotoPages
    @Bindable var place: PhotoPanelPlace

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 12) {
            if photos.pages.indices.contains(place.page - 1), let image = photos.pages[place.page - 1].image {
                PhotoPart(
                    area: CGRect(x: 0, y: 0, width: 1, height: 1), id: photos.pages[place.page - 1].id, image: image,
                    decoder: photos.decoder
                )
                .accessibilityLabel(ImportCopy.page(place.page))
                .overlay { mark }
            }
            if photos.pages.count > 1 {
                HStack(spacing: 8) {
                    StepArrowButton(
                        label: ImportCopy.previousPage, systemImage: "chevron.backward", isEnabled: place.page > 1
                    ) {
                        place.page -= 1
                    }
                    Text(ImportCopy.page(place.page, of: photos.pages.count))
                        .font(PageStyle.secondary)
                        .foregroundStyle(.textSecondary)
                        .monospacedDigit()
                    StepArrowButton(
                        label: ImportCopy.nextPage, systemImage: "chevron.forward",
                        isEnabled: place.page < photos.pages.count
                    ) {
                        place.page += 1
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
    }

    /// The line of the tune that the person works on.
    @ViewBuilder private var mark: some View {
        if let line = place.line, line.page == place.page, let area = line.position.flatMap(PageCrop.lineOnPage) {
            GeometryReader { page in
                Rectangle()
                    .fill(Palette.tintSubtle(scheme))
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .frame(width: area.width * page.size.width, height: area.height * page.size.height)
                    .offset(x: area.minX * page.size.width, y: area.minY * page.size.height)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

extension ImportModel {
    /// Whether the tunes of the review were read from photos.
    var reviewsPhotos: Bool { review?.rows.contains { $0.tune.page != nil } == true }

    /// How many photos the tunes of the review are on.
    var reviewedPageCount: Int { Set(review?.rows.compactMap(\.tune.page) ?? []).count }

    /// The tune whose line the panel marks first.
    var firstTuneToCheck: FoundTune? {
        (review?.rows.first(where: \.tune.hardToRead) ?? review?.rows.first)?.tune
    }
}
