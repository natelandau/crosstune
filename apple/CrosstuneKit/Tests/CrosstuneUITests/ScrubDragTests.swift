import CoreGraphics
import Testing

@testable import CrosstuneDesign

struct ScrubDragTests {
    @Test func aTouchNeverJumps() {
        #expect(ScrubDrag.position(from: 42, dx: 0, dy: 0, width: 300, duration: 195) == 42)
    }

    @Test func dragMovesWithTheFinger() {
        #expect(ScrubDrag.position(from: 0, dx: 150, dy: 0, width: 300, duration: 195) == 97.5)
    }

    /// A drag past either end of a whole-recording track holds at that end; before the track is
    /// measured a drag seeks nowhere.
    @Test(
        arguments: [
            (CGFloat(-40), CGFloat(300), Double?.some(0)),
            (75, 300, 0.25),
            (400, 300, 1),
            (10, 0, nil),
        ] as [(CGFloat, CGFloat, Double?)])
    func aJumpDragStaysInsideTheRecording(x: CGFloat, width: CGFloat, expected: Double?) {
        #expect(ScrubDrag.fraction(atX: x, width: width) == expected)
    }

    /// A drag on a whole-recording track scrubs only when it moved farther sideways than up or
    /// down; any other drag scrolls the page around the track.
    @Test(
        arguments: [
            (CGSize(width: 40, height: 10), true),
            (CGSize(width: -40, height: 10), true),
            (CGSize(width: 10, height: 40), false),
            (CGSize(width: 10, height: -40), false),
            (CGSize(width: 20, height: 20), false),
        ])
    func aDragScrubsOnlyWhenMostlySideways(translation: CGSize, scrubs: Bool) {
        #expect(ScrubDrag.scrubs(translation: translation) == scrubs)
    }

    @Test func slidingDownSlowsTheScrub() {
        let onTrack = ScrubDrag.rate(verticalDistance: 0)
        let below = ScrubDrag.rate(verticalDistance: ScrubDrag.halfSpeedDistance + 1)
        let farBelow = ScrubDrag.rate(verticalDistance: ScrubDrag.quarterSpeedDistance + 1)
        #expect(onTrack > below)
        #expect(below > farBelow)
        #expect(farBelow > 0)
    }

    @Test func theDragStaysInsideTheRecording() {
        #expect(ScrubDrag.position(from: 190, dx: 300, dy: 0, width: 300, duration: 195) == 195)
        #expect(ScrubDrag.position(from: 5, dx: -300, dy: 0, width: 300, duration: 195) == 0)
    }

    @Test func crossingARateBoundaryWithoutMovingKeepsThePosition() {
        var drag = ScrubDrag.Tracker(start: 0)
        let reached = drag.move(dx: 150, dy: 0, width: 300, duration: 195)
        #expect(drag.move(dx: 150, dy: 60, width: 300, duration: 195) == reached)
        #expect(drag.move(dx: 150, dy: 120, width: 300, duration: 195) == reached)
    }

    @Test func slowerTravelAddsToWhatWasAlreadyMade() {
        var drag = ScrubDrag.Tracker(start: 0)
        drag.move(dx: 150, dy: 0, width: 300, duration: 195)
        #expect(drag.move(dx: 180, dy: 120, width: 300, duration: 195) == 97.5 + 0.25 * 19.5)
    }

    /// The clock counts whole seconds reached, adds hours past the first, and never goes below zero.
    @Test(
        arguments: [
            (3661, "1:01:01"),
            (42, "0:42"),
            (0, "0:00"),
            (61.9, "1:01"),
            (-3, "0:00"),
        ] as [(Double, String)])
    func clockTextCountsWholeSecondsReached(seconds: Double, text: String) {
        #expect(ScrubDrag.clockText(seconds) == text)
    }

    @Test func remainingRoundsUpAndReachesZeroAtTheEnd() {
        #expect(ScrubDrag.remainingText(60.2, duration: 184) == "\u{2212}2:04")
        #expect(ScrubDrag.remainingText(184, duration: 184) == "\u{2212}0:00")
    }

    @Test func aKeyStepClampsAtTheEnds() {
        #expect(ScrubDrag.keyStepped(60, by: WaveformView.seekStep, duration: 195) == 60 + WaveformView.seekStep)
        #expect(ScrubDrag.keyStepped(0.5, by: -WaveformView.seekStep, duration: 195) == 0)
        #expect(ScrubDrag.keyStepped(194.5, by: WaveformView.seekStep, duration: 195) == 195)
    }

    @Test func aKeyStepWithAnUnknownLengthNeverSeeks() {
        #expect(ScrubDrag.keyStepped(42, by: WaveformView.seekStep, duration: 0) == nil)
        #expect(ScrubDrag.keyStepped(42, by: -WaveformView.seekStep, duration: 0) == nil)
    }
}
