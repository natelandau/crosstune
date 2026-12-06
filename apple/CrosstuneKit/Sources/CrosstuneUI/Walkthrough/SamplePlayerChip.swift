import CrosstuneDesign
import SwiftUI

/// A player on the recording: their initials in a disc of the tint, as the account button
/// draws them, beside their name as a chip.
struct SamplePlayerChip: View {
    let player: SamplePlayer

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.spacing) private var spacing

    var body: some View {
        HStack(spacing: spacing(4)) {
            Text(player.initials)
                .contentMask()
                .font(.platform(.caption2).weight(.bold))
                .foregroundStyle(Palette.onTint(colorScheme))
                .frame(width: WalkthroughLayout.playerDiscSize, height: WalkthroughLayout.playerDiscSize)
                .background(Palette.tint(colorScheme), in: .circle)
                // The disc does not grow, so its letters stop at the size it fits, as the account
                // button's do.
                .dynamicTypeSize(...DynamicTypeSize.large)
            ChipLabel(player.name, kind: .token, isCompact: true)
                .contentMask()
                .fixedSize()
        }
    }
}
