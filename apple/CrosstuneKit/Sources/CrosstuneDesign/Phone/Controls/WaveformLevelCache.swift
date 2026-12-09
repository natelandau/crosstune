import Foundation

/// A waveform's levels, kept for one set of peaks and one bar layout, so a playback or scroll
/// frame redraws the bars without rebuilding them from every point of the recording.
@MainActor
package final class WaveformLevelCache {
    private enum Layout: Equatable {
        case whole(barCount: Int)
        case detail(pointsPerSecond: Double, bars: Range<Int>)
    }

    private var peaks: ShownPeaks?
    private var layout: Layout?
    private var levels: [Float]?

    package init() {}

    /// `peaks` as the levels a `scrubber` or `strip` draws across `width`.
    package func levels(_ peaks: ShownPeaks?, width: CGFloat) -> [Float]? {
        let now = Layout.whole(barCount: WaveformView.barCount(forWidth: width))
        if now != layout || peaks != self.peaks {
            self.peaks = peaks
            layout = now
            levels = peaks?.wholeLevels(barCount: WaveformView.barCount(forWidth: width))
        }
        return levels
    }

    /// The levels of a `detail` at `startMs` and `pointsPerSecond` across `width`, from bar
    /// `firstBar` of the recording. The levels cover the bars in view and as many again on each
    /// side, so a scroll rebuilds them only once it leaves that window, and a zoom builds no more
    /// than the view needs.
    package func detail(
        _ peaks: ShownPeaks?, startMs: Double, pointsPerSecond: Double, width: CGFloat
    ) -> (firstBar: Int, levels: [Float]?) {
        let inView = WaveformView.detailBarsInView(startMs: startMs, pointsPerSecond: pointsPerSecond, width: width)
        if case .detail(pointsPerSecond, let bars) = layout, peaks == self.peaks,
            bars.lowerBound <= inView.lowerBound, bars.upperBound >= inView.upperBound
        {
            return (bars.lowerBound, levels)
        }
        let bars = max(0, inView.lowerBound - inView.count)..<(inView.upperBound + inView.count)
        self.peaks = peaks
        layout = .detail(pointsPerSecond: pointsPerSecond, bars: bars)
        levels = peaks?.detailLevels(pointsPerSecond: pointsPerSecond, bars: bars)
        return (bars.lowerBound, levels)
    }
}
