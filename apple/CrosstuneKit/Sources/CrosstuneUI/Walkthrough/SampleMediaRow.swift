import CrosstuneDesign
import SwiftUI

/// A sample link or recording drawn from a tune page's media row parts: the play glyph in the
/// accent, the title over its second line, and the length. The walkthrough has no store records,
/// so it cannot use `MediaRow`. A filled glyph marks the musician's own recording.
struct SampleMediaRow: View {
    let title: String
    let detail: String
    let length: String
    var isFilled = false

    @Environment(\.spacing) private var spacing

    var body: some View {
        HStack(spacing: spacing(10)) {
            RowGlyphImage(systemName: RowGlyph.play)
                .symbolVariant(isFilled ? .fill : .none)
                .foregroundStyle(Palette.accent)
                .environment(\.rowGlyphBase, PageStyle.mediaRowGlyphSize)
            VStack(alignment: .leading, spacing: spacing.rowLineGap) {
                Text(title)
                    .contentMask()
                    .font(.platform(.subheadline).weight(.semibold))
                    .lineLimit(1)
                Text(detail)
                    .font(.platform(.footnote))
                    .foregroundStyle(.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(length)
                .font(.platform(.footnote))
                .monospacedDigit()
                .foregroundStyle(.textSecondary)
                .fixedSize()
        }
    }
}
