import CrosstuneDesign
import SwiftUI

/// `Repeating B part` in the loop's color above the transport, with a button that stops the loop
/// so the whole recording plays.
struct RepeatingLine: View {
    let name: String
    /// The loop's color slot.
    let color: Int
    let onStop: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 4) {
            Text(PracticeText.repeating(name))
                .font(.platform(.subheadline).weight(.semibold))
                .foregroundStyle(Palette.loop(color, scheme: colorScheme))
                // At an accessibility text size the name wraps rather than truncates, since a
                // single line there holds only a few letters of it.
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .multilineTextAlignment(.center)
                .truncationMode(.tail)
                .contentMask()
            Button(PlayerToolText.stopRepeating, systemImage: "xmark", action: onStop)
                .labelStyle(.iconOnly)
                .buttonStyle(.icon)
                .controlSize(.small)
                .help(PlayerToolText.stopRepeating)
        }
        .frame(maxWidth: .infinity)
    }
}
