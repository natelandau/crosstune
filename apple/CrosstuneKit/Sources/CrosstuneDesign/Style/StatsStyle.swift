import SwiftUI

/// The tints the stats page draws from a stats data color. Each is the measure's own color made
/// lighter, so it changes with the measure and adds no color of its own.
package enum StatsStyle {
    /// The square behind a section's or a measure's icon.
    package static func iconSquare(_ color: Color) -> Color { color.opacity(0.16) }

    /// The fill under a sparkline.
    package static func sparklineFill(_ color: Color) -> Color { color.opacity(0.18) }

    /// The chosen measure chip's fill, under its ring and a label in the normal text color.
    package static func chosenChip(_ color: Color) -> Color { color.opacity(0.16) }

    /// A highlight card's fill: its color thinned over the page.
    package static func highlightCard(_ color: Color) -> Color { color.opacity(0.15) }

    /// A heatmap day after the period's end, shown for the calendar's shape and never chosen.
    package static let afterEndOpacity: Double = 0.4

    /// A bar that is not the selected one, while one is.
    package static func unselectedBar(_ color: Color) -> Color { color.opacity(0.3) }
}
