#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The saved row's small waveform: every level once, spread across the row in the unplayed
    /// waveform's color.
    struct SampleSavedWaveform: View {
        var body: some View {
            Canvas { context, size in
                let bars = BarPath.spread(
                    levels: SampleNewRecording.levels, in: size, maxWidth: WalkthroughLayout.savedWaveformBarWidth,
                    gain: WaveformBars.gain)
                context.fill(bars, with: .color(Palette.textTertiary))
            }
            .frame(height: WalkthroughLayout.savedWaveformHeight)
        }
    }
#endif
