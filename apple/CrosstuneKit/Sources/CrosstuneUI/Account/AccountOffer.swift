import CrosstuneAnalytics
import CrosstuneDesign
import Observation
import SwiftUI

/// What the offer to create an account says and where it was made, for a person with no account
/// who reaches something only an account can do.
struct AccountOffer: Identifiable, Equatable {
    let place: AccountOfferPlace
    let title: String
    let body: String

    var id: AccountOfferPlace { place }

    static let createAccount = "Create account"
    static let notNow = "Not now"

    static let saveAudioTitle = "Save audio with a free account"
    static let saveAudioBody = "The audio is downloaded and kept by Crosstune's server, so saving it needs an account."

    /// Save audio from a link, which the server does, so it needs an account.
    static let saveAudio = AccountOffer(place: .saveAudio, title: saveAudioTitle, body: saveAudioBody)
}

/// Reports to analytics that an offer appeared and how it was answered, once each.
@MainActor
@Observable
final class AccountOfferModel {
    let offer: AccountOffer
    private let analytics: AnalyticsClient
    @ObservationIgnored private var hasShown = false
    @ObservationIgnored private var hasAnswered = false

    init(offer: AccountOffer, analytics: AnalyticsClient) {
        self.offer = offer
        self.analytics = analytics
    }

    /// Sends `account_offer_shown`, the first time only.
    func shown() {
        guard !hasShown else { return }
        hasShown = true
        analytics.send(.accountOfferShown(place: offer.place))
    }

    /// Sends `account_offer_answered` for the first answer only. A swipe or close that chose
    /// neither button is `.dismissed`.
    func answered(_ answer: AccountOfferAnswer) {
        guard !hasAnswered else { return }
        hasAnswered = true
        analytics.send(.accountOfferAnswered(place: offer.place, answer: answer))
    }
}

/// The offer to create an account, with Create account and Not now.
struct AccountOfferSheet: View {
    let accountOffer: AccountOffer
    /// Runs after the sheet closes, when the person chose Create account.
    let createAccount: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.analytics) private var analytics
    @State private var model: AccountOfferModel?

    var body: some View {
        content
            .task {
                let made = AccountOfferModel(offer: accountOffer, analytics: analytics)
                model = made
                made.shown()
            }
            // A swipe down or a close that chose neither button.
            .onDisappear { model?.answered(.dismissed) }
    }

    private func choose(_ answer: AccountOfferAnswer) {
        model?.answered(answer)
        dismiss()
        if answer == .create { createAccount() }
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
            MacSheet(
                title: accountOffer.title, size: .fitted(.standard),
                cancel: MacSheetAction(AccountOffer.notNow, role: .secondary, isDefault: false) { choose(.notNow) },
                primary: MacSheetAction(AccountOffer.createAccount) { choose(.create) },
                escape: { choose(.notNow) }
            ) {
                Text(accountOffer.body)
                    .font(MacStyle.body)
                    .foregroundStyle(Palette.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .shellSheet()
        #else
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(accountOffer.title)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(accountOffer.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .sheetActions {
                Button(AccountOffer.createAccount) { choose(.create) }
                    .keyboardShortcut(.defaultAction)
            } secondary: {
                Button(AccountOffer.notNow) { choose(.notNow) }
            }
            .presentationDetents([.medium])
            .shellSheet()
        #endif
    }
}
