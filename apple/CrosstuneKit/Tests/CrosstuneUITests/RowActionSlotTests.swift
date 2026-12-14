#if os(macOS)
    import AppKit
    import Foundation
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    @MainActor
    struct RowActionSlotTests {
        @Test func slotAndGlyphStopGrowingTogether() {
            let base = RowSlotMetrics.baseWidth
            let cap = base * RowSlotMetrics.maxGrowth
            #expect(RowSlotMetrics.cappedWidth(scaled: base, base: base) == base)
            #expect(RowSlotMetrics.cappedWidth(scaled: base * 1.2, base: base) == base * 1.2)
            #expect(RowSlotMetrics.cappedWidth(scaled: base * 3, base: base) == cap)
            let atBase = RowSlotMetrics.glyphSize(scaledWidth: base, baseWidth: base, baseGlyph: 24)
            let atCap = RowSlotMetrics.glyphSize(scaledWidth: base * 3, baseWidth: base, baseGlyph: 24)
            #expect(atBase == 24)
            #expect(atCap == 24 * RowSlotMetrics.maxGrowth)
            #expect(atCap / cap == atBase / base)
        }

        @Test func progressRingTurnsWithTheClockAndHoldsStillUnderReduceMotion() {
            let start = Date(timeIntervalSinceReferenceDate: 1_000)
            let quarter = start.addingTimeInterval(RowProgressRing.turnDuration / 4)
            #expect(RowProgressRing.angle(at: start, reduceMotion: false) == 0)
            #expect(abs(RowProgressRing.angle(at: quarter, reduceMotion: false) - 90) < 0.001)
            #expect(RowProgressRing.angle(at: quarter, reduceMotion: true) == 0)
        }
    }

    /// A swipe title breaks only between words, into the two most even lines.
    @Test(arguments: [
        ("Play First", SwipeActionTitle.Lines?.some(.init(first: "Play", second: "First"))),
        ("Remove from Tune", .init(first: "Remove", second: "from Tune")),
        ("Remove", nil),
    ])
    func aSwipeTitleBreaksBetweenWordsIntoEvenLines(title: String, expected: SwipeActionTitle.Lines?) {
        #expect(SwipeActionTitle.lines(title) == expected)
    }
#endif
