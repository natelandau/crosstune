import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneDiagnostics
import CrosstuneStore
import GRDB
import SwiftUI

/// What the device store holds that decides whether a list shows an account offer as a row: the
/// catalog's, once it holds enough tunes, and the Recordings reminder, once a subscriber who
/// chose Not now after the purchase has recorded several more.
struct AccountOfferRows: Equatable, Sendable {
    /// The tunes the catalog holds before its row shows.
    static let catalogTuneCount = 10
    /// The recordings, past the count at Not now after the purchase, before the reminder shows.
    static let reminderRecordingCount = 5

    var tunes = 0
    var recordings = 0
    var catalogOfferAnswered = false
    /// The recordings the device held when the person chose Not now after the purchase, nil
    /// until they did.
    var afterPurchaseDeclinedAt: Int?
    var recordingsReminderAnswered = false

    /// Whether the catalog shows its row: from the tenth tune until the person chooses Not now,
    /// and never over the results of a search.
    func showsCatalogOffer(query: String) -> Bool {
        !catalogOfferAnswered && tunes >= Self.catalogTuneCount
            && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether Recordings shows the reminder: for a subscriber, from the fifth recording past
    /// the count at Not now after the purchase, until the person answers it.
    func showsRecordingsReminder(isPremium: Bool) -> Bool {
        guard isPremium, !recordingsReminderAnswered, let declinedAt = afterPurchaseDeclinedAt else { return false }
        return recordings >= declinedAt + Self.reminderRecordingCount
    }

    nonisolated static func fetch(_ db: Database) throws -> Self {
        let catalogOfferAnswered = try MetaKey.catalogOfferAnswered.value(in: db, as: Bool.self) ?? false
        let recordingsReminderAnswered = try MetaKey.recordingsReminderAnswered.value(in: db, as: Bool.self) ?? false
        // Neither row shows again, so the counts go unread and a write to their tables wakes no
        // live query.
        if catalogOfferAnswered, recordingsReminderAnswered {
            return Self(catalogOfferAnswered: true, recordingsReminderAnswered: true)
        }
        return Self(
            tunes: try UserTune.liveCount(db),
            recordings: try Recording.liveCount(db),
            catalogOfferAnswered: catalogOfferAnswered,
            afterPurchaseDeclinedAt: try MetaKey.afterPurchaseOfferDeclinedAt.value(in: db, as: Int.self),
            recordingsReminderAnswered: recordingsReminderAnswered)
    }

    /// The rows' state as the device store changes, nil for an account's store, which offers none.
    @MainActor static func live(_ store: CrosstuneStore) -> LiveQuery<AccountOfferRows?>? {
        guard store.isDevice else { return nil }
        return LiveQuery(store, initial: nil) { try fetch($0) }
    }

    /// Sets `key`, an offer's answered mark, from a view's button so the offer stays away for good,
    /// reporting a failure rather than dropping it.
    @MainActor static func save(_ key: MetaKey, in store: CrosstuneStore?, diagnostics: DiagnosticsClient) {
        guard let store else { return }
        Task {
            do {
                try await store.setMeta(key, to: true)
            } catch {
                diagnostics.report(error, area: .account)
            }
        }
    }
}

/// An account offer as a row of a list, never a pop-up: its title and body over Create account
/// and Not now. Create account opens the sign-up; the caller decides which answer keeps it away.
struct AccountOfferRow: View {
    /// How a list closes the gap an answered offer row leaves: the screen's state motion, or a
    /// fade under Reduce Motion.
    static func dismissAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? Motion.reducedFade : Motion.stateChange(phone: Motion.spring, reduceMotion: false)
    }

    let accountOffer: AccountOffer
    /// Runs on Not now, and on Create account once the sign-up closes, so the row stays put while
    /// the sign-up it presents is open.
    let answered: (AccountOfferAnswer) -> Void

    @Environment(\.analytics) private var analytics
    @Environment(\.store) private var store
    @Environment(\.diagnostics) private var diagnostics
    @State private var model: AccountOfferModel?
    #if os(macOS)
        @State private var showsSignUp = false
    #else
        @Environment(\.openShellSheet) private var openShellSheet
    #endif

    var body: some View {
        content
            .padding(PageStyle.startCardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tintedCard(cornerRadius: PageStyle.surfaceRadius)
            .task(id: accountOffer.place) {
                let made = AccountOfferModel(
                    place: accountOffer.place, analytics: analytics, store: store, diagnostics: diagnostics)
                model = made
                await made.shown()
            }
            #if os(macOS)
                .sheet(
                    isPresented: $showsSignUp, onDismiss: { answered(.create) },
                    content: { SignInSheet(mode: .signUp) })
            #endif
    }

    private var content: some View {
        AccountOfferLayout(
            firstTitle: AccountOffer.createAccount, firstAction: create,
            secondTitle: AccountOffer.notNow, secondAction: decline
        ) {
            words
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(accountOffer.title)
                .font(PageStyle.body.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(accountOffer.body)
                .font(PageStyle.secondary)
                .foregroundStyle(.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func create() {
        model?.answered(.create)
        #if os(macOS)
            showsSignUp = true
        #else
            openShellSheet?(.signIn(.signUp)) { answered(.create) }
        #endif
    }

    private func decline() {
        model?.answered(.notNow)
        answered(.notNow)
    }
}
