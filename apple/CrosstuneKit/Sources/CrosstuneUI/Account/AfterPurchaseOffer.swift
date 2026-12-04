import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import CrosstuneDiagnostics
import CrosstuneStore
import CrosstuneVocabulary
import SwiftUI

/// The offer to create an account, shown once right after a purchase with no account, since
/// that person now pays for recordings kept only on this device. Full screen on iPhone and iPad,
/// a sheet on the Mac, with the three sign-up buttons and Not now.
struct AfterPurchaseOffer: View {
    static let title = "You're on Premium. Now set up syncing across all devices."
    static let message = AccountOffer.syncBody

    /// Under the sign-up buttons, naming `device`.
    static func untilThen(_ device: DeviceFamily) -> String {
        "Until then, your recordings are only on this \(device.name)."
    }

    static let offer = AccountOffer(place: .afterPurchase, title: title, body: message)

    /// Remembers how many recordings the device holds as the person chooses Not now, so the
    /// Recordings reminder can count on from there.
    static func declined(in store: CrosstuneStore) async throws {
        try await store.write { writer in
            try writer.setMeta(.afterPurchaseOfferDeclinedAt, to: try Recording.liveCount(writer.db))
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.analytics) private var analytics
    @Environment(\.diagnostics) private var diagnostics
    @Environment(\.store) private var store
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(\.spacing) private var spacing
    @State private var model: AccountOfferModel?
    @State private var flow: SignUpFlow

    /// - Parameter signUp: Runs Apple's and Google's flows, replaced in previews.
    init(signUp: NativeSignUp = .live) {
        _flow = State(initialValue: SignUpFlow(signUp: signUp))
    }

    var body: some View {
        content
            .task {
                let made = AccountOfferModel(offer: Self.offer, analytics: analytics)
                model = made
                flow.started = { [made] _ in made.answered(.create) }
                made.shown()
            }
            .sheet(item: $flow.authMode) { mode in
                SignInSheet(mode: mode)
            }
            // A sign-up that lands leaves the device catalog, and this offer with it.
            .onChange(of: session?.isDevice) { if session?.isDevice == false { dismiss() } }
    }

    private func notNow() {
        model?.answered(.notNow)
        dismiss()
        guard let store, store.isDevice else { return }
        Task { [diagnostics] in
            do {
                try await Self.declined(in: store)
            } catch {
                diagnostics.report(error, area: .account)
            }
        }
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
            MacSheet(
                title: Self.title, style: .notice, size: .fitted(.standard),
                cancel: .cancel(AccountOffer.notNow) { notNow() }, primary: nil, escape: { notNow() }
            ) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(Self.message)
                        .font(MacStyle.body)
                        .foregroundStyle(Palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    SignUpButtons(flow: flow)
                    Text(Self.untilThen(.current))
                        .font(MacStyle.secondary)
                        .foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .shellSheet()
        #else
            ScrollView {
                VStack(alignment: .leading, spacing: spacing(16)) {
                    Text(Self.title)
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Self.message)
                        .fixedSize(horizontal: false, vertical: true)
                    SignUpButtons(flow: flow)
                    Text(Self.untilThen(.current))
                        .font(.subheadline)
                        .foregroundStyle(.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(AccountOffer.notNow) { notNow() }
                        .buttonStyle(.text)
                        .frame(minHeight: minimumTapTarget)
                        .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: 480, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, spacing(32))
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .pageBackground()
        #endif
    }
}
