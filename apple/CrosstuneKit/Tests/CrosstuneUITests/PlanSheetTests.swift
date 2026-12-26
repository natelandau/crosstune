import CrosstuneAnalytics
import CrosstuneBilling
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import SwiftUI
import Testing

@testable import CrosstuneUI

private let offers = [
    PurchaseOffer(period: .annual, price: "A$1", amount: 49.99),
    PurchaseOffer(period: .monthly, price: "M$1", amount: 4.99),
]

private let day: TimeInterval = 86_400
private let instant = noon.date
private let portal = URL(string: "https://billing.example.com/portal")!

private let band = PremiumSubject(recordingID: "rec-1")

/// An account that holds `count` recordings, on a plan that plays five unless `limit` says otherwise.
private func holding(_ count: Int, limit: Int? = 5) -> PlayingRecordings {
    .from(acceptedRecordings(count), limit: limit)
}

struct ContextCase: Sendable, CustomTestStringConvertible {
    var reason: PremiumReason = .recordings
    var hadPremium = false
    let playing: PlayingRecordings
    var subject: PremiumSubject?
    let title: String
    let body: String
    var action: PlanContextAction?

    var testDescription: String {
        "\(reason) \(hadPremium) \(playing.counted) \(subject?.recordingID ?? "no subject")"
    }
}

private let contextCases: [ContextCase] = [
    ContextCase(
        hadPremium: true, playing: holding(12), title: PlanText.lapsedPremiumTitle, body: PlanText.overLimitBody(5, 12),
        action: .exportAll),
    ContextCase(
        hadPremium: true, playing: holding(12), subject: band, title: PlanText.lapsedPremiumTitle,
        body: PlanText.overLimitBody(5, 12), action: .exportRecording(id: band.recordingID)),
    ContextCase(
        playing: holding(5), title: PlanText.premiumRecordingsTitle, body: PlanText.atLimitBody(5), action: .exportAll),
    ContextCase(
        playing: holding(4), title: PlanText.premiumRecordingsTitle, body: PlanText.premiumPitch, action: .exportAll),
    ContextCase(playing: holding(0), title: PlanText.premiumRecordingsTitle, body: PlanText.premiumPitch),
    // A Premium plan, or one not read yet, has no limit to name.
    ContextCase(
        playing: holding(12, limit: nil), title: PlanText.premiumRecordingsTitle, body: PlanText.premiumPitch,
        action: .exportAll),
    ContextCase(
        reason: .plan, hadPremium: true, playing: holding(5), title: PlanText.premiumPlanTitle,
        body: PlanText.premiumPitch),
]

@MainActor
@Suite struct PlanSheetTests {
    private let root = TemporaryRoot()
    private let sink = RecordingAnalyticsSink()

    @Test func aPlanNotReadYetIsNotPurchasable() {
        #expect(PlanSheet.sale(plan: .unknown, offers: .ready(offers), line: nil) == .notPurchasable)
    }

    @Test(arguments: contextCases) func theContextFollowsTheReasonAndTheAccountsHistory(_ row: ContextCase) {
        let context = PlanContext.make(
            reason: row.reason, hadPremium: row.hadPremium, playing: row.playing, subject: row.subject)
        #expect(context.title == row.title)
        #expect(context.body == row.body)
        #expect(context.action == row.action)
    }

    @Test func theContextFollowsTheSubjectWhileTheSheetShows() async throws {
        let store = try root.open()
        try await storeAcceptedRecordings(store, count: 2)
        let subject = PremiumSubject(recordingID: "r1")
        let query = PlanContext.liveSubject(subject, in: store)
        try await eventually { query.value == subject }

        // Deleted while the sheet shows: the action falls back to everything the account holds.
        try await store.write { writer in try writer.tombstone(Recording.self, id: "r1", at: noon) }
        try await eventually { query.value == nil }
    }

