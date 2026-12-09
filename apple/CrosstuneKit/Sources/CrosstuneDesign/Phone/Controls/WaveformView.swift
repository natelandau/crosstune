import CrosstuneVocabulary
import SwiftUI

/// The waveform a ``WaveformView`` draws, which sets how its bars are laid out.
package enum WaveformSize: Equatable, Sendable {
    /// The whole recording, tall.
    case scrubber
    /// The whole recording, thin, above a zoomed detail.
    case strip
    /// The recording zoomed under a fixed center playhead: `startMs` is the time at the leading
    /// edge and `pointsPerSecond` the scale.
    case detail(startMs: Double, pointsPerSecond: Double)
    /// A recorder's input levels. Scrolling levels end at the trailing edge, newest last; fixed
    /// levels keep one slot each from the leading edge.
    case live(levels: [Float], scrolls: Bool)

    /// Whether these are a recorder's input levels, which VoiceOver skips.
    var isLive: Bool {
        if case .live = self { true } else { false }
    }
}

/// A stretch of a waveform in a tint, such as a loop or a piece, from `startMs` to `endMs` on
/// the waveform's own timeline.
package struct WaveformBand: Equatable {
    package let startMs: Double
    package let endMs: Double
    package let color: Color
    /// Lines along the band's top and bottom edges, as a selected piece shows.
    package let edgeColor: Color?
    /// Drawn under the bars rather than over them, so the bars keep their own color.
    package let behindBars: Bool

    package init(startMs: Double, endMs: Double, color: Color, edgeColor: Color? = nil, behindBars: Bool = false) {
        self.startMs = startMs
        self.endMs = endMs
        self.color = color
        self.edgeColor = edgeColor
        self.behindBars = behindBars
    }
}

