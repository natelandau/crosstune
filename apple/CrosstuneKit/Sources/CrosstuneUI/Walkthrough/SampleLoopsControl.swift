import CrosstuneDesign
import SwiftUI

/// The practice player's loops: whether a loop repeats, over a chip for each loop. The
/// repeated loop's chip fills once `isLooping`.
struct SampleLoopsControl: View {
    let isLooping: Bool
    let reduceMotion: Bool

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(alignment: .leading, spacing: spacing(8)) {
            SampleControlTitle(title: PracticeText.loops) {
                Text(PracticeText.loopOn)
                    .foregroundStyle(isLooping ? Palette.accent : Palette.textTertiary)
            }
            // Side by side while both fit, stacked at the larger text sizes.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: spacing.chipGap) { chips }
                VStack(alignment: .leading, spacing: spacing.chipGap) { chips }
            }
        }
        .modifier(SampleControlPanel())
        .animation(Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion), value: isLooping)
    }

    private var chips: some View {
        ForEach(SamplePractice.loops, id: \.name) { loop in
            ChipLabel(
                loop.chipLabel, kind: .choice(isChosen: isLooping && loop == SamplePractice.repeatedLoop),
                isCompact: true
            )
            .contentMask()
            .fixedSize()
        }
    }
}