    @Test func theComparisonListsWhatEachPlanHolds() {
        let rows = PlanSheet.comparison(recordingLimit: 8)
        #expect(
            rows.map(\.free) == [
                .included, .included, .included, .included, .included, .included, .value("8"),
                .value(PlanText.storageFree),
            ])
        #expect(
            rows.map(\.premium) == [
                .included, .included, .included, .included, .included, .included,
                .value(PlanText.recordingsUnlimited), .value(PlanText.storagePremium),
            ])
    }

    @Test func aRowInBothListsWearsTheSameSymbolInEach() throws {
        let comparison = Dictionary(
            uniqueKeysWithValues: PlanSheet.comparison(recordingLimit: 5).map { ($0.title, $0.symbol) })
        let included = Dictionary(uniqueKeysWithValues: PlanSheet.included.map { ($0.title, $0.symbol) })
        let recordings = try #require(comparison[PlanText.featureRecordings])
        let syncedStorage = try #require(comparison[PlanText.featureSyncedStorage])
        #expect(recordings == included[PlanText.includedRecord])
        #expect(syncedStorage == included[PlanText.includedEveryDevice])
    }

    @Test func annualCarriesTheSavingAndMonthlyDoesNot() {
        #expect(
            PlanSheet.options(offers.reversed()) == [
                .init(period: .annual, label: PlanText.periodAnnual, amount: "A$1", badge: PlanText.save(17)),
                .init(period: .monthly, label: PlanText.periodMonthly, amount: "M$1", badge: nil),
            ])
    }

    @Test func aTileShowsTheStoresAmountAndItsPeriod() {
        let options = PlanSheet.options(offers)
        #expect(options.map(\.amount) == ["A$1", "M$1"])
        #expect(options.map(\.per) == ["a year", "a month"])
        #expect(options.map(\.price) == ["A$1 a year", "M$1 a month"])
        // The store's price is shown as it formats it, spaces and all.
        let euro = PlanSheet.options([PurchaseOffer(period: .monthly, price: "4,99 €", amount: 4.99)])
        #expect(euro.map(\.amount) == ["4,99 €"])
        #expect(euro.map(\.per) == ["a month"])
    }

    @Test func oneSoldPeriodShowsOneTileAndNoSaving() {
        #expect(
            PlanSheet.options([offers[1]]) == [
                .init(period: .monthly, label: PlanText.periodMonthly, amount: "M$1", badge: nil)
            ])
        #expect(
            PlanSheet.options([offers[0]]) == [
                .init(period: .annual, label: PlanText.periodAnnual, amount: "A$1", badge: nil)
            ])
    }

    @Test func aPurchaseHoldsTheSettledLineUntilThePlanTurnsPremium() {
        let free = Plan(kind: .free)
        let sale = PlanSheet.sale(plan: free, offers: .ready(offers), line: .subscribed)
        #expect(sale == .subscribed)
        #expect(PlanSheet.outcomeLine(sale, line: .subscribed) == PlanText.subscribed)
    }

    @Test func theSheetSellsOnlyWithReadyOffers() {
        let free = Plan(kind: .free)
        #expect(PlanSheet.sale(plan: free, offers: .ready(offers), line: nil) == .choice(offers))
        #expect(PlanSheet.sale(plan: free, offers: .loading, line: nil) == .loading)
        #expect(PlanSheet.sale(plan: free, offers: .ready([]), line: nil) == .notPurchasable)
        #expect(PlanSheet.sale(plan: free, offers: nil, line: nil) == .notPurchasable)
        let comp = Plan(kind: .premium, source: .comp)
        #expect(PlanSheet.sale(plan: comp, offers: .ready(offers), line: nil) == .notPurchasable)
        #expect(PlanSheet.sale(plan: comp, offers: .unavailable, line: nil) == .notPurchasable)
        #expect(PlanSheet.sale(plan: comp, offers: .offline, line: nil) == .notPurchasable)
        #expect(PlanSheet.sale(plan: free, offers: .offline, line: nil) == .offline)
        #expect(PlanSheet.sale(plan: free, offers: .unavailable, line: nil) == .unavailable)
        // A line from an earlier try keeps the choice up for another.
        #expect(PlanSheet.sale(plan: free, offers: .ready(offers), line: .failed) == .choice(offers))
    }

    @Test func aPurchaseReplacesTheChoiceWithItsLine() {
        // The plan may turn Premium before the sheet closes; the line stays.
        let premium = Plan(kind: .premium, source: .apple)
        #expect(PlanSheet.sale(plan: premium, offers: .ready(offers), line: .subscribed) == .subscribed)
        #expect(PlanText.line(.subscribed) == PlanText.subscribed)
        #expect(PlanText.line(.pending) == PlanText.subscribePending)
        #expect(PlanText.line(.failed) == nil)
        #expect(PlanText.line(.restored) == PlanText.restored)
        #expect(PlanText.line(.nothingToRestore) == PlanText.nothingToRestore)
        #expect(PlanText.line(.otherAccount) == PlanText.otherAccount)
        #expect(PlanText.line(.restoreFailed) == nil)
    }

    @Test func aFailedTryInTheSheetIsAnAlert() {
        #expect(StoreAlert.failure(.failed) == .subscribeFailed)
        #expect(StoreAlert.failure(.restoreFailed) == .restoreFailed)
        for line: PurchaseModel.Line? in [.subscribed, .pending, .restored, .nothingToRestore, .otherAccount, nil] {
            #expect(StoreAlert.failure(line) == nil, "\(String(describing: line))")
        }
        #expect(PlanSheet.storeAlert(.choice(offers), line: .failed, unavailableDismissed: false) == .subscribeFailed)
        #expect(PlanSheet.storeAlert(.offline, line: .restoreFailed, unavailableDismissed: false) == .restoreFailed)
        #expect(PlanSheet.storeAlert(.choice(offers), line: .pending, unavailableDismissed: false) == nil)
    }

    @Test func aStoreThatCannotAnswerIsAnAlertUntilDismissed() {
        #expect(PlanSheet.storeAlert(.unavailable, line: nil, unavailableDismissed: false) == .unavailable)
        #expect(PlanSheet.storeAlert(.unavailable, line: nil, unavailableDismissed: true) == nil)
        // A failed try says its own failure first.
        #expect(PlanSheet.storeAlert(.unavailable, line: .restoreFailed, unavailableDismissed: false) == .restoreFailed)
        // Offline is a line, never an alert.
        #expect(PlanSheet.storeAlert(.offline, line: nil, unavailableDismissed: false) == nil)
        #expect(StoreAlert.unavailable.title == PlanText.subscribeUnavailableTitle)
        #expect(StoreAlert.unavailable.message == PlanText.subscribeUnavailableMessage)
    }

    /// A host that shows itself unasked, such as a page's overlay, raises no alert for a store
    /// that cannot answer, but still for a try that failed in it.
    @Test func aHostShownUnaskedAlertsOnlyForAFailedTry() {
        #expect(
            PlanSheet.storeAlert(.unavailable, line: nil, unavailableDismissed: false, alertsUnavailable: false) == nil)
        #expect(
            PlanSheet.storeAlert(.unavailable, line: .failed, unavailableDismissed: false, alertsUnavailable: false)
                == .subscribeFailed)
    }

    /// With no alert to say it, the overlay says the store cannot answer where the choice goes,
    /// and a sheet leaves it to its alert.
    @Test func anOverlaySaysTheStoreCannotAnswerInPlaceOfTheChoice() {
        let overlay = PlanPanel.Host.overlay.alertsUnavailable
        #expect(
            PlanSheet.outcomeLine(.unavailable, line: nil, alertsUnavailable: overlay)
                == PlanText.subscribeUnavailableTitle)
        #expect(
            PlanSheet.outcomeLine(.unavailable, line: .nothingToRestore, alertsUnavailable: overlay)
                == PlanText.nothingToRestore)
        let sheet = PlanPanel.Host.sheet(onClose: nil).alertsUnavailable
        #expect(PlanSheet.outcomeLine(.unavailable, line: nil, alertsUnavailable: sheet) == nil)
    }

    @Test func aRestoreSettlesTheSheetAsAPurchaseDoes() {
        // Until the sync turns the plan Premium, the sheet must not show purchase options under the restored line.
        let free = Plan(kind: .free)
        #expect(PlanSheet.sale(plan: free, offers: .ready(offers), line: .restored) == .subscribed)
        #expect(PlanSheet.sale(plan: free, offers: .unavailable, line: .restored) == .subscribed)
        let premium = Plan(kind: .premium, source: .apple)
        #expect(PlanSheet.sale(plan: premium, offers: .ready(offers), line: .restored) == .subscribed)
        #expect(PlanSheet.settledLine(.restored) == PlanText.restored)
        #expect(PlanSheet.settledLine(.subscribed) == PlanText.subscribed)
        // A restore that found nothing leaves the choice up.
        #expect(PlanSheet.sale(plan: free, offers: .ready(offers), line: .nothingToRestore) == .choice(offers))
    }

    @Test func theOutcomeLineIsTheOutcomeOrTheSettledLine() {
        #expect(PlanSheet.outcomeLine(.choice(offers), line: nil) == nil)
        #expect(PlanSheet.outcomeLine(.choice(offers), line: .pending) == PlanText.subscribePending)
        #expect(PlanSheet.outcomeLine(.choice(offers), line: .failed) == nil)
        #expect(PlanSheet.outcomeLine(.subscribed, line: .restored) == PlanText.restored)
        #expect(PlanSheet.outcomeLine(.subscribed, line: .subscribed) == PlanText.subscribed)
        #expect(PlanSheet.outcomeLine(.offline, line: nil) == PlanText.subscribeOffline)
        // A restore tried while offline says how it went in place of the offline line.
        #expect(PlanSheet.outcomeLine(.offline, line: .nothingToRestore) == PlanText.nothingToRestore)
        // The alert says the store could not answer, so no line does.
        #expect(PlanSheet.outcomeLine(.unavailable, line: nil) == nil)
        #expect(PlanSheet.outcomeLine(.unavailable, line: .nothingToRestore) == PlanText.nothingToRestore)
        #expect(PlanSheet.outcomeLine(.notPurchasable, line: nil) == nil)
        #expect(PlanSheet.outcomeLine(.notPurchasable, line: .nothingToRestore) == PlanText.nothingToRestore)
    }

    @Test func whileTheStoreAnswersSubscribesPlaceIsHeld() {
        let free = Plan(kind: .free)
        #expect(PlanSheet.sale(plan: free, offers: .loading, line: nil) == .loading)
        // Only a free plan waits for the store.
        #expect(
            PlanSheet.sale(plan: Plan(kind: .premium, source: .comp), offers: .loading, line: nil) == .notPurchasable)
        #expect(PlanSheet.sale(plan: .unknown, offers: .loading, line: nil) == .notPurchasable)
        #expect(PlanSheet.sale(plan: free, offers: .loading, line: .subscribed) == .subscribed)
        #expect(PlanSheet.outcomeLine(.loading, line: nil) == nil)
        #expect(PlanSheet.outcomeLine(.loading, line: .nothingToRestore) == PlanText.nothingToRestore)
    }

    @Test func onlyAFreePlanAsksForOffers() {
        #expect(PlanSheet.asksForOffers(Plan(kind: .free)))
        for plan in [Plan(kind: .premium, source: .trial), apple, stripe, comp, .unknown] {
            #expect(PlanSheet.asksForOffers(plan) == false)
        }
    }

    @Test func restoreShowsUntilAPurchaseSettles() {
        // Restore leaves Settings, so the sheet offers it whether or not the store sells.
        #expect(PlanSheet.offersRestore(.choice(offers)))
        #expect(PlanSheet.offersRestore(.loading))
        #expect(PlanSheet.offersRestore(.offline))
        #expect(PlanSheet.offersRestore(.unavailable))
        #expect(PlanSheet.offersRestore(.notPurchasable))
        // After a purchase, a restore could replace its line and bring Subscribe back.
        #expect(PlanSheet.offersRestore(.subscribed) == false)
    }

    /// Subscribe, its place while the store answers, and Close pin to the sheet's bottom edge;
    /// where nothing is for sale, nothing pins.
    @Test func onlyAPurchaseDecisionPins() {
        #expect(PlanSheet.pinsAction(.choice(offers), hasPurchase: true))
        #expect(PlanSheet.pinsAction(.choice(offers), hasPurchase: false) == false)
        #expect(PlanSheet.pinsAction(.loading, hasPurchase: true))
        #expect(PlanSheet.pinsAction(.loading, hasPurchase: false) == false)
        #expect(PlanSheet.pinsAction(.subscribed, hasPurchase: true))
        for sale in [PlanSheet.Sale.offline, .unavailable, .notPurchasable] {
            #expect(PlanSheet.pinsAction(sale, hasPurchase: true) == false, "\(sale)")
        }
    }

    @Test func annualIsTheDefault() {
        let model = PurchaseModel(client: FakePurchaseClient(), refresh: {}, sync: {}, analytics: sink.client)
        #expect(model.period == .annual)
        #expect(PlanSheet.options(offers.reversed()).map(\.period) == [.annual, .monthly])
        #expect(PlanSheet.chosen(.annual, in: offers) == .annual)
        // A store that sells one period has it chosen.
        #expect(PlanSheet.chosen(.annual, in: [offers[1]]) == .monthly)
    }

    @Test func theRenewalTermsFollowTheSelectedTile() {
        let offers = [
            PurchaseOffer(period: .annual, price: "$49.99", amount: 49.99),
            PurchaseOffer(period: .monthly, price: "$4.99", amount: 4.99),
        ]
        #expect(PlanSheet.chosenOffer(.annual, in: offers)?.price == "$49.99")
        #expect(PlanSheet.chosenOffer(.monthly, in: offers)?.price == "$4.99")
        #expect(PlanSheet.chosenOffer(.annual, in: [offers[1]])?.period == .monthly)
        #expect(PlanSheet.chosenOffer(.annual, in: []) == nil)
    }

    @Test func subscribeBuysTheChosenPeriod() async {
        let client = FakePurchaseClient()
        let model = PurchaseModel(client: client, refresh: {}, sync: {}, analytics: sink.client)
        await model.loadOffers()

        model.period = .monthly
        await PlanSheet.subscribe(model, for: .record)

        #expect(client.purchased == [.monthly])
    }

    @Test func subscribeBuysTheOnePeriodTheStoreSells() async {
        let client = FakePurchaseClient()
        client.offersResult = .success([offers[1]])
        let model = PurchaseModel(client: client, refresh: {}, sync: {}, analytics: sink.client)
        await model.loadOffers()

        await PlanSheet.subscribe(model, for: .record)

        #expect(client.purchased == [.monthly])
    }

    @Test func theDisclosuresAreThere() throws {
        #expect(PlanSheet.periodLabel(.annual) == PlanText.periodAnnual)
        #expect(PlanSheet.periodLabel(.monthly) == PlanText.periodMonthly)
        #expect(PlanSheet.priceLine(offers[0].price, period: offers[0].period) == "A$1 a year")
        #expect(PlanSheet.priceLine(offers[1].price, period: offers[1].period) == "M$1 a month")
        #expect(
            PlanSheet.links == [
                .init(label: PlanText.termsOfUse, url: try #require(URL(string: "https://crosstune.app/terms"))),
                .init(label: PlanText.privacyPolicy, url: try #require(URL(string: "https://crosstune.app/privacy"))),
            ])
    }

    @Test func aPurchaseReportsWhereTheSheetCameFrom() async throws {
        let store = try root.open()
        try await store.write { writer in
            try Entitlement(id: "entitlement-1", createdAt: noon, premiumQuotaBytes: 10_000, freeRecordingLimit: 0)
                .upsert(writer.db)
        }
        let plan = PlanModel(store: store)
        try await eventually { plan.isLoaded && plan.plan.kind == .free }
        let presenter = PremiumPresenter(plan: plan, analytics: sink.client)
        let model = PurchaseModel(client: FakePurchaseClient(), refresh: {}, sync: {}, analytics: sink.client)
        await model.loadOffers()

        _ = presenter.gateAddition(for: .record)
        await PlanSheet.subscribe(model, for: try #require(presenter.presentation?.action))

        #expect(
            sink.captures.contains(
                .init(name: "purchase_started", properties: ["period": .string("annual"), "action": .string("record")]))
        )
    }

    @Test func theSheetOpensAtFullHeight() {
        #expect(PlanSheet.detents == [.large])
    }

    // MARK: Member

    private let apple = Plan(kind: .premium, source: .apple)
    private let stripe = Plan(kind: .premium, source: .stripe)
    private let comp = Plan(kind: .premium, source: .comp)

    /// The manage action for a web subscriber on the fake store's storefront.
    private func stripeManage(storefront: String?, portalURL: URL?) async -> [PlanSheet.Manage] {
        let client = FakePurchaseClient()
        client.storefront = storefront
        let read = await PlanSheet.storefront(for: stripe, client: client)
        return PlanSheet.manage(stripe, storefront: .read(read), portalURL: portalURL)
    }

    @Test func anAppStoreSubscriberManagesInAppStoreSettings() {
        #expect(PlanSheet.manage(apple, storefront: .read("USA"), portalURL: portal) == [.appStore])
        #expect(PlanSheet.manage(apple, storefront: .unread, portalURL: nil) == [.appStore])
    }

    @Test func aWebSubscriberInTheUSGetsTheLink() async {
        #expect(await stripeManage(storefront: "USA", portalURL: portal) == [.onTheWeb(portal)])
    }

    @Test func aWebSubscriberOutsideTheUSGetsNoLink() async {
        #expect(await stripeManage(storefront: "GBR", portalURL: portal) == [.atWebsite])
    }

    @Test func aWebSubscriberGetsNoLinkWithoutAPortalOrAStorefront() async {
        #expect(await stripeManage(storefront: "USA", portalURL: nil) == [.atWebsite])
        #expect(await stripeManage(storefront: nil, portalURL: portal) == [.atWebsite])
    }

    @Test func aWebSubscriberGetsNoManageActionUntilTheStorefrontIsRead() {
        #expect(PlanSheet.manage(stripe, storefront: .unread, portalURL: portal).isEmpty)
    }

    @Test(arguments: [
        Plan(kind: .premium, source: .comp), Plan(kind: .premium, source: .trial), Plan(kind: .free), .unknown,
    ])
    func aCompATrialAndAFreePlanHaveNothingToManage(plan: Plan) {
        #expect(PlanSheet.manage(plan, storefront: .read("USA"), portalURL: portal).isEmpty)
    }

    @Test func aCompStillBilledByBothStoresManagesEach() async {
        let both = Plan(kind: .premium, source: .comp, paidSources: [.stripe, .apple])
        #expect(await PlanSheet.storefront(for: both, client: FakePurchaseClient()) == "USA")
        #expect(
            PlanSheet.manage(both, storefront: .read("USA"), portalURL: portal) == [.appStore, .onTheWeb(portal)])
    }

    @Test func onlyAWebSubscriberReadsTheStorefront() async {
        let client = FakePurchaseClient()
        #expect(await PlanSheet.storefront(for: stripe, client: client) == "USA")
        for plan in [Plan(kind: .free), Plan(kind: .premium, source: .trial), apple, comp] {
            #expect(await PlanSheet.storefront(for: plan, client: client) == nil)
        }
        #expect(await PlanSheet.storefront(for: stripe, client: nil) == nil)
    }

    @Test func manageOpensAppleSubscriptionSettings() async {
        let client = FakePurchaseClient()

        await PlanSheet.showManage(client)

        #expect(client.manageShown == 1)
    }

    @Test func aCompShowsPremiumFromCrosstune() throws {
        let row = try #require(PlanSheet.membership(comp, now: instant))
        #expect(row.label == PlanText.compGrant)
        #expect(row.value == "")
    }

    @Test func aCompWithAnEndShowsItsEnd() throws {
        let ends = instant.addingTimeInterval(90 * day)
        let row = try #require(
            PlanSheet.membership(Plan(kind: .premium, source: .comp, premiumEndsAt: ends), now: instant))
        #expect(row.label == PlanText.ends)
        #expect(row.value == PlanText.day(ends))
    }

    @Test func aRenewingSubscriptionSaysRenewsAndALapsingOneSaysEnds() throws {
        let ends = instant.addingTimeInterval(30 * day)
        for source in [PlanSource.apple, .stripe, .trial] {
            let renewing = try #require(
                PlanSheet.membership(
                    Plan(kind: .premium, source: source, premiumEndsAt: ends, autoRenews: true), now: instant))
            #expect(renewing.label == PlanText.renews)
            #expect(renewing.value == PlanText.day(ends))
            let lapsing = try #require(
                PlanSheet.membership(
                    Plan(kind: .premium, source: source, premiumEndsAt: ends, autoRenews: false), now: instant))
            #expect(lapsing.label == PlanText.ends)
            #expect(lapsing.value == PlanText.day(ends))
        }
        // The next renewal is unknown during the offline leeway.
        let lapsed = instant.addingTimeInterval(-2 * day)
        #expect(
            PlanSheet.membership(
                Plan(kind: .premium, source: .stripe, premiumEndsAt: lapsed, autoRenews: true), now: instant) == nil)
        // Nothing to show for a purchasable plan, or a grant with no end.
        #expect(PlanSheet.membership(Plan(kind: .free), now: instant) == nil)
        #expect(PlanSheet.membership(Plan(kind: .premium, source: .trial), now: instant) == nil)
    }

    @Test func theIncludedListNamesThePremiumFeatures() {
        #expect(
            PlanSheet.included.map(\.title) == [
                PlanText.includedRecord, PlanText.includedEveryDevice,
            ])
        #expect(
            PlanSheet.included.map(\.detail) == [
                PlanText.includedRecordDetail, PlanText.includedEveryDeviceDetail,
            ])
        #expect(PlanSheet.included.allSatisfy { !$0.symbol.isEmpty })
    }

    @Test func restoreShowsItsLineUnderIt() async {
        let client = FakePurchaseClient()
        client.restoreResult = .nothing
        let model = PurchaseModel(client: client, refresh: {}, sync: {}, analytics: sink.client)

        await model.restore()

        #expect(client.restores == 1)
        #expect(PlanSheet.restoreLine(model) == PlanText.nothingToRestore)
    }

    @Test func aLaterPurchaseLineIsNotShownUnderRestore() async {
        let client = FakePurchaseClient()
        client.restoreResult = .nothing
        client.purchaseResult = .failed
        let model = PurchaseModel(client: client, refresh: {}, sync: {}, analytics: sink.client)
        await model.restore()

        await model.buy(for: .record)

        #expect(model.line == .failed)
        #expect(PlanSheet.restoreLine(model) == nil)
    }

    @Test func theSheetFollowsThePlanWhileOpen() async throws {
        let store = try root.open()
        let ends = Timestamp(instant.addingTimeInterval(10 * day))
        func write(_ source: String?) async throws {
            let row = Entitlement(
                id: "entitlement-1", createdAt: noon, premiumSource: source,
                premiumExpiresAt: source == nil ? nil : ends, autoRenews: source == "apple",
                premiumQuotaBytes: 10_000)
            try await store.write { writer in try row.upsert(writer.db) }
        }
        try await write(nil)
        let plan = PlanModel(store: store, now: { instant })
        try await eventually { plan.plan.kind == .free }
        let presenter = PremiumPresenter(plan: plan, analytics: sink.client)
        presenter.present(.plan, for: .viewPlan)

        try await write("apple")
        try await eventually { plan.plan.kind == .premium }
        #expect(presenter.presented == .plan)

        // A refund lapses the grant: the row loses its source.
        try await write(nil)
        try await eventually { plan.plan.kind == .free }
        #expect(presenter.presented == .plan)
    }
}

