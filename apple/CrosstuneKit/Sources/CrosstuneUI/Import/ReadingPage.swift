import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// Shows how far a long read has come. Back or Cancel stops it.
struct ReadingPage: View {
    let model: ImportModel

    var body: some View {
        switch model.readingKind {
        case .links: links
        case .photos: PhotoReadingPage(model: model)
        case .playlist: PlaylistReadingPage(model: model)
        case .text:
            SourceReadProgress(label: ImportCopy.readingYourList, showsLabel: true)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var links: some View {
        ImportForm {
            if let progress = model.linkProgress {
                ReviewSection {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(ImportCopy.lookingUpLinks)
                            .font(PageStyle.body.weight(.semibold))
                            .foregroundStyle(.textPrimary)
                            .accessibilityAddTraits(.isHeader)
                        CountedProgressView(
                            text: ImportCopy.linksLookedUp(progress.done, of: progress.total),
                            progress: CountedProgress(done: progress.done, total: progress.total))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
                }
            }
        }
    }
}
