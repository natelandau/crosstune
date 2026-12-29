import SwiftUI

/// The type and spacing a document page (a tune, a recording) draws with. The Mac uses fixed
/// point sizes; iPhone uses text styles so type follows Dynamic Type.
package enum PageStyle {
    #if os(macOS)
        package static let body = MacStyle.body
        /// A line under a headline, larger than the details under it.
        package static let lead = MacStyle.lead
        package static let secondary = MacStyle.secondary
        package static let sectionHeading = MacStyle.sectionHeading
        /// The space above a group's heading in a list of recordings.
        package static let groupHeadingTop: CGFloat = 8
        /// Read only through `pageTitleFont()`, which shrinks it in a compact width.
        fileprivate static let pageTitle = MacStyle.pageTitle
        package static let pageTitleTracking = MacStyle.pageTitleTracking
        package static let sectionGap = MacStyle.sectionGap
        package static let headingGap = MacStyle.headingGap
        package static let smallControlHeight = MacStyle.smallControlHeight
        /// The point size of a row's action glyph.
        package static let rowGlyphSize = MacStyle.bodySize
        /// The action glyph's point size in a media row, which always holds at least two lines.
        package static let mediaRowGlyphSize: CGFloat = 20
        /// The tile that marks a media row as a recording or a link, as wide as an icon button.
        package static let mediaKindIconSize = MacButtonStyle.Size.small.iconDiameter
        /// A pointer needs no hit area past a control's drawn edge.
        package static let minTarget: CGFloat = 0
        package static let pullDownChevron = Font.system(size: 9, weight: .semibold)
        package static let popoverArrowEdge = Edge.bottom
        package static let keyPopoverWidth: CGFloat = 280
        package static let pageMargin = MacStyle.pageMargin
        package static let pageMaxWidth = MacStyle.pageMaxWidth
        /// A window has no bar title over the page, so a page with no title of its own heads itself.
        package static let pageHeadsItself = true
        /// How far below its place a page's title starts as the page arrives.
        package static let titleRise: CGFloat = 6
        /// The Mac allows only a few signature moments, so its filters and handles stay still.
        package static let animatesPhoneMotion = false
        package static let headingControlHeight = MacButtonStyle.Size.small.iconDiameter
        /// A Mac sheet keeps its actions in its form, with the platform's own buttons.
        package static let pinsSheetActions = false
        /// An attribute row on the tune page, a list row's height with a list row's rounded tint.
        package static let attributeRowHeight = MacStyle.rowHeight
        package static let attributeRowRadius = MacStyle.rowRadius
        /// A surface on the page: a card, the notes field, or the start card's outline.
        package static let surfaceRadius = MacForm.cardRadius
        package static let attributesCardRadius = surfaceRadius
        package static let startCardPadding: CGFloat = 16
        /// Where an attributes card's row text starts from the card's edge.
        package static let attributesCardInset = MacForm.textInset
        /// A line of text that acts as a button, such as a group's label that opens its tune.
        package static let lineButtonHeight = MacStyle.smallControlHeight
        /// The label over one group of rows.
        package static let groupLabel = MacStyle.secondary.weight(.semibold)
        /// A list's count and sort line.
        package static let listHeaderHeight = MacStyle.headerRowHeight
        package static let listHeaderInsets = MacStyle.columnRowInsets()
        /// A tune page's property button: the Mac chip's type and inset, in an outlined capsule.
        package static let propertyButtonFont = MacStyle.chip
        package static let propertyButtonPadding = MacChip.Size.standalone.horizontalPadding
    #else
        package static let body = Font.body
        package static let lead = Font.body
        package static let secondary = Font.subheadline
        package static let sectionHeading = Font.title3.weight(.semibold)
        package static let groupHeadingTop: CGFloat = 0
        /// Read only through `pageTitleFont()`, which shrinks it in a compact width.
        fileprivate static let pageTitle = Font.largeTitle.bold()
        package static let pageTitleTracking: CGFloat = 0
        package static let sectionGap: CGFloat = 28
        package static let headingGap: CGFloat = 8
        package static let smallControlHeight: CGFloat = 32
        package static let rowGlyphSize: CGFloat = 24
        package static let mediaRowGlyphSize: CGFloat = 24
        package static let mediaKindIconSize = smallControlHeight
        package static let minTarget = minimumTapTarget
        package static let pullDownChevron = Font.caption2.weight(.semibold)
        /// The popover opens below its control, where a phone has the most room.
        package static let popoverArrowEdge = Edge.top
        /// Wide enough for a first line of five key chips: Any, ?, A, Bb, C/G.
        package static let keyPopoverWidth: CGFloat = 300
        package static let pageMargin: CGFloat = 20
        package static let pageMaxWidth: CGFloat = 680
        /// The navigation bar carries the title of a pushed page.
        package static let pageHeadsItself = false
        /// The pushed page arrives by its own transition, so its title needs no rise.
        package static let titleRise: CGFloat = 0
        package static let animatesPhoneMotion = true
        /// A heading control's frame is its whole hit area, since a menu takes taps only there.
        package static let headingControlHeight = minimumTapTarget
        /// A sheet's actions pin to its bottom edge, a full-width primary over centered
        /// secondaries, and Close is the system close button.
        package static let pinsSheetActions = true
        package static let attributeRowHeight = minimumTapTarget
        package static let attributeRowRadius: CGFloat = 8
        package static let surfaceRadius: CGFloat = 12
        package static let attributesCardRadius = surfaceRadius
        package static let startCardPadding: CGFloat = 20
        package static let attributesCardInset: CGFloat = 16
        package static let lineButtonHeight = minimumTapTarget
        package static let groupLabel = Font.footnote.bold()
        package static let listHeaderHeight = minimumTapTarget
        package static let listHeaderInsets = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
        /// A tune page's property button: the chip's type and inset, in an outlined capsule.
        package static let propertyButtonFont = Font.subheadline.weight(.medium)
        package static let propertyButtonPadding: CGFloat = 12
    #endif

    /// The narrowest text, such as a title or a search field, gets beside trailing controls
    /// before the controls move under it, so it never wraps a word or two to a line.
    package static let textBesideControlsMinWidth: CGFloat = 140
    /// The cap of a page whose cards sit in two columns, wider than ``pageMaxWidth``.
    package static let pageWideMaxWidth: CGFloat = 1080
    /// The narrowest a column of cards on a wide page reads at before the cards stack in one
    /// column, at the default text size.
    package static let cardColumnMinWidth: CGFloat = 320
    /// The widest a card that floats over a page's body grows.
    package static let overlayCardMaxWidth: CGFloat = 480
    /// The widest the text of a page that asks one question grows.
    package static let questionMaxWidth: CGFloat = 500
    /// The dashed outline of an empty control that offers to add a value, such as a property
    /// button with no value or a dashed add button.
    package static let dashedOutline = StrokeStyle(lineWidth: 1.5, dash: [4, 3])
    /// The status dot beside a status word.
    package static let statusDotSize: CGFloat = 8
    /// The symbol of a page that says that something is done, at the default text size.
    package static let doneSymbolSize: CGFloat = 48
    /// The tile with the symbol of a source in a row, at the default text size.
    package static let sourceTileSize: CGFloat = 40
    /// The tile over the text of a source's own page, at the default text size.
    package static let largeSourceTileSize: CGFloat = 72
    /// The most a name editor's list of every name, or of the matches, shows before it
    /// scrolls, at the default text size.
    package static let nameSuggestionsMaxHeight: CGFloat = 264

    /// The content width from which a tune page's parts take their wide layout: wider than an
    /// iPhone's page in portrait, narrower than an iPad's detail page at regular width.
    package static let tunePageWideMinWidth: CGFloat = 440

    /// The space between a media row's kind tile and its title.
    package static let mediaKindIconGap: CGFloat = 12
    /// The narrowest column of a page's grid of details, label over value, before the grid
    /// takes one fewer column.
    package static let detailsGridMinColumnWidth: CGFloat = 180

    /// The space between lines of tokens drawn at ``smallControlHeight``: at least `base`, and
    /// enough that their hit areas, reaching to ``minTarget``, meet without overlapping.
    package static func tokenLineGap(_ base: CGFloat) -> CGFloat {
        max(base, minTarget - smallControlHeight)
    }
}

extension View {
    /// The page title's font and tracking. Use it for every title that heads a page, so they
    /// all share one size.
    package func pageTitleFont() -> some View {
        modifier(PageTitleFont())
    }
}

/// The page title, a size smaller in a compact width, where the large title wraps most tune
/// and list names beside a page's other header content.
private struct PageTitleFont: ViewModifier {
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    func body(content: Content) -> some View {
        content.font(font).tracking(PageStyle.pageTitleTracking)
    }

    private var font: Font {
        #if os(iOS)
            sizeClass == .compact ? Font.title.bold() : PageStyle.pageTitle
        #else
            PageStyle.pageTitle
        #endif
    }
}

extension PageStyle {
    /// The Now Playing panel's width beside the page on a wide iPad and the Mac, the web's too.
    package static let nowPlayingPanelWidth: CGFloat = 320
    /// The narrowest the detail page gets beside the Now Playing panel: the iPad's content
    /// column's least width, so the page a row opens still reads as a page rather than a strip.
    package static let nowPlayingDetailMinWidth: CGFloat = 320
}
