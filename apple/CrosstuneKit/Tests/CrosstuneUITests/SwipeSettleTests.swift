import SwiftUI
import Testing

@testable import CrosstuneDesign

struct SwipeSettleTests {
    @Test(
        arguments: [
            (CGSize(width: 10, height: 2), true),
            (CGSize(width: 2, height: 10), false),
            (CGSize(width: -10, height: 9), true),
            (CGSize(width: 5, height: 5), false),
        ] as [(CGSize, Bool)])
    func beginsOnlyOnMostlySidewaysMovement(translation: CGSize, begins: Bool) {
        #expect(SwipeSettle.begins(translation: translation) == begins)
    }

    /// A row with three trailing blocks and one leading block.
    @Test(
        arguments: [
            (CGFloat(-121), CGFloat(0), HorizontalEdge?.some(.trailing)),
            (-119, 0, nil),
            (-30, -600, .trailing),
            (-200, 600, nil),
            (41, 0, .leading),
            (39, 0, nil),
            (10, 600, .leading),
        ] as [(CGFloat, CGFloat, HorizontalEdge?)])
    func releaseSettlesByDistanceOrFlick(offset: CGFloat, velocity: CGFloat, resting: HorizontalEdge?) {
        #expect(
            SwipeSettle.resting(offset: offset, velocity: velocity, leadingWidth: 80, trailingWidth: 240) == resting)
    }

    @Test func edgeWithNoActionsNeverOpens() {
        #expect(SwipeSettle.resting(offset: 100, velocity: 900, leadingWidth: 0, trailingWidth: 240) == nil)
        #expect(SwipeSettle.shown(offset: 100, leadingWidth: 0, trailingWidth: 240) == 0)
    }

    @Test func overshootIsElastic() {
        #expect(SwipeSettle.shown(offset: -340, leadingWidth: 0, trailingWidth: 240) == -250)
    }
}