/// Peak bars for a recording, in what has played and what is to come, with its bands, its cut
/// lines, and the playhead, drawn in that order in one pass. Every waveform draws through this
/// view, so the bars match on every screen. A caller that shows a `scrubber` or `strip` to
/// VoiceOver makes it one element, outside any per-frame timeline, with a name, an adjustable
/// action, and ``valueText(position:duration:)`` as its value.
package struct WaveformView: View {
    /// What a recording's waveform shows while its peaks are not on hand.
    package enum WhileMissing {
        /// Quiet placeholder bars on the Mac, and a plain timeline bar on iPhone and iPad.
        case placeholder
        /// A plain timeline bar everywhere.
        case timelineBar
    }

    private enum Source {
        case levels([Float]?)
        case peaks(ShownPeaks?, WhileMissing)
    }

    private let size: WaveformSize
    private let source: Source
    private let position: Duration
    private let duration: Duration
    private let played: Color
    private let unplayed: Color
    private let bands: [WaveformBand]
    private let cutsMs: [Double]
    private let showsPlayhead: Bool

    @State private var cache = WaveformLevelCache()

    /// Draws fixed levels, such as a sample's.
    ///
    /// - Parameters:
    ///   - levels: Bar heights from 0 to 1. For `scrubber` and `strip`, any number, fitted to the
    ///     bars across the width; for `detail`, one per bar from the recording's start, each
    ///     ``detailBarMs(pointsPerSecond:)`` long. Nil draws the ``WhileMissing/placeholder``.
    ///     Empty draws a plain timeline bar. `live` takes its levels from the size instead.
    ///   - position: The playhead's time. A `detail` keeps its playhead at the center.
    ///   - duration: The recording's length. Zero leaves out the playhead and draws every bar
    ///     `unplayed`.
    ///   - bands: Tinted stretches, on the same timeline as `position`.
    ///   - cutsMs: Cut lines, on the same timeline as `position`.
    ///   - showsPlayhead: False where a layer of its own draws the playhead.
    package init(
        size: WaveformSize, levels: [Float]?, position: Duration, duration: Duration, played: Color, unplayed: Color,
        bands: [WaveformBand] = [], cutsMs: [Double] = [], showsPlayhead: Bool = true
    ) {
        self.init(
            size: size, source: .levels(levels), position: position, duration: duration, played: played,
            unplayed: unplayed, bands: bands, cutsMs: cutsMs, showsPlayhead: showsPlayhead)
    }

    /// Draws a recording's `peaks`, which the view turns into bars and keeps between frames.
    package init(
        size: WaveformSize, peaks: ShownPeaks?, whileMissing: WhileMissing = .placeholder, position: Duration,
        duration: Duration, played: Color, unplayed: Color, bands: [WaveformBand] = [], cutsMs: [Double] = [],
        showsPlayhead: Bool = true
    ) {
        self.init(
            size: size, source: .peaks(peaks, whileMissing), position: position, duration: duration, played: played,
            unplayed: unplayed, bands: bands, cutsMs: cutsMs, showsPlayhead: showsPlayhead)
    }

    private init(
        size: WaveformSize, source: Source, position: Duration, duration: Duration, played: Color, unplayed: Color,
        bands: [WaveformBand], cutsMs: [Double], showsPlayhead: Bool
    ) {
        self.size = size
        self.source = source
        self.position = position
        self.duration = duration
        self.played = played
        self.unplayed = unplayed
        self.bands = bands
        self.cutsMs = cutsMs
        self.showsPlayhead = showsPlayhead
    }

    package var body: some View {
        Canvas { context, canvasSize in
            draw(in: &context, size: canvasSize)
        }
        .accessibilityHidden(size.isLive)
    }

    private func draw(in context: inout GraphicsContext, size canvasSize: CGSize) {
        for band in bands where band.behindBars { fill(band, in: &context, size: canvasSize) }
        switch size {
        case .scrubber, .strip:
            drawWholeRecording(in: &context, size: canvasSize, levels: wholeLevels(width: canvasSize.width))
        case .detail(let startMs, let pointsPerSecond):
            let detail = detailLevels(startMs: startMs, pointsPerSecond: pointsPerSecond, width: canvasSize.width)
            drawDetail(
                in: &context, size: canvasSize, startMs: startMs, pointsPerSecond: pointsPerSecond,
                firstBar: detail.firstBar, levels: detail.levels)
        case .live(let levels, let scrolls):
            context.fill(Self.liveBarPath(levels, in: canvasSize, scrolls: scrolls), with: .color(played))
        }
        for band in bands where !band.behindBars { fill(band, in: &context, size: canvasSize) }
        for cutMs in cutsMs {
            guard let x = x(ofMs: cutMs, width: canvasSize.width) else { continue }
            context.fillCutLine(CGRect(x: x - 1, y: 0, width: 2, height: canvasSize.height), with: .style(.textPrimary))
        }
        if showsPlayhead, let rect = playheadRect(in: canvasSize) { context.fillPlayhead(rect) }
    }

    /// The x of `ms` on the waveform's timeline, or nil where the timeline has no length.
    private func x(ofMs ms: Double, width: CGFloat) -> CGFloat? {
        switch size {
        case .scrubber, .strip:
            let lengthMs = duration.seconds * 1000
            return lengthMs > 0 ? CGFloat(ms / lengthMs) * width : nil
        case .detail(let startMs, let pointsPerSecond):
            return CGFloat((ms - startMs) / 1000 * pointsPerSecond)
        case .live:
            return nil
        }
    }

    private func fill(_ band: WaveformBand, in context: inout GraphicsContext, size canvasSize: CGSize) {
        guard let startX = x(ofMs: band.startMs, width: canvasSize.width),
            let endX = x(ofMs: band.endMs, width: canvasSize.width)
        else { return }
        let start = max(0, startX)
        let end = min(canvasSize.width, endX)
        guard end > start else { return }
        let height = canvasSize.height
        context.fill(Path(CGRect(x: start, y: 0, width: end - start, height: height)), with: .color(band.color))
        if let edgeColor = band.edgeColor {
            let edge = Self.bandEdgeHeight
            context.fill(Path(CGRect(x: start, y: 0, width: end - start, height: edge)), with: .color(edgeColor))
            context.fill(
                Path(CGRect(x: start, y: height - edge, width: end - start, height: edge)), with: .color(edgeColor))
        }
    }

    private func wholeLevels(width: CGFloat) -> [Float]? {
        switch source {
        case .levels(let levels):
            return levels
        case .peaks(let peaks, let whileMissing):
            return cache.levels(peaks, width: width) ?? (whileMissing == .timelineBar ? [] : nil)
        }
    }

    private func detailLevels(
        startMs: Double, pointsPerSecond: Double, width: CGFloat
    ) -> (firstBar: Int, levels: [Float]?) {
        switch source {
        case .levels(let levels):
            return (0, levels)
        case .peaks(let peaks, let whileMissing):
            let detail = cache.detail(peaks, startMs: startMs, pointsPerSecond: pointsPerSecond, width: width)
            return (detail.firstBar, detail.levels ?? (whileMissing == .timelineBar ? [] : nil))
        }
    }

    private func playheadRect(in canvasSize: CGSize) -> CGRect? {
        let width = canvasSize.width
        switch size {
        case .scrubber, .strip:
            guard duration > .zero else { return nil }
            let x = CGFloat(position / duration) * width
            return CGRect(x: min(max(0, x - 1), width - 2), y: 0, width: 2, height: canvasSize.height)
        case .detail:
            return CGRect(x: width / 2 - 1, y: 0, width: 2, height: canvasSize.height)
        case .live:
            return nil
        }
    }

    private func drawWholeRecording(in context: inout GraphicsContext, size canvasSize: CGSize, levels: [Float]?) {
        let rect = CGRect(origin: .zero, size: canvasSize)
        let bars = Self.barPath(Self.barLevels(levels, count: Self.barCount(forWidth: canvasSize.width)), in: rect)
        #if os(macOS)
            if levels == nil {
                context.fill(bars, with: .color(Self.placeholderColor))
                return
            }
        #endif
        let splitX = duration > .zero ? CGFloat(position / duration) * canvasSize.width : 0
        context.fillSplit(bars, atX: Double(splitX), played: played, unplayed: unplayed)
    }

    /// Draws the bars over the recording's own stretch of the view, so the view past either end
    /// stays blank. `levels` start at bar `firstBar` of the recording.
    private func drawDetail(
        in context: inout GraphicsContext, size canvasSize: CGSize, startMs: Double, pointsPerSecond: Double,
        firstBar: Int, levels: [Float]?
    ) {
        let width = Double(canvasSize.width)
        let height = canvasSize.height
        let lengthMs = duration.seconds * 1000
        let bars = ZoomedWaveformBars(
            startMs: startMs, pointsPerSecond: pointsPerSecond, width: width, lengthMs: lengthMs,
            displayScale: context.environment.displayScale)
        let x0 = max(0, -bars.offsetX)
        let x1 = min(width, lengthMs / 1000 * pointsPerSecond - bars.offsetX)
        guard x1 > x0 else { return }
        #if os(macOS)
            if levels == nil {
                let placeholder = bars.path(height: height) { CGFloat(Self.placeholderLevel($0)) }
                context.fill(placeholder, with: .color(Self.placeholderColor))
                return
            }
        #endif
        let path: BarPath
        if let levels, !levels.isEmpty {
            path = bars.path(height: height) { index in
                let offset = index - firstBar
                // Bars before the window never show, as the cache's window covers the view.
                guard offset >= 0 else { return 0 }
                return offset < levels.count ? CGFloat(levels[offset]) : nil
            }
        } else {
            path = Self.barPath([], in: CGRect(x: x0, y: 0, width: x1 - x0, height: height))
        }
        context.fillSplit(path, atX: width / 2, played: played, unplayed: unplayed)
    }
}

