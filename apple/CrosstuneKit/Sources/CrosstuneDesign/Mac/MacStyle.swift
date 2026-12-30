#if os(macOS)
    import AppKit
    import SwiftUI

    /// The Mac app's type and spacing tokens.
    public enum MacStyle {
        // SF Pro at fixed sizes: a Mac view never takes a SwiftUI text style, whose sizes follow
        // the system's own scale.
        public static let body = Font.system(size: bodySize)
        public static let secondary = Font.system(size: 11)
        public static let label = Font.system(size: 12, weight: .medium)
        public static let chip = Font.system(size: 12, weight: .medium)
        public static let sectionHeading = Font.system(size: 15, weight: .semibold)
        /// A line under a headline, a step above body text.
        public static let lead = Font.system(size: 15)
        /// The chevron trailing a row that opens or pushes, a step lighter than its text.
        public static let rowChevron = Font.system(size: 11, weight: .semibold)
        public static let sheetTitle = Font.system(size: sheetTitleSize, weight: .bold)
        /// The title a form names its subject with, typed straight under the sheet's title and a
        /// step below it.
        public static let formTitle = Font.system(size: formTitleSize, weight: .semibold)
        public static let columnTitle = Font.system(size: columnTitleSize, weight: .bold)
        public static let pageTitle = Font.system(size: pageTitleSize, weight: .bold)
        public static let readout = Font.system(size: 20, weight: .semibold).monospacedDigit()
        public static let timer = Font.system(size: 64, weight: .light).monospacedDigit()
        /// The symbol over what an area for dropped files says.
        public static let dropAreaSymbol = Font.system(size: 36)

        nonisolated public static let bodySize: CGFloat = 13
        public static let sheetTitleSize: CGFloat = 20
        public static let formTitleSize: CGFloat = 18
        public static let columnTitleSize: CGFloat = 26
        public static let pageTitleSize: CGFloat = 34
        public static let columnTitleTracking: CGFloat = -0.4
        public static let pageTitleTracking: CGFloat = -0.7
        public static let timerTracking: CGFloat = -1

        public static let rowHeight = MacControl.rowMinHeight
        public static let badgeHeight: CGFloat = 18
        /// The corners of a row's hover tint where the row sits on the page background, not in a
        /// list.
        public static let rowRadius = MacControl.radius
        public static let sidebarRowHeight: CGFloat = 28
        /// A column's header line: its count and sort.
        public static let headerRowHeight: CGFloat = 28
        public static let paneControlHeight = MacControl.regularHeight
        /// The width every glyph-only pane control shares.
        public static let paneIconWidth: CGFloat = 36
        /// A small control's height, a step below the pane bar's so the bar stays the column's
        /// chrome: a filter control, a section heading's control, a row's own control, and a
        /// group's heading line.
        public static let smallControlHeight = MacControl.smallHeight
        /// The least height a media row takes.
        public static let mediaRowMinHeight: CGFloat = 28
        /// How far a link line in a media row takes clicks above its text: to just short of the
        /// middle of the line above, whose own clicks open the row.
        package static let mediaLinkReachAbove: CGFloat = 8
        public static let pageMaxWidth: CGFloat = 680
        public static let pageMargin: CGFloat = 32
        public static let sectionGap: CGFloat = 28
        public static let headingGap: CGFloat = 8
        public static let dockHeight: CGFloat = 48
        /// The frame of the inline transport's play glyph, which fits the dock's glyph slot.
        public static let dockPlayFrame: CGFloat = 28
        /// The dock's inset from the column's edges and around what grows above its bar.
        public static let dockInset: CGFloat = 16
        /// The Now Playing panel's column: its width as it opens, and how far the person can
        /// resize it.
        public static let nowPlayingPanelWidth = PageStyle.nowPlayingPanelWidth
        public static let nowPlayingPanelMinWidth: CGFloat = 280
        public static let nowPlayingPanelMaxWidth: CGFloat = 400
        public static let undoBannerHeight: CGFloat = 36
        /// The frame of the feature transport's play glyph.
        public static let transportPlayFrame: CGFloat = 48
        /// The width of each player tool button, so the tool row keeps one spacing and sits
        /// centered under the transport as one group rather than spreading across the pane.
        public static let toolButtonWidth: CGFloat = 72
        /// The width of the steps that stand beside what a sheet asks for.
        public static let guideWidth: CGFloat = 260
        /// The width of the package names beside a license. It holds the longest name on one
        /// line, also next to a scroll bar that always shows.
        public static let packageListWidth: CGFloat = 220
        public static let recordPanelWidth: CGFloat = 360
        public static let stopDiameter: CGFloat = 72
        /// The inset around a sheet's content, as Mac sheets lay out.
        public static let sheetMargin: CGFloat = 20
        /// Puts a sidebar status row's glyph under the Catalog row's name, the row it narrows.
        public static let sidebarStatusIndent: CGFloat = 21
        /// How far the inset list style draws its selection in from a column's edges.
        public static let selectionInset: CGFloat = 10
        /// Where every column's title and the tune page's title set their first baseline: this
        /// far below the pane bar, whatever the title's size, so the titles line up across the
        /// columns.
        public static let columnTitleBaseline: CGFloat = 38

        /// What holds a title, and how far below the pane bar its own content already starts.
        package enum TitleContainer {
            /// A column's inset list, which adds its own room above the first row.
            case insetList
            /// A column's plain list.
            case plainList
            /// A page's scroll view, which adds nothing.
            case page

            package var top: CGFloat {
                switch self {
                case .insetList: 9.5
                case .plainList: 0
                case .page: 0
                }
            }
        }

        /// The room above a bold title of `size` points in `container` that sets its first
        /// baseline on ``columnTitleBaseline``.
        package static func titleTop(size: CGFloat, container: TitleContainer) -> CGFloat {
            columnTitleBaseline - NSFont.systemFont(ofSize: size, weight: .bold).ascender - container.top
        }

        /// A row above a column's tunes, such as its title or filters. The inset list style adds
        /// its own side padding, so the row starts where the tune rows do.
        public static func columnRowInsets(top: CGFloat = 0, bottom: CGFloat = 0) -> EdgeInsets {
            EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0)
        }

        /// The row under a column title that the filter row or the selection bar holds: one
        /// height and one offset under the title on every column, so entering selection never
        /// moves the rows.
        public static let columnBarHeight: CGFloat = paneControlHeight
        public static let columnBarInsets = columnRowInsets(top: 8, bottom: 2)
    }

    /// How a ``MacGlass`` surface draws. Reduce Transparency or Increase Contrast wins over
    /// everything, so an opaque fill draws even where glass is off; otherwise glass, or a thick
    /// material where glass cannot be drawn.
    package enum MacGlassMode: Equatable {
        case opaque
        case glass
        case material

        package init(reduceTransparency: Bool, increasedContrast: Bool, drawsGlass: Bool) {
            if reduceTransparency || increasedContrast {
                self = .opaque
            } else {
                self = drawsGlass ? .glass : .material
            }
        }
    }

    /// Liquid Glass in `shape`, drawn as ``MacGlassMode`` resolves.
    package struct MacGlass<S: Shape>: ViewModifier {
        package let shape: S

        @Environment(\.drawsGlass) private var drawsGlass
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @Environment(\.colorSchemeContrast) private var contrast

        package func body(content: Content) -> some View {
            switch MacGlassMode(
                reduceTransparency: reduceTransparency, increasedContrast: contrast == .increased,
                drawsGlass: drawsGlass)
            {
            // The sidebar's surface, so floating chrome reads as the pane it sits over.
            case .opaque:
                content.background(Palette.surface, in: shape)
            case .glass:
                content.glassEffect(.regular.interactive(), in: shape)
            case .material:
                content.background(.thickMaterial, in: shape)
            }
        }
    }

    extension View {
        package func macGlass(in shape: some Shape) -> some View {
            modifier(MacGlass(shape: shape))
        }

        /// A content column's list, drawn over the column's background. The inset style draws the
        /// selection as a soft highlight inset from the column's edges; the plain style runs it
        /// edge to edge.
        package func macColumnList() -> some View {
            listStyle(.inset)
                .scrollContentBackground(.hidden)
        }
    }

#endif
