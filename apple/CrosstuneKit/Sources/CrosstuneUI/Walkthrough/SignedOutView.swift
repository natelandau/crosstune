import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import SwiftUI

/// The signed-out page, after the walkthrough has been seen: the mark, a
/// headline and body for `reason`, and Sign in and Use without an account.
public struct SignedOutView: View {
    private let reason: SignedOutReason

    @Environment(\.analytics) private var analytics
    @Environment(AccountSession.self) private var session: AccountSession?

    public init(reason: SignedOutReason) {
        self.reason = reason
    }

    public var body: some View {
        SignedOutPage(reason: reason, analytics: analytics) { [session] in session?.start() }
            .screenView(.welcome)
    }
}

/// One centered column that rises in piece by piece. It scrolls when the text size leaves it
/// taller than the window, so the buttons stay reachable.
private struct SignedOutPage: View {
    let reason: SignedOutReason
    /// Kept from the first init for as long as the page is on screen.
    @State private var model: SignedOutModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.spacing) private var spacing
    /// Whether the pieces under the headline have risen in. Under Reduce Motion they fade in
    /// place.
    @State private var entered = false

    /// - Parameter start: Opens the app with no account.
    init(reason: SignedOutReason, analytics: AnalyticsClient, start: @escaping () -> Void) {
        self.reason = reason
        _model = State(initialValue: SignedOutModel(analytics: analytics, start: start))
    }

    var body: some View {
        GeometryReader { window in
            ScrollView {
                VStack(spacing: spacing(24)) {
                    VStack(spacing: spacing(12)) {
                        BrandMarkHeader(headline: SignedOutCopy.headline(for: reason))
                        Text(SignedOutCopy.body(for: reason))
                            .font(.platform(.body))
                            .foregroundStyle(.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .modifier(rise(2))
                    }
                    VStack(spacing: spacing.stackGap) {
                        if reason.leadsWithSignIn {
                            primaryButton(WalkthroughCopy.signIn, action: model.signIn)
                            secondaryButton(SignedOutCopy.useWithoutAccount, action: model.useWithoutAccount)
                        } else {
                            primaryButton(SignedOutCopy.useWithoutAccount, action: model.useWithoutAccount)
                            secondaryButton(WalkthroughCopy.signIn, action: model.signIn)
                        }
                    }
                }
                .frame(maxWidth: WalkthroughLayout.columnMaxWidth)
                .padding(.horizontal, WalkthroughLayout.margin)
                .padding(.vertical, spacing(16))
                .frame(maxWidth: .infinity, minHeight: window.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .pageBackground()
        .walkthroughWindow()
        .onAppear { entered = true }
        .task { await model.shown() }
        // A deletion reported after the session ended turns this page into the deleted one in
        // place, where VoiceOver would not read the change on its own.
        .onChange(of: reason, initial: true) {
            if reason == .accountDeleted {
                AccessibilityNotification.Announcement(SignedOutCopy.body(for: reason)).post()
            }
        }
        .sheet(item: $model.authMode, content: SignInSheet.init)
    }

    /// The filled button, whose label takes the Mac's page button width, matching the
    /// walkthrough's Continue.
    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).walkthroughPrimaryButtonWidth() }
            .buttonStyle(.filled)
            .controlSize(.large)
            .walkthroughDefaultAction()
            .modifier(rise(3))
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.text)
            .modifier(rise(4))
    }

    private func rise(_ order: Int) -> SampleRise {
        SampleRise(order: order, isShown: entered, reduceMotion: reduceMotion)
    }
}

#Preview("Signed out") {
    SignedOutView(reason: .signedOut)
}

#Preview("Account deleted") {
    SignedOutView(reason: .accountDeleted)
}

#Preview("Returning") {
    SignedOutView(reason: .returning)
}
