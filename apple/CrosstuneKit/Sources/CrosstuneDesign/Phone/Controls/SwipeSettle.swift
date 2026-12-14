import SwiftUI

/// The arithmetic of a swipe row: when a drag counts as a swipe, how far the row's content
/// moves, and where it rests once the finger lifts. Matches the web's swipe row, so a row
/// opens and closes the same way on every touch platform.
package enum SwipeSettle {
    /// The width of each action; every action takes the same, at every text size.
    package static let blockWidth: CGFloat = 80
    /// Points per second; a release this fast settles the row by its direction, wherever the
    /// finger lifts.
    package static let flickVelocity: CGFloat = 500
    /// The share of a drag past the full width that still moves the row.
    private static let overshootResistance: CGFloat = 0.1

    /// Whether a drag that has moved by `translation` is a swipe rather than a scroll, and heads
    /// a way the row can move. A drag the row cannot follow stays free for the system's back
    /// swipe.
    package static func begins(translation: CGSize, canMoveLeft: Bool, canMoveRight: Bool) -> Bool {
        guard abs(translation.width) > abs(translation.height) else { return false }
        return translation.width < 0 ? canMoveLeft : canMoveRight
    }

    /// Where a row rests after a release at `offset`, moving at `velocity`, from a row that was
    /// `open` on that edge when the drag began: the edge whose actions stay shown, or nil when
    /// the row closes. A positive offset shows the leading edge. A flick closes a row open on
    /// the side it moves toward and otherwise opens the side it uncovers; a slow release opens
    /// a side uncovered past half its width.
    package static func resting(
        offset: CGFloat, velocity: CGFloat, open: HorizontalEdge?, leadingWidth: CGFloat, trailingWidth: CGFloat
    ) -> HorizontalEdge? {
        if velocity < -flickVelocity { return open != .leading && trailingWidth > 0 ? .trailing : nil }
        if velocity > flickVelocity { return open != .trailing && leadingWidth > 0 ? .leading : nil }
        if trailingWidth > 0, offset < -trailingWidth / 2 { return .trailing }
        if leadingWidth > 0, offset > leadingWidth / 2 { return .leading }
        return nil
    }

    /// The offset to draw for a drag at `offset`: none toward an edge with no actions, and only
    /// a little of any drag past the edge's full width.
    package static func shown(offset: CGFloat, leadingWidth: CGFloat, trailingWidth: CGFloat) -> CGFloat {
        let width = offset >= 0 ? leadingWidth : trailingWidth
        let distance = abs(offset)
        let drawn = distance <= width ? distance : width + (distance - width) * overshootResistance
        return width > 0 ? (offset >= 0 ? drawn : -drawn) : 0
    }
}
