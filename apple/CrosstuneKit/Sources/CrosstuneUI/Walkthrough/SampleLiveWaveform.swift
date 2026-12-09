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

    @State private var width: CGFloat = 0

    var body: some View {
        WaveformView(
            size: .live(levels: levels, scrolls: true), levels: nil, position: .zero, duration: .zero,
            played: Palette.record, unplayed: Palette.record
        )
        .frame(height: WalkthroughLayout.liveWaveformHeight)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
    }

    /// The levels recorded so far that fit across the width, newest last.
    private var levels: [Float] {
        var bars = WaveformBars(mode: .scrolling)
        let capacity = WaveformBars.count(forWidth: width)
        for level in SampleNewRecording.liveLevels(after: recorded, interval: Motion.liveLevelInterval) {
            bars.push(level, capacity: capacity)
        }
        return bars.levels
    }
}
