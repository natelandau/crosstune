import CrosstuneDesign
import SwiftUI

/// The filter chips over the sample list, on one line. A window too narrow for the last chip
/// cuts it at the trailing edge rather than widening the page.
struct SampleFilterChipBar: View {
    let filter: FilterStep
    /// Whether the chips have entered; they arrive in a stagger when it turns true.
    let isShown: Bool
    let reduceMotion: Bool

    @Environment(\.spacing) private var spacing

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: spacing.chipGap) {
                ForEach(WalkthroughSample.filterChips.enumerated(), id: \.element.label) { index, chip in
                    ChipLabel(
                        chip.label(at: filter), kind: .choice(isChosen: chip.isOn(at: filter)), isCompact: true
                    )
                    .fixedSize()
                    .modifier(
                        SampleRise(
                            order: index, distance: -Motion.entranceOffset, isShown: isShown,
                            reduceMotion: reduceMotion))
                }
            }
            .animation(Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion), value: filter)
        }
        .scrollDisabled(true)
        .scrollIndicators(.hidden)
        // Fades the cut edge, so a chip past it reads as more of the bar, not a clipped label.
        .mask {
            HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: spacing.sectionGap)
            }
        }
    }
}
