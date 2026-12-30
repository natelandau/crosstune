import CrosstuneDesign
import SwiftUI

/// Puts the photo that the tunes came from beside their review where there is room. Elsewhere the
/// rows show the lines to check themselves.
///
/// The review keeps its place in the view tree, so a field in use keeps its focus and its text.
struct PhotoBesideReview<Review: View>: View {
    private let model: ImportModel
    private let review: Review

    @State private var place = PhotoPanelPlace()
    @State private var width: CGFloat = 0
    #if os(iOS)
        @Environment(\.windowIsRegular) private var windowIsRegular
        @Environment(\.dynamicTypeSize) private var typeSize
    #endif

    init(model: ImportModel, @ViewBuilder review: () -> Review) {
        self.model = model
        self.review = review()
    }

    var body: some View {
        let showsPhoto = hasRoom && model.reviewsPhotos
        HStack(spacing: 0) {
            if showsPhoto {
                PhotoPanel(photos: model.photos, place: place)
                    .frame(width: ReviewLayout.photoWidth)
                    .padding(.leading, margin)
                    .padding(.vertical, 8)
            }
            review
                .environment(showsPhoto ? nil : model.photos)
                .environment(showsPhoto ? place : nil)
        }
        #if os(iOS)
            .background(Palette.groupedBackground)
        #endif
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .onChange(of: model.review?.id, initial: true) {
            if let tune = model.firstTuneToCheck { place.show(tune) }
        }
    }

    private var hasRoom: Bool {
        #if os(iOS)
            // The largest text needs the whole width.
            guard windowIsRegular, !typeSize.isAccessibilitySize else { return false }
        #endif
        return ReviewLayout.placesPhotoBeside(width: width)
    }

    private var margin: CGFloat {
        #if os(macOS)
            MacStyle.sheetMargin
        #else
            PageStyle.pageMargin
        #endif
    }
}
