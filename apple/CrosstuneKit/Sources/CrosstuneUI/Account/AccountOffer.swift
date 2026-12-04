import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneVocabulary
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

    static let catalogTitle = "Your tunes on every device"
    static let recordingsTitle = "Your recordings on every device"
    static let syncBody = "Create a free account to sync your tunes and recordings across all your devices and the web."

    /// The catalog row's body, naming the devices other than `device`.
    static func catalogBody(for device: DeviceFamily) -> String {
        "Create a free account to open your catalog on \(otherDevices(for: device))."
    }

    /// The devices other than `device`, then the web, as the offers list them.
    static func otherDevices(for device: DeviceFamily) -> String {
        switch device {
        case .phone: "your iPad, your Mac, and the web"
        case .pad: "your iPhone, your Mac, and the web"
        case .mac: "your iPhone, your iPad, and the web"
        }
    }

    /// Beside the Recordings count with no account, which opens ``recordingsCount``.
    static func onlyOnThisDevice(_ device: DeviceFamily) -> String {
        "Only on this \(device.name)"
    }

    /// The row in the catalog, once it holds enough tunes to be worth having everywhere.
    static func catalogRow(for device: DeviceFamily) -> AccountOffer {
        AccountOffer(place: .catalogRow, title: catalogTitle, body: catalogBody(for: device))
    }

    /// Opened from "Only on this iPhone" beside the Recordings count.
    static let recordingsCount = AccountOffer(place: .recordingsCount, title: recordingsTitle, body: syncBody)

    /// The row in Recordings for a subscriber who chose Not now after the purchase.
    static let recordingsReminder = AccountOffer(
        place: .recordingsReminder, title: recordingsTitle, body: syncBody)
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

/// Presents `offer` while it is set, then, when the person chose Create account, the sign-up
/// once the offer has gone, so the two sheets never stack.
struct AccountOfferSheets: ViewModifier {
    @Binding var offer: AccountOffer?

    @State private var opensSignUp = false
    @State private var showsSignUp = false

    func body(content: Content) -> some View {
        content
            .sheet(
                item: $offer,
                onDismiss: {
                    showsSignUp = opensSignUp
                    opensSignUp = false
                }
            ) { offer in
                AccountOfferSheet(accountOffer: offer) { opensSignUp = true }
            }
            .sheet(isPresented: $showsSignUp) { SignInSheet(mode: .signUp) }
    }
}