// MARK: Bar layout

extension WaveformView {
    /// How far, in seconds, an arrow key or a VoiceOver swipe moves a whole-recording
    /// scrubber's position.
    nonisolated package static let seekStep: Double = 5
    nonisolated package static let barWidth: CGFloat = 2
    nonisolated package static let barStep: CGFloat = 3
    /// The height of a band's edge lines.
    nonisolated static let bandEdgeHeight: CGFloat = 6

    nonisolated package static let liveBarWidth: CGFloat = 3
    nonisolated package static let liveBarGap: CGFloat = 2
    nonisolated package static let liveBarStep = liveBarWidth + liveBarGap
    /// A silent live bar still shows, so the waveform reads as listening rather than empty. No
    /// shorter than a bar is wide, the least a round-capped line can draw.
    nonisolated package static let liveMinimumBar: CGFloat = liveBarWidth
    /// Speech and a violin at arm's length sit well under full scale, so live levels are lifted
    /// to fill the height.
    nonisolated package static let liveGain: CGFloat = 2.5

    #if os(macOS)
        /// Bars in place of a waveform not yet on hand, quieter than any real bar.
        static var placeholderColor: Color { Palette.border }
    #endif

    /// How many bars of a `scrubber` or `strip` fit across `width`.
    nonisolated package static func barCount(forWidth width: CGFloat) -> Int { max(0, Int(width / barStep)) }

