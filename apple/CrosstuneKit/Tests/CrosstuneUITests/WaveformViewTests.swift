import CrosstuneDesign
import SwiftUI
import Testing

struct WaveformViewTests {
    /// Under Reduce Motion each level keeps its slot as the next arrives, so nothing moves.
    @Test func aNewLevelMovesNoBarUnderReduceMotion() throws {
        let size = CGSize(width: 100, height: 100)
        let before = try #require(WaveformView.liveBarRects([0.3], in: size, scrolls: false).first)
        let after = try #require(WaveformView.liveBarRects([0.3, 0.2], in: size, scrolls: false).first)
        #expect(before.minX == after.minX)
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

    @Test func zoomedBarsStartWithTheRecording() {
        let early = ZoomedWaveformBars(
            startMs: -500, pointsPerSecond: 100, width: 200, lengthMs: 10_000, displayScale: 2)
        #expect(early.indices?.lowerBound == 0)
        #expect(early.x(of: 0) == 50)
    }
}
