import SwiftUI

/// One action a swipe reveals on a row: its word, glyph, and fill.
package struct SwipeAction: Identifiable {
    package let id: String
    package let title: String
    package let systemImage: String
    package let fill: Palette.Token
    /// Why the action is unavailable; nil when it can run.
    package let disabledReason: String?
    package let perform: @MainActor () -> Void

    package init(
        id: String, title: String, systemImage: String, fill: Palette.Token, disabledReason: String? = nil,
        perform: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.fill = fill
        self.disabledReason = disabledReason
        self.perform = perform
    }
}

/// A swipe action drawn as a full-height block: the glyph over the word, white on the
/// action's fill. Every block is the same width at every text size, so a word too wide for one
/// line wraps onto a second.
package struct SwipeBlock: View {
    package let action: SwipeAction
    @ScaledMetric(relativeTo: .body) private var glyphHeight: CGFloat = 24

    private let perform: @MainActor () -> Void

    /// A block for `action`. `perform` runs on a tap in place of the action's own, for a row
    /// that closes before it acts.
    package init(action: SwipeAction, perform: (@MainActor () -> Void)? = nil) {
        self.action = action
        self.perform = perform ?? action.perform
    }

    private var isOneWord: Bool { !action.title.contains(" ") }

    package var body: some View {
        Button(action: perform) {
            VStack(spacing: 4) {
                // One glyph height for every block, so the words of a row's blocks line up.
                Image(systemName: action.systemImage)
                    .font(.body.weight(.semibold))
                    .frame(height: glyphHeight)
                Text(action.title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    // Words wrap only at spaces, and a title too wide for its lines shrinks rather
                    // than breaking a word in the middle or being cut short.
                    .lineLimit(isOneWord ? 1 : 2)
                    .minimumScaleFactor(0.7)
                    .allowsTightening(true)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Palette.onStatusStrong)
            .padding(.horizontal, 4)
            .frame(width: SwipeSettle.blockWidth)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.labelOnly)
        // In a rectangle, not a bare color: a color background takes the rounded shape of a card
        // around the row, which would round each block and part it from its neighbors.
        .background(Palette.color(action.fill), in: .rect)
        .dimmedWhenDisabled(action.disabledReason != nil)
    }
}
