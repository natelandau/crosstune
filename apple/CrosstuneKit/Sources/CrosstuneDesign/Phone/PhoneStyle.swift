import SwiftUI

/// The iPhone's own sizes and timings.
public enum PhoneStyle {
    /// The width of a list beside its map on a phone held sideways, in the `width` clear of the
    /// sensor housing.
    public static func sidewaysListWidth(in width: CGFloat) -> CGFloat { (width * 0.455).rounded() }

    /// How far the controls over a map sit from a sideways phone's trailing safe area, which keeps
    /// `safeArea` clear. Less than 0 beside a sensor housing, whose place in the middle of the edge
    /// they are above, so they go into the corner.
    public static func sidewaysControlInset(safeArea: CGFloat) -> CGFloat {
        safeArea > 0 ? 24 - safeArea : Spacing.rowSideInset
    }

    /// The widest a line of lyrics runs, so a long line stays easy to follow across.
    public static let lyricsMaxWidth: CGFloat = 600
    /// How far a horizontal drag must travel to skip.
    public static let swipeSkipThreshold: CGFloat = 60
    /// How long a new recording stays highlighted.
    public static let newRecordingHighlight: Duration = .milliseconds(1500)
}
