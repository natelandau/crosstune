import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import SwiftUI

/// The first-run walkthrough, for a signed-out device that has not seen it.
/// Start opens the app with no account, and Sign in opens Clerk's flow.
public struct WalkthroughView: View {
    private let history: WalkthroughHistory

    @Environment(\.analytics) private var analytics
    @Environment(AccountSession.self) private var session: AccountSession?

    /// `history` records the walkthrough as seen on Start.
    public init(history: WalkthroughHistory) {
        self.history = history
    }

    public var body: some View {
        WalkthroughFrame(analytics: analytics, history: history) { [session] in session?.start() }
            .screenView(.welcome)
    }
}

#Preview("Walkthrough") {
    WalkthroughView(history: WalkthroughHistory(defaults: UserDefaults()))
}