#if os(macOS)
    @MainActor
    struct MacPlanFooterTests {
        @Test func subscribeTrailsCloseAndIsNeverDefault() {
            let footer = PlanPanel.macFooter(.choice(offers), isWorking: false, close: {}, subscribe: {})
            #expect(footer.cancel?.title == SheetCloseButton.close)
            #expect(footer.primary?.title == PlanText.subscribe)
            #expect(footer.primary?.role == .primary)
            #expect(footer.primary?.isDefault == false)
            #expect(footer.primary?.isEnabled == true)
        }

        @Test func subscribeHoldsItsPlaceWhileTheStoreAnswersOrAPurchaseRuns() {
            let loading = PlanPanel.macFooter(.loading, isWorking: false, close: {}, subscribe: {})
            #expect(loading.primary?.title == PlanText.subscribe)
            #expect(loading.primary?.isEnabled == false)
            let working = PlanPanel.macFooter(.choice(offers), isWorking: true, close: {}, subscribe: {})
            #expect(working.primary?.isEnabled == false)
        }

        /// Offline, Subscribe holds its place disabled, so the sheet keeps one visible primary and
        /// the subtitle says why it cannot be pressed.
        @Test(arguments: [PlanSheet.Sale.offline, .unavailable])
        func unreachableShowsSubscribeDisabled(sale: PlanSheet.Sale) {
            let footer = PlanPanel.macFooter(sale, isWorking: false, close: {}, subscribe: {})
            #expect(footer.cancel?.title == SheetCloseButton.close)
            #expect(footer.primary?.title == PlanText.subscribe)
            #expect(footer.primary?.isEnabled == false)
            #expect(footer.primary?.isPurchase == true)
        }

        /// A member has nothing to buy, so Close is the one primary, pressed by Return and Escape.
        @Test func aMemberClosesFromThePrimary() {
            let footer = PlanSheet.macMemberFooter(close: {})
            #expect(footer.cancel == nil)
            #expect(footer.primary?.title == SheetCloseButton.close)
            #expect(footer.primary?.role == .primary)
            #expect(footer.primary?.answersReturn == true)
            #expect(footer.escape != nil)
        }

        @Test(arguments: [PlanSheet.Sale.notPurchasable, .subscribed])
        func nothingToBuyLeavesCloseAlone(sale: PlanSheet.Sale) {
            let footer = PlanPanel.macFooter(sale, isWorking: false, close: {}, subscribe: {})
            #expect(footer.cancel?.title == SheetCloseButton.close)
            #expect(footer.primary == nil)
        }

        /// A host that cannot be closed, such as the recording page's panel, keeps Subscribe alone.
        @Test func noCloseLeavesSubscribeAlone() {
            let footer = PlanPanel.macFooter(.choice(offers), isWorking: false, close: nil, subscribe: {})
            #expect(footer.cancel == nil)
            #expect(footer.primary?.title == PlanText.subscribe)
        }

        /// Offline, the frame keeps the context's line; the panel's outcome line says why nothing
        /// can be bought, as on the phone.
        @Test func offlineKeepsTheContextLine() {
            let context = PlanContext.make(
                reason: .recordings, hadPremium: true, playing: .from(acceptedRecordings(6), limit: 5), subject: nil)
            let purchase = PurchaseModel(
                client: FakePurchaseClient(), refresh: {}, sync: {}, isOffline: { true },
                analytics: RecordingAnalyticsSink().client)
            let chrome = PlanPanel.macChrome(
                plan: Plan(kind: .free, hadPremium: true), context: context, purchase: purchase, action: .openRecording,
                close: nil)
            #expect(chrome.title == context.title)
            #expect(chrome.subtitle == context.body)
        }
    }
#endif
