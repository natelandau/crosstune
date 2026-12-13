import CoreGraphics

/// The side of a row whose actions a swipe reveals: `leading` on a swipe right, `trailing` on a
/// swipe left.
package enum SwipeEdge: Hashable, Sendable {
    case leading, trailing
}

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

    /// Whether a drag that has moved by `translation` is a swipe rather than a scroll.
    package static func begins(translation: CGSize) -> Bool {
        abs(translation.width) > abs(translation.height)
    }

    /// Where a row rests after a release at `offset`, moving at `velocity`: the edge whose
    /// actions stay shown, or nil when the row closes. A positive offset shows the leading edge.
    package static func resting(
        offset: CGFloat, velocity: CGFloat, leadingWidth: CGFloat, trailingWidth: CGFloat
    ) -> SwipeEdge? {
        let edge: SwipeEdge = offset >= 0 ? .leading : .trailing
        let width = edge == .leading ? leadingWidth : trailingWidth
        guard width > 0 else { return nil }
        // Velocity toward the open side is positive.
        let opening = edge == .leading ? velocity : -velocity
        if opening > flickVelocity { return edge }
        if opening < -flickVelocity { return nil }
        return abs(offset) > width / 2 ? edge : nil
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
