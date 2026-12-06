import SwiftUI

/// How the walkthrough fits its window and text size.
enum WalkthroughLayout {
    /// How far to scale a drawing `content` tall so it fits `room`: never up, and down only as far
    /// as it must. A drawing not yet measured draws at its own size.
    static func fitScale(content: CGFloat, room: CGFloat) -> CGFloat {
        guard content > 0, room > 0 else { return 1 }
        return min(1, room / content)
    }

    /// The space between the walkthrough's content and the window's sides. It stays fixed at
    /// every text size, so a long word keeps the most room it can.
    static let margin: CGFloat = 24

    /// The widest the walkthrough's and the signed-out page's column grows, so a wide window
    /// keeps the lines short enough to read.
    static let columnMaxWidth: CGFloat = 480

    #if os(macOS)
        /// The iPhone-sized box each illustration lays out in on the Mac, so the Mac draws the
        /// iPhone page's drawing and then grows it as one piece.
        static let macDrawingSize = CGSize(width: 345, height: 440)
        /// The most a Mac illustration grows, so a large window leaves its spare room empty
        /// rather than drawing the illustration over most of it.
        static let macDrawingMaxScale: CGFloat = 1.3

        /// The space between the edge of the card the drawing sits on and the drawing.
        static let macCardPadding: CGFloat = 24
        /// The corner radius of the card the drawing sits on.
        static let macCardCornerRadius: CGFloat = 20
        /// The card at its largest: the drawing at ``macDrawingMaxScale`` and the card's padding.
        static let macCardMaxSize = CGSize(
            width: macDrawingSize.width * macDrawingMaxScale + 2 * macCardPadding,
            height: macDrawingSize.height * macDrawingMaxScale + 2 * macCardPadding
        )

        /// The narrowest and widest the headline and body beside the drawing get, so a line of
        /// body text stays readable and never gives its room to the drawing.
        static let macTextColumnMinWidth: CGFloat = 260
        static let macTextColumnMaxWidth: CGFloat = 360
        /// The space between the drawing's card and the text beside it.
        static let macPageGap: CGFloat = 56
        /// The widest the whole page grows, so a large window leaves its spare room empty
        /// rather than pulling the drawing and the text apart.
        static let macPageMaxWidth: CGFloat = 960

        /// The side of the tinted tile each feature's symbol sits in on the start page, and its
        /// corner radius.
        static let macFeatureTileSize: CGFloat = 36
        static let macFeatureTileCornerRadius: CGFloat = 8
        /// The space between the start page's feature columns and rows.
        static let macFeatureColumnGap: CGFloat = 32
        static let macFeatureRowGap: CGFloat = 28

        /// The height of the control bar along the bottom of the Mac walkthrough's window.
        static let macControlBarHeight: CGFloat = 72
        /// The space between the control bar's buttons and between its regions.
        static let macControlBarGap: CGFloat = 8
        /// The narrowest a large page button gets, such as Back, Continue, and Start, so the
        /// buttons beside each other match and a short word still reads as the main action.
        static let macPrimaryButtonMinWidth: CGFloat = 120

        /// The smallest the Mac walkthrough and signed-out windows get. The width holds the
        /// drawing and the text side by side, so the page never stacks. The height holds the
        /// drawing at its own size above the control bar. Below this height the page scrolls
        /// above the bar, which never scrolls.
        static let macMinimumWindowSize = CGSize(width: 780, height: 620)

        /// How far to grow or shrink the Mac drawing so it fits `room`, up to
        /// ``macDrawingMaxScale``. A room not yet measured draws the drawing at its own size.
        static func macDrawingScale(room: CGSize) -> CGFloat {
            guard room.width > 0, room.height > 0 else { return 1 }
            return min(macDrawingMaxScale, room.width / macDrawingSize.width, room.height / macDrawingSize.height)
        }
    #endif

    /// The brand mark's height at the default text size on the walkthrough's opening screen and
    /// the signed-out page, large enough to read as the brand over the headline.
    static let welcomeMarkHeight: CGFloat = 72

    /// The least height an illustration keeps, below which its drawing no longer reads.
    static let illustrationMinHeight: CGFloat = 240
    /// The most height an illustration takes, so a tall window leaves its spare height empty
    /// rather than stretching the drawing's box.
    static let illustrationMaxHeight: CGFloat = 520
    /// The most height the walkthrough's column takes at regular width, such as on an iPad, so
    /// the page stays one block centered in a tall window.
    static let columnMaxHeightRegular: CGFloat = 860

