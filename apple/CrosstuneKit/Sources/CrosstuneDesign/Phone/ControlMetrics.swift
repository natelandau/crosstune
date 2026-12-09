import SwiftUI

/// The size a button is drawn at.
package enum ButtonSize: Equatable, Sendable {
    case compact, regular, large, text
}

/// The drawn sizes and corner radii every iPhone control reads.
package enum ControlMetrics {
    package static let compactHeight: CGFloat = 32
    package static let regularHeight: CGFloat = 40
    package static let largeHeight: CGFloat = 50
    package static let rowHeight: CGFloat = 44
    package static let tabHeight: CGFloat = 52
    /// The touch frame of the play button of a feature transport.
    package static let featurePlayFrame: CGFloat = 72
    /// The touch frame of the play button of a transport in a bar.
    package static let inlinePlayFrame: CGFloat = 32
    /// Glyph sizes of a transport: play leads, the 15-second skips are slightly smaller, and
    /// previous and next tune are clearly smaller.
    package static let featurePlayGlyph: CGFloat = 44
    package static let featureSkipGlyph: CGFloat = 36
    package static let featureTrackGlyph: CGFloat = 24
    package static let inlinePlayGlyph: CGFloat = 22
    package static let inlineSkipGlyph: CGFloat = 20
    package static let inlineTrackGlyph: CGFloat = 14
    package static let recordDiameter: CGFloat = 80
    package static let containerRadius: CGFloat = 12
    /// A chip's ring in its own color, around its capsule.
    package static let chipRingWidth: CGFloat = 1.5
    /// How far a text button draws its words in from its sides at the default text size.
    package static let textButtonInset: CGFloat = 12
    /// How far a touch moves before it drags a handle or a span rather than tapping.
    package static let dragThreshold: Double = 8
    package static let pressedOpacity: Double = 0.6
    /// The pressed dim of a tile, such as the key tile.
    package static let tilePressedOpacity: Double = 0.7
    package static let disabledSurfaceOpacity: Double = 0.5

    /// Nil for a large button, which spans the full width.
    package static func minWidth(_ size: ButtonSize) -> CGFloat? {
        switch size {
        case .compact: 60
        case .regular: 80
        case .large: nil
        case .text: 44
        }
    }
}
