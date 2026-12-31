#if os(macOS)
    import AppKit
    import Foundation
    import SwiftUI
    import Testing

    @testable import CrosstuneUI

    @MainActor
    struct RowActionSlotTests {
        @Test func progressRingHoldsStillUnderReduceMotion() {
            let quarter = Date(timeIntervalSinceReferenceDate: 1_000 + RowProgressRing.turnDuration / 4)
            #expect(RowProgressRing.angle(at: quarter, reduceMotion: true) == 0)
        }
    }

    @Test(arguments: ["Play First", "Remove from Tune"])
    func aSwipeTitleBreaksOnlyBetweenWordsAndKeepsEveryWord(title: String) throws {
        let lines = try #require(SwipeActionTitle.lines(title))
        #expect(lines.first + " " + lines.second == title)
    }

    @Test func aOneWordSwipeTitleNeverBreaks() {
        #expect(SwipeActionTitle.lines("Remove") == nil)
    }
#endif