    /// How much of the recording one bar of a `detail` at `pointsPerSecond` covers.
    nonisolated package static func detailBarMs(pointsPerSecond: Double) -> Double {
        Double(barStep) / pointsPerSecond * 1000
    }

    /// The bars of a `detail` at `pointsPerSecond` that show across `width` from `startMs`, by
    /// index from the recording's start, one extra each side for pixel snapping.
    nonisolated package static func detailBarsInView(
        startMs: Double, pointsPerSecond: Double, width: CGFloat
    ) -> Range<Int> {
        let first = Int((startMs / 1000 * pointsPerSecond / Double(barStep)).rounded(.down)) - 1
        return max(0, first)..<max(0, first + Int((width / barStep).rounded(.up)) + 3)
    }

    /// How many live bars fit across `width`, a part bar included.
    nonisolated package static func liveBarCount(forWidth width: CGFloat) -> Int {
        max(0, Int((width / liveBarStep).rounded(.up)))
    }

    /// `levels` fitted to `count` bars: the loudest of each run when there are more, a straight
    /// line between neighbors when there are fewer. Nil gives placeholder bars on the Mac, so a
    /// recording whose waveform has not arrived still reads as audio, and none on iPhone and iPad.
    nonisolated package static func barLevels(_ levels: [Float]?, count: Int) -> [Float] {
        guard let levels else {
            #if os(macOS)
                return (0..<max(0, count)).map(placeholderLevel)
            #else
                return []
            #endif
        }
        let total = levels.count
        guard count > 0, total > 0 else { return [] }
        if total == count { return levels }
        if total > count {
            return (0..<count).map { bar in
                let start = bar * total / count
                return levels[start..<max(start + 1, (bar + 1) * total / count)].max() ?? 0
            }
        }
        guard total > 1, count > 1 else { return Array(repeating: levels[0], count: count) }
        return (0..<count).map { bar in
            let place = Double(bar) * Double(total - 1) / Double(count - 1)
            let low = Int(place)
            let high = min(low + 1, total - 1)
            let share = Float(place - Double(low))
            return levels[low] + (levels[high] - levels[low]) * share
        }
    }

    /// The placeholder level of bar `index` of the recording: low and gently uneven.
    nonisolated package static func placeholderLevel(_ index: Int) -> Float {
        let index = Double(index)
        let ripple = 0.5 + 0.5 * sin(index * 0.21)
        let swell = 0.6 + 0.4 * sin(index * 0.057 + 1.3)
        return Float(0.14 + 0.16 * ripple * swell)
    }

    /// One bar per level across `rect`, or a plain timeline bar when there are none.
    nonisolated static func barPath(_ levels: [Float], in rect: CGRect) -> BarPath {
        guard !levels.isEmpty else {
            var path = BarPath(width: 4)
            path.add(CGRect(x: rect.minX, y: rect.midY - 2, width: rect.width, height: 4))
            return path
        }
        var path = BarPath(width: barWidth)
        for (index, level) in levels.enumerated() {
            path.add(barRect(x: rect.minX + CGFloat(index) * barStep, level: CGFloat(level), in: rect))
        }
        return path
    }

    /// The bar at `x` for `level`, centered in `rect`'s height and never shorter than it is wide.
    nonisolated static func barRect(x: CGFloat, level: CGFloat, in rect: CGRect) -> CGRect {
        let bar = max(barWidth, level * rect.height)
        return CGRect(x: x, y: rect.midY - bar / 2, width: barWidth, height: bar)
    }

    /// Each live bar's rectangle in `size`, centered vertically: scrolling levels end at the
    /// trailing edge, newest last, and fixed slots start at the leading edge.
    nonisolated package static func liveBarRects(_ levels: [Float], in size: CGSize, scrolls: Bool) -> [CGRect] {
        levels.enumerated().map { index, level in
            let bar = min(size.height, max(liveMinimumBar, CGFloat(level) * size.height * liveGain))
            let x =
                scrolls ? size.width - CGFloat(levels.count - index) * liveBarStep : CGFloat(index) * liveBarStep
            return CGRect(x: x, y: (size.height - bar) / 2, width: liveBarWidth, height: bar)
        }
    }

