import CrosstuneDesign
import SwiftUI

/// The practice player's pitch: a drawn stepper's minus and plus around the semitones.
struct SamplePitchControl: View {
    let semitones: Int
    let reduceMotion: Bool

    @Environment(\.spacing) private var spacing

    var body: some View {
        SampleControlTitle(title: RecordingScreenText.pitch) {
            HStack(spacing: spacing(10)) {
                stepDisc("minus")
                // The widest value holds the readout's width, so the plus stays put as it changes.
                ZStack {
                    Text(WalkthroughCopy.semitonesRaised(by: SamplePractice.raisedSemitones)).hidden()
                    Text(WalkthroughCopy.semitonesRaised(by: semitones))
                        .contentTransition(.numericText(value: Double(semitones)))
                }
                .font(.platform(.subheadline))
                .monospacedDigit()
                stepDisc("plus")
            }
        }
        .modifier(SampleControlPanel())
        .animation(Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion), value: semitones)
    }

    private func stepDisc(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.platform(.footnote).weight(.semibold))
            .frame(width: WalkthroughLayout.stepperDiscSize, height: WalkthroughLayout.stepperDiscSize)
            .background(Palette.surface, in: .circle)
    }
}
