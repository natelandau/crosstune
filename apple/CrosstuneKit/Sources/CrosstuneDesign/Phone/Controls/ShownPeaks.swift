import Foundation

/// The waveform of a recording's trimmed range, which a ``WaveformView`` draws its bars from.
package struct ShownPeaks: Equatable, Sendable {
    /// The points shown, a window into one buffer that every slice of these shares, so slicing
    /// on each frame copies nothing.
    package let values: ArraySlice<UInt8>
    package let pointsPerSecond: Int
    /// The loudest point in the whole peaks file, which the bars scale to, so a trim does not
    /// change how loud the rest looks.
    package let loudest: UInt8

    package init(values: ArraySlice<UInt8>, pointsPerSecond: Int, loudest: UInt8) {
        self.values = values
        self.pointsPerSecond = pointsPerSecond
        self.loudest = loudest
    }

    /// The points from `fromMs` to `toMs` into these, offsets floored to point indices, scaled
    /// to the same loudest point.
    package func sliced(fromMs: Int64, toMs: Int64) -> ShownPeaks {
        let start = values.startIndex + offset(fromMs)
        let end = values.startIndex + offset(toMs)
        return ShownPeaks(
            values: start < end ? values[start..<end] : [], pointsPerSecond: pointsPerSecond, loudest: loudest)
    }

    private func offset(_ ms: Int64) -> Int {
        min(max(Int(ms) * pointsPerSecond / 1000, 0), values.count)
    }

    /// The loudest value in each of `count` equal runs of points, as a share of ``loudest``.
    package func bars(_ count: Int) -> [CGFloat] {
        let total = values.count
        guard count > 0, total > 0, loudest > 0 else { return [] }
        return (0..<count).map { bar in level(from: bar * total / count, to: (bar + 1) * total / count) }
    }

    /// The loudest of points `start` to `end`, at least one point and none past the last, as a
    /// share of ``loudest``.
    private func level(from start: Int, to end: Int) -> CGFloat {
        let base = values.startIndex
        let peak = values[(base + start)..<(base + min(values.count, max(start + 1, end)))].max() ?? 0
        return CGFloat(peak) / CGFloat(loudest)
    }
}

extension ShownPeaks {
    /// These peaks as `barCount` levels across the whole recording, for a `scrubber` or `strip`.
    /// Nil when there is no level to draw: no points, or a silent file.
    package func wholeLevels(barCount: Int) -> [Float]? {
        guard !values.isEmpty, loudest > 0 else { return nil }
        let levels = bars(barCount)
        return levels.isEmpty ? nil : levels.map(Float.init)
    }

    /// The levels of a `detail` at `pointsPerSecond` for `bars`, by index from the recording's
    /// start, fewer where the recording ends. Nil when there is no level to draw.
    package func detailLevels(pointsPerSecond: Double, bars: Range<Int>) -> [Float]? {
        guard !values.isEmpty, loudest > 0, pointsPerSecond > 0 else { return nil }
        return gridLevels(barMs: WaveformView.detailBarMs(pointsPerSecond: pointsPerSecond), bars: bars)
    }

    /// The levels of `bars` in a grid of `barMs` bars laid from the first point, each the loudest
    /// point it covers as a share of ``loudest``, stopping past the last point. A bar's level
    /// depends only on its index and the grid, so bars scrolled into view keep their height
    /// wherever the view starts.
    private func gridLevels(barMs: Double, bars: Range<Int>) -> [Float] {
        let perMs = Double(pointsPerSecond) / 1000
        let total = values.count
        let base = values.startIndex
        let scale = Float(loudest)
        var levels: [Float] = []
        levels.reserveCapacity(bars.count)
        for index in bars where index >= 0 {
            let start = Int((Double(index) * barMs * perMs).rounded(.down))
            guard start < total else { break }
            let end = min(total, max(start + 1, Int((Double(index + 1) * barMs * perMs).rounded(.down))))
            var peak = values[base + start]
            for point in (start + 1)..<max(start + 1, end) { peak = max(peak, values[base + point]) }
            levels.append(Float(peak) / scale)
        }
        return levels
    }
}
