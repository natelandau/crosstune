import CrosstuneDesign
import CrosstuneVocabulary
import SwiftUI

/// The practice player's speed: its readout over a drawn slider whose thumb slides to the speed.
struct SampleSpeedControl: View {
    let percent: Int
    let reduceMotion: Bool

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(spacing: spacing(6)) {
            SampleControlTitle(title: RecordingScreenText.speed) {
                Text(RecordingScreenText.speedBadge(percent))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(percent)))
            }
            track
        }
        .modifier(SampleControlPanel())
        .animation(Motion.stateChange(phone: Motion.entrance, reduceMotion: reduceMotion), value: percent)
    }

    private var track: some View {
        let range = Vocabulary.Ranges.Recording.speedPercent
        let share = CGFloat(percent - range.lowerBound) / CGFloat(range.upperBound - range.lowerBound)
        let thumb = WalkthroughLayout.sliderThumbSize
        return GeometryReader { proxy in
            let travel = max(0, proxy.size.width - thumb)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Palette.borderStrong)
                    .frame(height: WalkthroughLayout.sliderTrackHeight)
                Capsule()
                    .fill(Palette.accentTrack)
                    .frame(width: thumb / 2 + share * travel, height: WalkthroughLayout.sliderTrackHeight)
                Circle()
                    .fill(Palette.surfaceRaised)
                    .elevation(.control)
                    .frame(width: thumb, height: thumb)
                    .offset(x: share * travel)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: thumb)
    }
}
