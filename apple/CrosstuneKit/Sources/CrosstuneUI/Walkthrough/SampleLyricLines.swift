import CrosstuneDesign
import SwiftUI

/// Lines of text, drawn as bars, standing in for a verse on the lyrics tile.
struct SampleLyricLines: View {
    /// Each line's share of the tile's width, uneven as a verse's lines are.
    private static let lineWidths: [CGFloat] = [0.9, 0.7, 0.82, 0.55, 0.76]
    private static let lineHeight: CGFloat = 4

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(alignment: .leading, spacing: spacing(7)) {
            ForEach(Self.lineWidths.enumerated(), id: \.offset) { _, width in
                Capsule()
                    .fill(Palette.borderStrong)
                    .frame(height: Self.lineHeight)
                    .scaleEffect(x: width, anchor: .leading)
            }
        }
        .padding(.horizontal, spacing(4))
    }
}
