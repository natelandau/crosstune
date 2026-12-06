import CrosstuneAnalytics
import CrosstuneAuth
import Observation

/// What the signed-out page's buttons do and what the page reports.
@MainActor
@Observable
final class SignedOutModel {
    /// Clerk's flow, while it is open over the page.
    var authMode: AuthMode?

    /// No store is open while signed out, so the offer reports its showing once for this page
    /// rather than once for the device.
    @ObservationIgnored private let offer: AccountOfferModel
    @ObservationIgnored private let startWithoutAccount: () -> Void

    /// - Parameter start: Opens the app with no account.
    init(analytics: AnalyticsClient, start: @escaping () -> Void) {
        offer = AccountOfferModel(place: .signedOut, analytics: analytics, store: nil)
        startWithoutAccount = start
    }

    /// Report the account offer once, however often the page appears again, such as after the
    /// sign-in sheet closes.
    func shown() async {
        await offer.shown()
    }

    /// Open Clerk's sign-in. A completed sign-in changes the session's phase, which replaces
    /// the page.
    func signIn() {
        offer.answered(.signIn)
        authMode = .signIn
    }

    /// Open the app with no account. The session's change of phase replaces the page.
    func useWithoutAccount() {
        offer.answered(.notNow)
        startWithoutAccount()
    }
}
