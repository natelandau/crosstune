import CrosstuneDesign
import SwiftUI

/// The chosen photos in their order, each over its page number, with a button that lets it go before
/// AI reads it.
struct PhotoPagesGrid: View {
    let model: ImportModel

    @ScaledMetric private var narrowestPhoto: CGFloat = 120
    /// The page whose button a screen reader is on.
    @AccessibilityFocusState private var focusedPage: PhotoPage.ID?

    private var pages: [PhotoPage] { model.photos.pages }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: narrowestPhoto), spacing: 12)], spacing: 16) {
            ForEach(pages.enumerated(), id: \.element.id) { index, page in
                VStack(spacing: 4) {
                    PhotoPreview(page: page)
                        .aspectRatio(3 / 4, contentMode: .fit)
                    Text(ImportCopy.page(index + 1))
                        .font(PageStyle.secondary)
                        .foregroundStyle(.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .overlay(alignment: .topTrailing) {
                    if page.canBeRemoved {
                        Button(ImportCopy.removePage(index + 1), systemImage: "xmark") { remove(page.id) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.icon(.circled))
                            // The photo under it can have any color.
                            .background(Palette.surface, in: .circle)
                            .accessibilityFocused($focusedPage, equals: page.id)
                    }
                }
            }
        }
    }

    /// The photos can have changed since the button was drawn, so only the ID says which one it is.
    private func remove(_ id: PhotoPage.ID) {
        let next = model.photos.removablePage(nextTo: id)
        guard model.removePhoto(id) else { return }
        // The button that was pressed is gone only after this update.
        Task { focusedPage = next }
    }
}

/// A small copy of one photo, in the room that it is given.
struct PhotoPreview: View {
    let page: PhotoPage

    var body: some View {
        Rectangle()
            .fill(Palette.border)
            .overlay {
                if let image = page.image {
                    Image(decorative: image.preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .contentMask()
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .clipShape(.rect(cornerRadius: PageStyle.attributeRowRadius))
    }
}