    /// The widest the walkthrough's page column grows. On the Mac it holds the drawing and the
    /// text side by side.
    static var walkthroughColumnMaxWidth: CGFloat {
        #if os(macOS)
            macPageMaxWidth
        #else
            columnMaxWidth
        #endif
    }

    /// The most height the walkthrough's page column takes. On iOS only a regular width at a
    /// non-accessibility text size limits it, so accessibility text sizes take whatever height
    /// they need and the buttons stay reachable.
    static func columnMaxHeight(isRegularWidth: Bool, isAccessibilityTextSize: Bool) -> CGFloat {
        #if os(iOS)
            isRegularWidth && !isAccessibilityTextSize ? columnMaxHeightRegular : .infinity
        #else
            columnMaxHeightRegular
        #endif
    }
    /// The corner radius of the tune's card, which the pages from the filters on carry across.
    static let cardCornerRadius: CGFloat = 24
    /// The corner radius of a panel inside the tune's card, such as its links or a tile.
    static let cardPanelCornerRadius: CGFloat = 16
    /// The corner radius of the drawn sheet of music on the card's scan tile.
    static let scanSheetCornerRadius: CGFloat = 6
    /// The height of the drawings on the card's scan and lyrics tiles.
    static let tileDrawingHeight: CGFloat = 64
    /// How far, in degrees, the drawn sheet of music sits turned on its tile.
    static let scanSheetTilt: Double = -2
    /// How far above its bottom edge a list illustration starts fading out.
    static let listFadeHeight: CGFloat = 96

    /// The drawn recorder's live waveform height.
    static let liveWaveformHeight: CGFloat = 80
    /// The drawn record button's ring width, and its red dot's diameter at rest.
    static let recordRingWidth: CGFloat = 4
    static let recordDotDiameter: CGFloat = 58
    /// The red square the record button's dot becomes while recording, and its corner radius.
    static let stopSquareSize: CGFloat = 28
    static let stopSquareCornerRadius: CGFloat = 6
    /// The saved recording row's play disc and its small waveform's height.
    static let playDiscSize: CGFloat = 36
    static let savedWaveformHeight: CGFloat = 18
    /// The width of each bar in the saved row's waveform, thinner than the live waveform's.
    static let savedWaveformBarWidth: CGFloat = 2
    /// The drawn map's height, and the corner radius of the place label over it.
    static let mapHeight: CGFloat = 130
    static let mapLabelCornerRadius: CGFloat = 10
    /// The map pin's size, and the ring that pulses under it.
    static let pinSize = CGSize(width: 30, height: 38)
    static let pinRingSize: CGFloat = 24
    /// A player chip's initials disc, and the linked tune's check disc.
    static let playerDiscSize: CGFloat = 24
    static let checkDiscSize: CGFloat = 22
    /// The width of the linked tune row's outline once chosen.
    static let chosenOutlineWidth: CGFloat = 1.5
    /// The width of the linked tune's check mark stroke.
    static let checkStrokeWidth: CGFloat = 1.8
    /// The corner radius of the linked tune row.
    static let linkedTuneCornerRadius: CGFloat = 12

    /// The practice player's waveform height, and the widest each of its bars draws.
    static let practiceWaveformHeight: CGFloat = 76
    static let practiceWaveformBarWidth: CGFloat = 4
    /// How far the loop's bracket and the playhead reach past the waveform's top and bottom.
    static let loopBracketOverhang: CGFloat = 6
    static let practicePlayheadOverhang: CGFloat = 8
    /// The width of the loop bracket's edges, and its corner radius.
    static let loopBracketEdgeWidth: CGFloat = 3
    static let loopBracketCornerRadius: CGFloat = 6
    /// The width of the drawn playhead line.
    static let practicePlayheadWidth: CGFloat = 2
    /// The drawn speed slider's track height and its thumb's diameter.
    static let sliderTrackHeight: CGFloat = 4
    static let sliderThumbSize: CGFloat = 20
    /// The drawn pitch stepper's minus and plus discs.
    static let stepperDiscSize: CGFloat = 30
}
