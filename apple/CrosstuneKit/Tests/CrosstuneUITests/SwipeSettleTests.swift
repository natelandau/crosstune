import SwiftUI
import Testing

@testable import CrosstuneDesign

struct SwipeSettleTests {
    /// A drag begins only when it is mostly sideways and heads a way the row can move, so a
    /// drag toward an edge with no actions stays free for the system's back swipe.
    @Test(
        arguments: [
            (CGSize(width: 10, height: 2), true, true, true),
            (CGSize(width: 2, height: 10), true, true, false),
            (CGSize(width: -10, height: 9), true, true, true),
            (CGSize(width: 5, height: 5), true, true, false),
            (CGSize(width: 10, height: 2), true, false, false),
            (CGSize(width: -10, height: 2), false, true, false),
            (CGSize(width: -10, height: 2), true, false, true),
        ] as [(CGSize, Bool, Bool, Bool)])
    func beginsOnlyOnSidewaysMovementTheRowCanFollow(
        translation: CGSize, canMoveLeft: Bool, canMoveRight: Bool, begins: Bool
    ) {
        #expect(
            SwipeSettle.begins(translation: translation, canMoveLeft: canMoveLeft, canMoveRight: canMoveRight)
                == begins)
    }

    /// A row with three trailing blocks and one leading block. A flick closes a row open on the
    /// side it moves toward, and otherwise opens the side it uncovers; a slow release settles
    /// by how far the row moved.
    @Test(
        arguments: [
            (CGFloat(-121), CGFloat(0), HorizontalEdge?.none, HorizontalEdge?.some(.trailing)),
            (-119, 0, nil, nil),
            (-30, -600, nil, .trailing),
            (-200, 600, nil, .leading),
            (5, -600, nil, .trailing),
            (41, 0, nil, .leading),
            (39, 0, nil, nil),
            (10, 600, nil, .leading),
            (-70, 600, .trailing, nil),
            (30, -600, .leading, nil),
        ] as [(CGFloat, CGFloat, HorizontalEdge?, HorizontalEdge?)])
    func releaseSettlesByDistanceOrFlick(
        offset: CGFloat, velocity: CGFloat, open: HorizontalEdge?, resting: HorizontalEdge?
    ) {
        #expect(
            SwipeSettle.resting(offset: offset, velocity: velocity, open: open, leadingWidth: 80, trailingWidth: 240)
                == resting)
    }

    @Test func edgeWithNoActionsNeverOpens() {
        #expect(SwipeSettle.resting(offset: 100, velocity: 900, open: nil, leadingWidth: 0, trailingWidth: 240) == nil)
        #expect(SwipeSettle.shown(offset: 100, leadingWidth: 0, trailingWidth: 240) == 0)
    }

    @Test func overshootIsElastic() {
        #expect(SwipeSettle.shown(offset: -340, leadingWidth: 0, trailingWidth: 240) == -250)
    }
}
