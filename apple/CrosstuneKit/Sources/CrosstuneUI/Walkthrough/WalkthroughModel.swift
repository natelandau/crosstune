import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import Observation
import SwiftUI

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

    var showsBack: Bool {
        switch step {
        case .welcome: false
        case .page: page.showsBack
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

    /// Jump to `page`, as a page dot does. A jump to an earlier page reads as a move back.
    func show(_ page: WalkthroughPage) {
        move(back: page.rawValue < self.page.rawValue) { $0.current = page }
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
