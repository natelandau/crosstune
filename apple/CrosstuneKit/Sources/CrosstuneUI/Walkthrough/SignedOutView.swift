import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import SwiftUI

/// The signed-out page, after the walkthrough has been seen: the mark, a
/// headline and body for `reason`, Sign in and Use without an account, and an
/// unnamed notice with Review for each kind of folder this device kept. Each
/// showing asks whether an account this device kept a folder for was deleted.
public struct SignedOutView: View {
    private let reason: SignedOutReason

    @Environment(\.analytics) private var analytics
    @Environment(AccountSession.self) private var session: AccountSession?

    /// The kept folders the page lists in place of the session's, for the sample screens.
    private var sampleKeptAccounts: [KeptAccounts.Account]?

    public init(reason: SignedOutReason) {
        self.reason = reason
    }

    #if DEBUG
        /// Lists `keptAccounts` without a session, for the sample screens. Review asks no owner.
        init(reason: SignedOutReason, keptAccounts: [KeptAccounts.Account]) {
            self.reason = reason
            sampleKeptAccounts = keptAccounts
        }
    #endif

    public var body: some View {
        SignedOutPage(reason: reason, session: session, analytics: analytics, sampleKeptAccounts: sampleKeptAccounts)
            .screenView(.welcome)
    }
}

/// One centered column that rises in piece by piece.
private struct SignedOutPage: View {
    let reason: SignedOutReason
    let session: AccountSession?
    /// Kept from the first init for as long as the page is on screen.
    @State private var model: SignedOutModel
    @State private var kept: KeptDataNotices

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.spacing) private var spacing
    /// Whether the pieces under the headline have risen in. Under Reduce Motion they fade in
    /// place.
    @State private var entered = false

    init(
        reason: SignedOutReason, session: AccountSession?, analytics: AnalyticsClient,
        sampleKeptAccounts: [KeptAccounts.Account]? = nil
    ) {
        self.reason = reason
        self.session = session
        _model = State(initialValue: SignedOutModel(analytics: analytics) { session?.start() })
        _kept = State(
            initialValue: KeptDataNotices(
                list: {
                    if let sampleKeptAccounts { return sampleKeptAccounts }
                    return await session?.keptAccounts() ?? []
                },
                confirmOwner: { await session?.confirmDeviceOwner(reason: $0) ?? false }))
    }

    var body: some View {
        CenteredColumnPage {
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
                    primaryButton(WalkthroughCopy.signIn, action: model.signIn)
                    secondaryButton(SignedOutCopy.useWithoutAccount, action: model.useWithoutAccount)
                }
                ForEach(kept.notices, id: \.self) { notice in
                    KeptDataNoticeView(notice: notice, notices: kept)
                        .modifier(rise(4))
                }
            }
        }
        .walkthroughWindow()
        .onAppear { entered = true }
        .task { await model.shown() }
        .task {
            await kept.refresh()
            await session?.checkKeptAccounts()
            await kept.refresh()
        }
        .sheet(item: $model.authMode, content: SignInSheet.init)
        .sheet(item: $kept.review, onDismiss: { Task { await kept.refresh() } }, content: review)
    }

    /// What Review shows once the device owner check passed. Without a session nothing was kept.
    @ViewBuilder
    private func review(_ review: KeptDataReview) -> some View {
        if let session {
            switch review {
            case .keptWork(let userIDs):
                KeptWorkReview(session: session, userIDs: userIDs) { kept.review = nil }
            case .deletedAccount(let userID):
                AccountDeletedScreen(
                    session: session, userID: userID, onDeleted: { kept.review = nil },
                    onClose: { kept.review = nil }, isSheet: true)
            }
        }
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

#Preview("Returning") {
    SignedOutView(reason: .returning)
}
