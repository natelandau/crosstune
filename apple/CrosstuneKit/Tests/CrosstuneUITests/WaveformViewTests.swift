import CrosstuneDesign
import SwiftUI
import Testing

struct WaveformViewTests {
    private let step = WaveformView.liveBarStep

    @Test func liveDrawsNewestLevelAtTrailingEdge() throws {
        let rects = WaveformView.liveBarRects(
            [0.1, 0.2, 0.3], in: CGSize(width: 10 * step, height: 100), scrolls: true)
        #expect(rects.map(\.minX) == [7 * step, 8 * step, 9 * step])
        let newest = try #require(rects.last)
        #expect(newest.minX + step == 10 * step)
    }

    /// Under Reduce Motion each level keeps its slot from the leading edge, so nothing moves.
    @Test func liveFixedSlotsStartAtTheLeadingEdge() {
        let rects = WaveformView.liveBarRects([0.3, 0.2], in: CGSize(width: 10 * step, height: 100), scrolls: false)
        #expect(rects.map(\.minX) == [0, step])
    }

    @Test func liveFitsOneBarPerStepAcrossTheWidth() {
        #expect(WaveformView.liveBarCount(forWidth: 10 * step) == 10)
        #expect(WaveformView.liveBarCount(forWidth: 10 * step + 1) == 11)
        #expect(WaveformView.liveBarCount(forWidth: 0) == 0)
    }

    @Test func liveClampsBarHeightBetweenAVisibleMinimumAndTheHeightCenteredVertically() {
        let rects = WaveformView.liveBarRects([0, 1], in: CGSize(width: 100, height: 40), scrolls: true)
        #expect(rects[0].height == WaveformView.liveMinimumBar)
        #expect(rects[0].minY == (40 - WaveformView.liveMinimumBar) / 2)
        #expect(rects[1].height == 40)
        #expect(rects[1].minY == 0)
        #expect(rects.allSatisfy { $0.width == WaveformView.liveBarWidth })
    }

    @Test func livePathCoversEachLaidOutBarAndNoGap() {
        let levels: [Float] = [0.3, 0, 0.1, 0.25, 0.6]
        let size = CGSize(width: 100, height: 40)
        let rects = WaveformView.liveBarRects(levels, in: size, scrolls: true)
        let path = WaveformView.liveBarPath(levels, in: size, scrolls: true)
        #expect(path.width == WaveformView.liveBarWidth)
        let shape = path.lines.strokedPath(StrokeStyle(lineWidth: path.width, lineCap: .round)).cgPath
        for rect in rects {
            #expect(shape.contains(CGPoint(x: rect.midX, y: rect.midY)))
            #expect(shape.contains(CGPoint(x: rect.midX, y: rect.minY + 0.1)))
            #expect(shape.contains(CGPoint(x: rect.midX, y: rect.maxY - 0.1)))
            #expect(shape.contains(CGPoint(x: rect.midX, y: rect.minY - 0.1)) == false)
            #expect(shape.contains(CGPoint(x: rect.maxX + WaveformView.liveBarGap / 2, y: rect.midY)) == false)
        }
    }

    @Test func scrubberValueText() {
        #expect(WaveformView.valueText(position: .seconds(42), duration: .seconds(190)) == "0:42 of 3:10")
    }

    @Test(arguments: [
        ([Float]([0.2, 0.8, 0.4, 0.6]), 2, [Float]([0.8, 0.6])),
        ([0.2, 0.8], 2, [0.2, 0.8]),
        ([0.2, 0.8], 4, [0.2, 0.4, 0.6, 0.8]),
        ([0.5], 3, [0.5, 0.5, 0.5]),
    ])
    func wholeRecordingLevelsFitTheBarCount(levels: [Float], count: Int, expected: [Float]) {
        let fitted = WaveformView.barLevels(levels, count: count)
        #expect(fitted.count == expected.count)
        for (level, want) in zip(fitted, expected) { #expect(abs(level - want) < 0.0001) }
    }

    @Test func missingLevelsDrawPlaceholderBarsOnlyOnTheMac() {
        let levels = WaveformView.barLevels(nil, count: 60)
        #if os(macOS)
            #expect(levels.count == 60)
            #expect(levels.allSatisfy { $0 > 0 && $0 < 1 })
        #else
            #expect(levels.isEmpty)
        #endif
    }

    /// A scroll moves each bar by the scroll's distance, so it keeps the stretch of the recording
    /// it covers, and so its height, rather than being resampled at a fixed place.
    @Test func zoomedBarsMoveWithTheViewAndKeepTheirStretch() throws {
        func zoomed(startMs: Double) -> ZoomedWaveformBars {
            ZoomedWaveformBars(startMs: startMs, pointsPerSecond: 100, width: 200, lengthMs: 10_000, displayScale: 2)
        }
        let before = zoomed(startMs: 1000)
        // 130 ms is 13 points, which does not line the bars up on their old places.
        let after = zoomed(startMs: 1130)
        #expect(before.barMs == after.barMs)
        let beforeIndices = try #require(before.indices)
        let shared = try #require(after.indices?.clamped(to: beforeIndices))
        #expect(shared.count > 20)
        for index in shared {
            #expect(before.x(of: index) - after.x(of: index) == 13)
        }
    }

    @Test func zoomedBarsSnapToADevicePixelAndStartWithTheRecording() {
        let snapped = ZoomedWaveformBars(
            startMs: 1001.3, pointsPerSecond: 100, width: 200, lengthMs: 10_000, displayScale: 2)
        #expect(snapped.offsetX == 100)
        let early = ZoomedWaveformBars(
            startMs: -500, pointsPerSecond: 100, width: 200, lengthMs: 10_000, displayScale: 2)
        #expect(early.indices?.lowerBound == 0)
        #expect(early.x(of: 0) == 50)
    }
}
