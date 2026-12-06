#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// The recorder's live waveform, drawn from the app's waveform bars: new levels enter at the
    /// right edge and scroll left.
    struct SampleLiveWaveform: View {
        /// How long the recorder has run, in whole level intervals. Whole intervals only, so the
        /// waveform redraws once per new level rather than on every frame of the timer around it.
        let recorded: Duration

        /// `elapsed` seconds, rounded down to the last whole level interval.
        static func wholeIntervals(of elapsed: TimeInterval) -> Duration {
            Motion.liveLevelInterval * Int(max(0, elapsed) / Motion.liveLevelInterval.seconds)
        }

        var body: some View {
            Canvas { [recorded] context, size in
                var bars = WaveformBars(mode: .scrolling)
                let capacity = WaveformBars.count(forWidth: size.width)
                for level in SampleNewRecording.liveLevels(after: recorded, interval: Motion.liveLevelInterval) {
                    bars.push(level, capacity: capacity)
                }
                context.fill(bars.path(width: size.width, height: size.height), with: .color(Palette.record))
            }
            .frame(height: WalkthroughLayout.liveWaveformHeight)
            .frame(maxWidth: .infinity)
        }
    }
#endif
