import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import Observation
import SwiftUI

/// How the walkthrough fits Dynamic Type.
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

    /// The welcome screen's mark height at the default text size, large enough to read as the
    /// brand over the headline.
    static let welcomeMarkHeight: CGFloat = 72

    /// The least height an illustration keeps, below which its drawing no longer reads.
    static let illustrationMinHeight: CGFloat = 240
    /// The most height an illustration takes, so a tall window leaves its spare height empty
    /// rather than stretching the drawing's box.
    static let illustrationMaxHeight: CGFloat = 520
    /// The most height the walkthrough's column takes at regular width, such as on an iPad, so
    /// the page stays one block centered in a tall window.
    static let columnMaxHeightRegular: CGFloat = 860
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

/// The `matchedGeometryEffect` ids the walkthrough's pages share in their card namespace.
enum WalkthroughGeometryID {
    /// The sample tune list, carried from the opening page to the filters.
    static let list = "list"
    /// The followed tune's card, from the end of the filters to the practice page.
    static let card = "card"

    /// The card's id for a drawn card fill, or an id no other page uses until the fill is
    /// measured. An unmeasured fill has no frame yet, and joining the card's group then pulls the
    /// arriving card through a frame the size of the window.
    static func card(isMeasured: Bool) -> String {
        isMeasured ? card : "card.unmeasured"
    }
}

extension WalkthroughPage {
    var analyticsName: WalkthroughPageName {
        switch self {
        case .opening: .catalog
        case .keyAndTuning: .keyAndTuning
        case .everything: .tune
        case .recording: .recording
        case .practice: .practice
        case .start: .start
        }
    }
}

/// Which walkthrough page shows, what each control does, and what the walkthrough reports.
@MainActor
@Observable
final class WalkthroughModel {
    /// What the walkthrough shows: the welcome screen, which opens it and is not a page itself,
    /// then the pages.
    enum Step: Equatable {
        case welcome
        case page
    }

    private(set) var pager = WalkthroughPager()
    private(set) var step = Step.welcome
    /// Whether the last page change went back, so the frame cross-fades rather than carrying the
    /// illustration forward.
    private(set) var movedBack = false
    /// Clerk's flow, while it is open over the walkthrough.
    var authMode: AuthMode?
    /// The start page's account offer, which is the welcome screen's. No store is open before
    /// someone signs in or starts, so it reports its showing once for this walkthrough rather
    /// than once for the device.
    let offer: AccountOfferModel

    private let analytics: AnalyticsClient
    private let history: WalkthroughHistory
    private let startWithoutAccount: () -> Void
    private let pause: @MainActor (Duration) async -> Bool
    private var reportedFirstPage = false

    /// - Parameters:
    ///   - pause: Waits out the welcome screen, false when cancelled first. Tests pass one that
    ///     returns at once.
    ///   - start: Opens the app with no account.
    init(
        analytics: AnalyticsClient, history: WalkthroughHistory,
        pause: @escaping @MainActor (Duration) async -> Bool = motionPause(for:),
        start: @escaping () -> Void
    ) {
        self.pause = pause
        self.analytics = analytics
        offer = AccountOfferModel(place: .welcome, analytics: analytics, store: nil)
        self.history = history
        startWithoutAccount = start
    }

    var page: WalkthroughPage { pager.current }

    var showsSkip: Bool {
        switch step {
        case .welcome: false
        case .page: page.showsSkip
        }
    }

    /// Report the first page once it has landed after the welcome screen, and only once.
    func appeared() {
        switch step {
        case .welcome:
            return
        case .page:
            guard !reportedFirstPage else { return }
            reportedFirstPage = true
            analytics.send(.walkthroughPageViewed(page: page.analyticsName))
        }
    }

    /// Wait while the welcome screen shows. True once it should give way to the first page;
    /// false when it is not showing or the wait was cancelled.
    func holdWelcome() async -> Bool {
        switch step {
        case .welcome: await pause(Motion.welcomeShowing)
        case .page: false
        }
    }

    /// Replace the welcome screen with the first page. The page reports itself through
    /// ``appeared()`` once it lands.
    func endWelcome() {
        switch step {
        case .welcome: step = .page
        case .page: break
        }
    }

    /// Report the account offer once the start page is on screen, whether it opened there or was
    /// paged to.
    func pageShown() async {
        guard page == .start else { return }
        await offer.shown()
    }

    func next() {
        move(back: false) { $0.next() }
    }

    func previous() {
        move(back: true) { $0.previous() }
    }

    /// Open the app with no account from a page before the start page. The account offer is
    /// never answered, because a skipped page never showed it.
    func skip() {
        guard showsSkip else { return }
        analytics.send(.walkthroughSkipped(page: page.analyticsName))
        openApp()
    }

    /// Open the app with no account. The session's change of phase replaces the walkthrough.
    func start() {
        offer.answered(.notNow)
        openApp()
    }

    /// Open Clerk's sign-in. The walkthrough counts as seen only once the sign-in completes, so
    /// closing the sheet leaves it to show again.
    func signIn() {
        analytics.send(.walkthroughSignInChosen(page: page.analyticsName))
        authMode = .signIn
    }

    private func openApp() {
        history.markSeen()
        startWithoutAccount()
    }

    private func move(back: Bool, _ change: (inout WalkthroughPager) -> Void) {
        guard case .page = step else { return }
        let before = pager.current
        change(&pager)
        guard pager.current != before else { return }
        movedBack = back
        analytics.send(.walkthroughPageViewed(page: page.analyticsName))
    }
}
