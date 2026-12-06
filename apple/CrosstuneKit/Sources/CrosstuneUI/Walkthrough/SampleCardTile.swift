import CrosstuneDesign
import SwiftUI

/// A tile on the walkthrough's tune card: a drawing of what the tune keeps over its name and a
/// line saying what it holds.
struct SampleCardTile<Drawing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let drawing: Drawing

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(alignment: .leading, spacing: spacing.rowLineGap) {
            drawing
                .frame(height: WalkthroughLayout.tileDrawingHeight)
                .padding(.bottom, spacing(8))
            Text(title)
                .font(.platform(.footnote).weight(.semibold))
                .lineLimit(1)
            Text(detail)
                .font(.platform(.caption))
                .foregroundStyle(.textSecondary)
                .lineLimit(1)
        }
        .modifier(SampleControlPanel())
    }
}
