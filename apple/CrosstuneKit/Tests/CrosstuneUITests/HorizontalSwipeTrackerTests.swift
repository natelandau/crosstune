import Testing

@testable import CrosstuneUI

struct HorizontalSwipeTrackerTests {
    /// One scroll event of a gesture. A negative `deltaX` is fingers moving left.
    struct Scroll: Sendable {
        let deltaX: Double
        let deltaY: Double
        let phase: HorizontalSwipeTracker.Phase

        static func began(_ deltaX: Double, _ deltaY: Double = 0) -> Scroll {
            Scroll(deltaX: deltaX, deltaY: deltaY, phase: .began)
        }

        static func changed(_ deltaX: Double, _ deltaY: Double = 0) -> Scroll {
            Scroll(deltaX: deltaX, deltaY: deltaY, phase: .changed)
        }

        static let ended = Scroll(deltaX: 0, deltaY: 0, phase: .ended)
    }

    private static let half = HorizontalSwipeTracker.threshold / 2

    @Test(
        arguments: [
            // Fingers moving left page forward, once per gesture.
            (
                scrolls: [.began(-half), .changed(-half), .changed(-half), .ended],
                directions: [nil, .forward, nil, nil]
            ),
            // Fingers moving right page back.
            (scrolls: [.began(half), .changed(half), .ended], directions: [nil, .back, nil]),
            // A mostly vertical gesture is a scroll of the page.
            (scrolls: [.began(-half, -half * 2), .changed(-half, -half * 2), .ended], directions: [nil, nil, nil]),
            // A diagonal gesture past the threshold whose sideways travel does not dominate is a
            // scroll of the page.
            (
                scrolls: [.began(-half, -half * 0.8), .changed(-half, -half * 0.8), .ended],
                directions: [nil, nil, nil]
            ),
            // A short gesture pages nothing.
            (scrolls: [.began(-half / 2), .changed(-half / 2), .ended], directions: [nil, nil, nil]),
            // A new gesture can page again.
            (
                scrolls: [.began(-half), .changed(-half), .ended, .began(-half), .changed(-half)],
                directions: [nil, .forward, nil, nil, .forward]
            ),
            // Travel does not carry from one gesture to the next.
            (scrolls: [.began(-half), .ended, .began(-half), .ended], directions: [nil, nil, nil, nil]),
        ] as [(scrolls: [Scroll], directions: [HorizontalSwipeTracker.Direction?])])
    func aSwipePagesOncePerGesture(scrolls: [Scroll], directions: [HorizontalSwipeTracker.Direction?]) {
        var tracker = HorizontalSwipeTracker()
        let results = scrolls.map { tracker.scrolled(deltaX: $0.deltaX, deltaY: $0.deltaY, phase: $0.phase) }
        #expect(results == directions)
    }
}
