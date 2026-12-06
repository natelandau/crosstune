import SwiftUI

/// Turns the scroll events of one two-finger trackpad gesture into at most one page change, so
/// a sideways swipe pages as a swipe does on iPhone and iPad.
struct HorizontalSwipeTracker {
    enum Direction: Sendable {
        case forward, back
    }

    enum Phase: Sendable {
        case began, changed, ended
    }

    /// How far, in points, the fingers travel sideways before a gesture pages. Far enough that a
    /// vertical scroll's sideways drift never pages; short enough that a quick flick does.
    static let threshold: Double = 50
    /// How many times its vertical travel a gesture's sideways travel must be to page, so a
    /// scroll that drifts sideways past ``threshold`` still scrolls rather than pages.
    static let sidewaysRatio: Double = 1.5

    private var travelX = 0.0
    private var travelY = 0.0
    private var paged = false

    /// Add one scroll event to the gesture, and return the direction to page the first time its
    /// sideways travel passes ``threshold`` and is at least ``sidewaysRatio`` times its vertical
    /// travel. `deltaX` is the fingers' movement, negative when they move left, which pages
    /// forward.
    mutating func scrolled(deltaX: Double, deltaY: Double, phase: Phase) -> Direction? {
        if phase == .began {
            travelX = 0
            travelY = 0
            paged = false
        }
        travelX += deltaX
        travelY += deltaY
        guard !paged, abs(travelX) >= Self.threshold,
            abs(travelX) >= abs(travelY) * Self.sidewaysRatio
        else {
            return nil
        }
        paged = true
        return travelX < 0 ? .forward : .back
    }
}
