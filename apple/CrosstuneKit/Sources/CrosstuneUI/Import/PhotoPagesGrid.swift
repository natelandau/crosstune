import CrosstuneDesign
import SwiftUI

/// The chosen photos in their order, each over its page number.
struct PhotoPagesGrid: View {
    let pages: [PhotoPage]

    @ScaledMetric private var narrowestPhoto: CGFloat = 120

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
            }
        }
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
