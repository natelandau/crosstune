import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneDiagnostics
import CrosstuneStore
import CrosstuneVocabulary
import Observation
import SwiftUI

/// What the offer to create an account says and where it was made, for a person with no account
/// who reaches something only an account can do.
struct AccountOffer: Identifiable, Equatable {
    let place: AccountOfferPlace
    let title: String
    let body: String
    /// A second paragraph under the body, nil for an offer that has none.
    var detail: String?

    var id: AccountOfferPlace { place }

    /// The body, then the detail when there is one.
    var paragraphs: [String] { [body] + (detail.map { [$0] } ?? []) }

    static let createAccount = "Create Account"
    static let notNow = "Not Now"

    static let saveArchiveRecordingTitle = "Save Audio with a Free Account"
    static let saveArchiveRecordingBody =
        "The audio is downloaded and kept by Crosstune's server, so saving it needs an account."

    /// Save audio from a link, which the server does, so it needs an account.
    static let saveArchiveRecording = AccountOffer(
        place: .saveArchiveRecording, title: saveArchiveRecordingTitle, body: saveArchiveRecordingBody)

    static let catalogTitle = "Your Tunes on Every Device"
    static let recordingsTitle = "Your Recordings on Every Device"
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

    /// Beside the Recordings count with no account, which opens ``recordingsOnDevice(for:)``.
    static func onlyOnThisDevice(_ device: DeviceFamily) -> String {
        "Only on This \(device.name)"
    }

    /// The row in the catalog, once it holds enough tunes to be worth having everywhere.
    static func catalog(for device: DeviceFamily) -> AccountOffer {
        AccountOffer(place: .catalog, title: catalogTitle, body: catalogBody(for: device))
    }

    /// The Recordings offer's second paragraph: what is lost with `device` without an account.
    static func recordingsRisk(_ device: DeviceFamily) -> String {
        "Without an account, your tunes and recordings live only on this \(device.name). If you lose it or set up "
            + "a new one, they don't come with you. An account keeps a copy for you."
    }

    /// Opened from "Only on this iPhone" beside the Recordings count.
    static func recordingsOnDevice(for device: DeviceFamily) -> AccountOffer {
        AccountOffer(
            place: .recordingsOnDevice, title: recordingsTitle, body: syncBody, detail: recordingsRisk(device))
    }

    /// The row in Recordings for a subscriber who chose Not now after the purchase.
    static let recordingsReminder = AccountOffer(
        place: .recordings, title: recordingsTitle, body: syncBody)
}

/// Reports to analytics that an offer appeared and how it was answered. An offer counts as shown
/// once per place on the device, however often it draws, so the funnel counts people, not visits.
@MainActor
@Observable
final class AccountOfferModel {
    let place: AccountOfferPlace
    private let analytics: AnalyticsClient
    private let store: CrosstuneStore?
    private let diagnostics: DiagnosticsClient
    @ObservationIgnored private var hasShown = false
    @ObservationIgnored private var hasAnswered = false

    /// - Parameter store: The device store, which remembers the places already shown. Nil
    ///   remembers them for this model only.
    init(
        place: AccountOfferPlace, analytics: AnalyticsClient, store: CrosstuneStore?,
        diagnostics: DiagnosticsClient = .noop
    ) {
        self.place = place
        self.analytics = analytics
        self.store = store
        self.diagnostics = diagnostics
    }

    /// Sends `account_offer_shown`, the first time this place shows on the device only.
    func shown() async {
        guard !hasShown else { return }
        hasShown = true
        if let store, store.isDevice {
            let place = place
            do {
                let isFirst = try await store.write { writer in
                    var places = try writer.meta(.accountOffersShown, as: [String].self) ?? []
                    guard !places.contains(place.rawValue) else { return false }
                    places.append(place.rawValue)
                    try writer.setMeta(.accountOffersShown, to: places)
                    return true
                }
                guard isFirst else { return }
            } catch {
                diagnostics.report(error, area: .account)
                return
            }
        }
        analytics.send(.accountOfferShown(place: place))
    }

    /// Sends `account_offer_answered` for the first answer only. A swipe or close that chose
    /// neither button is `.dismissed`.
    func answered(_ answer: AccountOfferAnswer) {
        guard !hasAnswered else { return }
        hasAnswered = true
        analytics.send(.accountOfferAnswered(place: place, answer: answer))
    }
}

/// The offer to create an account, with Create account and Not now.
struct AccountOfferSheet: View {
    let accountOffer: AccountOffer
    /// Runs after the sheet closes, when the person chose Create account.
    let createAccount: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.analytics) private var analytics
    @Environment(\.store) private var store
    @Environment(\.diagnostics) private var diagnostics
    @State private var model: AccountOfferModel?

    var body: some View {
        content
            .task {
                let made = AccountOfferModel(
                    place: accountOffer.place, analytics: analytics, store: store, diagnostics: diagnostics)
                model = made
                await made.shown()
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
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(accountOffer.paragraphs, id: \.self) { paragraph in
                        Text(paragraph)
                            .font(MacStyle.body)
                            .foregroundStyle(Palette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .shellSheet()
        #else
            SheetPage(title: accountOffer.title) {
                ForEach(accountOffer.paragraphs, id: \.self) { paragraph in
                    Text(paragraph)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .sheetActions {
                Button(AccountOffer.createAccount) { choose(.create) }
                    .keyboardShortcut(.defaultAction)
            } secondary: {
                Button(AccountOffer.notNow) { choose(.notNow) }
            }
            .presentationDetents([.medium, .large])
            .shellSheet()
        #endif
    }
}

/// Presents `offer` while it is set, then, when the person chose Create account, the sign-up
/// once the offer has gone, so the two sheets never stack.
struct AccountOfferSheets: ViewModifier {
    @Binding var offer: AccountOffer?

    @State private var opensSignUp = false
    #if os(macOS)
        @State private var showsSignUp = false
    #else
        @Environment(\.openShellSheet) private var openShellSheet
    #endif

    func body(content: Content) -> some View {
        content
            .sheet(item: $offer, onDismiss: offerClosed) { offer in
                AccountOfferSheet(accountOffer: offer) { opensSignUp = true }
            }
            #if os(macOS)
                .sheet(isPresented: $showsSignUp) { SignInSheet(mode: .signUp) }
            #endif
    }

    private func offerClosed() {
        guard opensSignUp else { return }
        opensSignUp = false
        #if os(macOS)
            showsSignUp = true
        #else
            openShellSheet?(.signIn(.signUp))
        #endif
    }
}