    /// Every live bar in one path, so a frame draws them all at once.
    nonisolated package static func liveBarPath(_ levels: [Float], in size: CGSize, scrolls: Bool) -> BarPath {
        var path = BarPath(width: liveBarWidth)
        for rect in liveBarRects(levels, in: size, scrolls: scrolls) { path.add(rect) }
        return path
    }

    /// The position as VoiceOver reads it, such as "0:42 of 3:10".
    nonisolated package static func valueText(position: Duration, duration: Duration) -> String {
        ScrubDrag.positionText(position.seconds, duration: duration.seconds)
    }
}

/// A `detail` waveform's bars across its view. Each bar covers a fixed stretch of the recording
/// at this scale, so a scroll moves the bars rather than resampling them under a still comb.
package struct ZoomedWaveformBars {
    /// How much of the recording one bar covers.
    package let barMs: Double
    /// The x of the recording's start, negated: how far the view has scrolled into it, snapped to
    /// a device pixel so every bar keeps the same pixel phase and its edges stay sharp as it moves.
    package let offsetX: Double
    /// The bars in view, by index from the recording's start; nil when none are.
    package let indices: ClosedRange<Int>?

    package init(startMs: Double, pointsPerSecond: Double, width: Double, lengthMs: Double, displayScale: CGFloat) {
        let step = Double(WaveformView.barStep)
        let scale = Double(max(1, displayScale))
        barMs = WaveformView.detailBarMs(pointsPerSecond: pointsPerSecond)
        offsetX = (startMs / 1000 * pointsPerSecond * scale).rounded() / scale
        let first = max(0, Int((offsetX / step).rounded(.down)))
        let last = min(Int((lengthMs / barMs).rounded(.up)) - 1, Int(((offsetX + width) / step).rounded(.down)))
        indices = first <= last ? first...last : nil
    }

    /// The x of bar `index` from the recording's start, in the view.
    package func x(of index: Int) -> Double { Double(index) * Double(WaveformView.barStep) - offsetX }

    /// The bars in view, `level` giving each bar's height by its index from the recording's start,
    /// nil once past the levels.
    func path(height: CGFloat, level: (Int) -> CGFloat?) -> BarPath {
        var path = BarPath(width: WaveformView.barWidth)
        guard let indices else { return path }
        for index in indices {
            guard let level = level(index) else { break }
            path.add(
                WaveformView.barRect(
                    x: x(of: index), level: level, in: CGRect(x: 0, y: 0, width: 0, height: height)))
        }
        return path
    }
}

extension GraphicsContext {
    /// Draws the playhead line in `rect`, outlined on the Mac so it reads where it crosses a
    /// loop's band, as the loop handles are.
    func fillPlayhead(_ rect: CGRect) {
        #if os(macOS)
            fill(Path(rect.insetBy(dx: -1, dy: 0)), with: .color(Palette.surface))
        #endif
        fill(Path(rect), with: .color(Palette.playhead))
    }

    /// Fills `path` in `played` left of `x` and in `unplayed` from it on.
    func fillSplit(_ path: BarPath, atX x: Double, played: Color, unplayed: Color) {
        // One color needs no split, and two clips meeting inside a bar would leave a faint seam.
        guard played != unplayed else {
            fill(path, with: .color(played))
            return
        }
        // An empty path's bounds are the null rect, whose infinite origin would make each clip NaN.
        guard !path.isEmpty else { return }
        // Two clips sized to the path, never an inverse clip or one far past it: the GPU renderer
        // can paint a tile under both, which shows where a color is translucent.
        let bounds = path.boundingRect.insetBy(dx: -1, dy: -1)
        let split = min(max(CGFloat(x), bounds.minX), bounds.maxX)
        var before = self
        before.clip(to: Path(CGRect(x: bounds.minX, y: bounds.minY, width: split - bounds.minX, height: bounds.height)))
        before.fill(path, with: .color(played))
        var after = self
        after.clip(to: Path(CGRect(x: split, y: bounds.minY, width: bounds.maxX - split, height: bounds.height)))
        after.fill(path, with: .color(unplayed))
    }
}
