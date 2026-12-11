import CrosstuneDesign
import SwiftUI

/// The iPad's layout tokens: the proportions and sizes its screens share.
public enum PadStyle {
    /// A scan thumbnail's height on a regular-width tune page.
    public static let scanThumbnailHeight: CGFloat = 180
    /// The content column's share of a tab's width: half, so the list and the page it opens
    /// split the tab evenly.
    public static let contentColumnShare: CGFloat = 0.5
    /// The narrowest the content column gets, so a tune row still reads in a small window.
    public static let contentColumnMinWidth: CGFloat = 320

    /// The content column's width in a tab `width` wide.
    public static func contentColumnWidth(in width: CGFloat) -> CGFloat {
        max(width * contentColumnShare, contentColumnMinWidth)
    }

    /// The Now Playing panel's width beside the page.
    public static let nowPlayingPanelWidth = PageStyle.nowPlayingPanelWidth
    /// The narrowest the detail page gets beside the Now Playing panel.
    public static let nowPlayingDetailMinWidth = PageStyle.nowPlayingDetailMinWidth

    /// Whether the Now Playing panel fits in `room`, the width beside the sidebar: only where the
    /// detail page, once the panel and the content column take their widths, keeps
    /// ``nowPlayingDetailMinWidth``. Elsewhere the bar opens the full player.
    public static func nowPlayingPanelFits(room: CGFloat) -> Bool {
        let columns = room - nowPlayingPanelWidth
        return columns - contentColumnWidth(in: columns) >= nowPlayingDetailMinWidth
    }

    /// The bottom bar's height, Record and the player alike.
    public static let bottomBarHeight: CGFloat = 52
    /// The widest the bottom bar grows once the player joins Record: room for Record, previous,
    /// play, next, shuffle, repeat, the panel button, and Close, with about 400 points left for
    /// the title and a recording's scrubber. The bar is never wider than the window less its side
    /// margins, so a narrower window gives it that width.
    public static let bottomBarMaxWidth: CGFloat = 880
    /// The least room between the bottom bar and the window's sides.
    public static let bottomBarSideMargin: CGFloat = 16
    /// The room on each side of Record's dot and name inside the capsule.
    public static let bottomBarRecordPadding: CGFloat = 20
    /// The gap between Record's dot and its name.
    public static let bottomBarRecordSpacing: CGFloat = 8
    /// How far the divider between Record and the player stops short of the capsule's top and
    /// bottom.
    public static let bottomBarDividerInset: CGFloat = 10
    /// The text sizes the bottom bar scales through; its height is fixed, so larger text would spill out.
    public static let bottomBarTextSizes = ...DynamicTypeSize.accessibility1
    /// The gap below the bottom bar and between it and the last row above.
    public static let bottomBarInset: CGFloat = 8
    /// The room every column leaves under its last row for the bottom bar.
    public static let bottomBarClearance: CGFloat = bottomBarHeight + 2 * bottomBarInset

    /// The room a column leaves under its last row, none while the bottom bar is gone.
    public static func bottomBarClearance(bottomBarShown: Bool) -> CGFloat {
        bottomBarShown ? bottomBarClearance : 0
    }
}
