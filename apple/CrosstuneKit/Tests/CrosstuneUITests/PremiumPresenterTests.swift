import CrosstuneAnalytics
import CrosstuneBilling
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

/// A free row plays no recording unless `freeRecordingLimit` is given.
private func entitlement(source: String?, expiresAt: Date? = nil, freeRecordingLimit: Int64 = 0) -> Entitlement {
    Entitlement(
        id: "entitlement-1", createdAt: noon, premiumSource: source, premiumExpiresAt: expiresAt.map(Timestamp.init),
        autoRenews: false, premiumQuotaBytes: 10_000,
        freeRecordingLimit: freeRecordingLimit)
}

@MainActor
@Suite struct PremiumPresenterTests {
    private let root = TemporaryRoot()
    private let sink = RecordingAnalyticsSink()

    /// A plan model over a store holding `row`, once it has judged the row.
    private func plan(_ row: Entitlement?, kind: PlanKind, sourceLocation: SourceLocation = #_sourceLocation)
        async throws -> PlanModel
    {
        let store = try root.open()
        if let row { try await store.write { writer in try row.upsert(writer.db) } }
        let model = PlanModel(store: store, now: { noon.date })
        try await eventually(sourceLocation: sourceLocation) { model.isLoaded && model.plan.kind == kind }
        return model
    }

    @Test func aFreePlanPresentsTheSheetInsteadOfActing() async throws {
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client)

        #expect(presenter.gateAddition(from: .record))
        #expect(presenter.presented == .recordings)
        #expect(
            sink.captures == [
                .init(
                    name: "premium_sheet_shown",
                    properties: [
                        "reason": .string("recordings"), "from": .string("record"), "presentation": .string("sheet"),
                    ])
            ])
    }

    /// The account holds `held` recordings on a plan that plays five. Files that partly fit open no
    /// sheet, since the ones that fit are added.
    @Test(arguments: [
        (held: 4, adding: 1, opens: false), (4, 7, false), (5, 1, true), (5, 0, false), (7, 1, true),
    ])
    func anAdditionOpensThePlanSheetOnlyWithNoRoom(held: Int, adding: Int, opens: Bool) async throws {
        try await storeAcceptedRecordings(try root.open(), count: held)
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil, freeRecordingLimit: 5), kind: .free), analytics: sink.client)

        #expect(presenter.gateAddition(adding, from: .record) == opens)
        #expect(presenter.presented == (opens ? .recordings : nil))
    }

    @Test func presentingForgetsAnEarlierOutcomeBeforeTheSheetShows() async throws {
        let purchase = PurchaseModel(client: FakePurchaseClient(), refresh: {}, sync: {}, analytics: sink.client)
        await purchase.restore()
        #expect(purchase.line == .restored)
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client, purchase: purchase)

        presenter.present(.plan, from: .planGroup)

        #expect(presenter.presented == .plan)
        #expect(purchase.line == nil)
    }

    @Test func everyShowingOpensOnAnnual() async throws {
        let purchase = PurchaseModel(client: FakePurchaseClient(), refresh: {}, sync: {}, analytics: sink.client)
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client, purchase: purchase)
        presenter.present(.plan, from: .planGroup)
        purchase.period = .monthly
        presenter.presentation = nil

        presenter.present(.recordings, from: .record)

        #expect(purchase.period == .annual)
    }

    @Test func aPremiumPlanActsAndSendsNothing() async throws {
        let ends = noon.date.addingTimeInterval(86_400)
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: "trial", expiresAt: ends), kind: .premium), analytics: sink.client)

        #expect(!presenter.gateAddition(from: .upload))
        #expect(presenter.presented == nil)
        #expect(sink.captures.isEmpty)
    }

    @Test func anUnknownPlanGatesNothing() async throws {
        let store = try root.open()
        let presenter = PremiumPresenter(plan: PlanModel(store: store), analytics: sink.client)

        #expect(!presenter.gateAddition(from: .addToRecordings))
        #expect(presenter.presented == nil)
        #expect(sink.captures.isEmpty)
    }

    @Test func sendsOncePerPresentation() async throws {
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client)

        _ = presenter.gateAddition(from: .record)
        // A second tap while the sheet is still up shows nothing new.
        _ = presenter.gateAddition(from: .record)
        #expect(sink.captures.count == 1)
        presenter.presentation = nil
        _ = presenter.gateAddition(from: .upload)
        #expect(sink.captures.count == 2)
    }

    @Test func anOverlayReportsItsShowing() async throws {
        let purchase = PurchaseModel(client: FakePurchaseClient(), refresh: {}, sync: {}, analytics: sink.client)
        await purchase.restore()
        purchase.period = .monthly

        RecordingPlanOverlay.reportShowing(from: RecordingPage.planEntry, analytics: sink.client, purchase: purchase)

        #expect(purchase.line == nil)
        #expect(purchase.period == .annual)
        #expect(
            sink.captures.last
                == .init(
                    name: "premium_sheet_shown",
                    properties: [
                        "reason": .string("recordings"), "from": .string("recording_page"),
                        "presentation": .string("overlay"),
                    ]))
    }

    @Test(arguments: [true, false]) func aShowingKeepsAPurchaseWaitingOnApproval(asOverlay: Bool) async throws {
        let client = FakePurchaseClient()
        client.purchaseResult = .pending
        let purchase = PurchaseModel(client: client, refresh: {}, sync: {}, analytics: sink.client)
        purchase.period = .monthly
        await purchase.buy(from: RecordingPage.planEntry)
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client, purchase: purchase)

        if asOverlay {
            RecordingPlanOverlay.reportShowing(
                from: RecordingPage.planEntry, analytics: sink.client, purchase: purchase)
        } else {
            presenter.present(.recordings, from: .recordingRow)
        }

        #expect(purchase.line == .pending)
        #expect(purchase.period == .monthly)
    }

    @Test func theCopyMatchesTheWeb() throws {
        let path = "web/src/features/plan/planCopy.ts"
        let web = try webCopy(path)
        let shared: [(String, String)] = [
            ("PLAN_GROUP", PlanText.group),
            ("PLAN_FREE", PlanText.free),
            ("PLAN_PREMIUM", PlanText.premium),
            ("PREMIUM_RECORDINGS_TITLE", PlanText.premiumRecordingsTitle),
            ("LAPSED_PREMIUM_TITLE", PlanText.lapsedPremiumTitle),
            ("EXPORT_THIS_RECORDING", PlanText.exportThisRecording),
            ("EXPORT_EVERYTHING", PlanText.exportEverything),
            ("SEE_PLAN", PlanText.seePlan),
            ("PREMIUM_PLAN_TITLE", PlanText.premiumPlanTitle),
            ("SUBSCRIBE", PlanText.subscribe),
            ("MANAGE_APP_STORE", PlanText.manageAppStore),
            ("PERIOD_ANNUAL", PlanText.periodAnnual),
            ("PERIOD_MONTHLY", PlanText.periodMonthly),
            ("BILLING_PERIOD", PlanText.billingPeriod),
            ("SUBSCRIBE_OFFLINE", PlanText.subscribeOffline),
            ("SUBSCRIBE_UNAVAILABLE_TITLE", PlanText.subscribeUnavailableTitle),
            ("SUBSCRIBE_UNAVAILABLE_MESSAGE", PlanText.subscribeUnavailableMessage),
            ("SUBSCRIBED", PlanText.subscribed),
            ("SUBSCRIBE_FAILED_TITLE", PlanText.subscribeFailedTitle),
            ("SUBSCRIBE_FAILED_MESSAGE", PlanText.subscribeFailedMessage),
            ("APP_STORE_SUBSCRIPTIONS_URL", RevenueCatPurchases.appleSubscriptionsURL.absoluteString),
            ("PREMIUM_PITCH", PlanText.premiumPitch),
            ("COMPARE_FREE", PlanText.compareFree),
            ("COMPARE_PREMIUM", PlanText.comparePremium),
            ("FEATURE_CATALOG", PlanText.featureCatalog),
            ("FEATURE_SPEED_AND_PITCH", PlanText.featureSpeedAndPitch),
            ("FEATURE_LOOPS", PlanText.featureLoops),
            ("FEATURE_ISOLATION", PlanText.featureIsolation),
            ("FEATURE_TUNER", PlanText.featureTuner),
            ("FEATURE_SCANS", PlanText.featureScans),
            ("STORAGE_PREMIUM", PlanText.storagePremium),
            ("STORAGE_FREE", PlanText.storageFree),
            ("FEATURE_RECORDINGS", PlanText.featureRecordings),
            ("FEATURE_SYNCED_STORAGE", PlanText.featureSyncedStorage),
            ("RECORDINGS_UNLIMITED", PlanText.recordingsUnlimited),
            ("BUY_PREMIUM", PlanText.buyPremium),
            ("ON_PREMIUM", PlanText.onPremium),
            ("THANKS", PlanText.thanks),
            ("RENEWS", PlanText.renews),
            ("ENDS", PlanText.ends),
            ("COMP_GRANT", PlanText.compGrant),
            ("INCLUDED", PlanText.included),
            ("INCLUDED_RECORD", PlanText.includedRecord),
            ("INCLUDED_RECORD_DETAIL", PlanText.includedRecordDetail),
            ("INCLUDED_EVERY_DEVICE", PlanText.includedEveryDevice),
            ("INCLUDED_EVERY_DEVICE_DETAIL", PlanText.includedEveryDeviceDetail),
            ("TERMS_OF_USE", PlanText.termsOfUse),
            ("PRIVACY_POLICY", PlanText.privacyPolicy),
            ("TERMS_URL", PlanText.termsURL),
            ("PRIVACY_URL", PlanText.privacyURL),
        ]
        for (name, value) in shared {
            let expected = try #require(web[name], "planCopy.ts has no constant \(name)")
            #expect(value == expected, "\(name)")
        }
        // The web builds these from its arguments, so its template is filled with the same ones.
        let built: [(String, [String: String], String)] = [
            ("freeHelp", ["limit": "5", "STORAGE_FREE": PlanText.storageFree], PlanText.freeHelp(5)),
            ("atLimitBody", ["limit": "5"], PlanText.atLimitBody(5)),
            ("overLimitBody", ["limit": "5", "counted": "40"], PlanText.overLimitBody(5, 40)),
            ("freeCount", ["counted": "2", "limit": "5"], PlanText.freeCount(2, 5)),
            ("planCount", ["counted": "2", "limit": "5"], PlanText.planCount(2, 5)),
            ("overLimitCount", ["limit": "5", "counted": "40"], PlanText.overLimitCount(5, 40)),
            ("recordingPlace", ["place": "2", "limit": "5"], PlanText.recordingPlace(2, 5)),
            (
                "lastPlaceFilled",
                [
                    "limit": "5", "STORAGE_PREMIUM": PlanText.storagePremium,
                    "PREMIUM_RECORDING_ESTIMATE": String(PlanText.premiumRecordingEstimate),
                ],
                PlanText.lastPlaceFilled(5)
            ),
            ("notAdded", ["files": "3 files were", "limit": "5"], PlanText.notAdded(3, 5)),
            ("save", ["percent": "17"], PlanText.save(17)),
            ("annualPrice", ["price": "$10"], PlanText.annualPrice("$10")),
            ("monthlyPrice", ["price": "$1"], PlanText.monthlyPrice("$1")),
        ]
        for (name, arguments, value) in built {
            var expected = try #require(try webTemplate(name, in: path), "planCopy.ts has no template in \(name)")
            for (argument, text) in arguments {
                expected = expected.replacing("${\(argument)}", with: text)
            }
            #expect(value == expected, "\(name)")
        }
    }

    @Test func openingASettingsPageReplacesTheOneShown() {
        let place = ShellPlace()
        place.tab = .recordings
        place.showSettingsPage(.stats)

        place.showSettingsPage(.account)

        #expect(place.tab == .settings)
        #expect(place.settingsPage == .account)
        #expect(place.settingsPath.count == 1)
    }

    @Test func presentShowsTheSheetFromAnEntry() async throws {
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client)

        presenter.present(.plan, from: .planGroup)
        #expect(presenter.presented == .plan)
        #expect(presenter.presentation?.entry == .planGroup)
        // A second ask while the sheet is up shows nothing new.
        presenter.present(.plan, from: .upload)
        #expect(presenter.presentation?.entry == .planGroup)
        #expect(
            sink.captures == [
                .init(
                    name: "premium_sheet_shown",
                    properties: [
                        "reason": .string("plan"), "from": .string("plan_group"), "presentation": .string("sheet"),
                    ])
            ])
    }

    @Test(arguments: [
        (settingsSheetShown: false, host: PlanSheetHost.window, other: PlanSheetHost.settingsSheet),
        (settingsSheetShown: true, host: .settingsSheet, other: .window),
    ])
    func onlyTheFrontmostHostShowsThePlanSheet(
        settingsSheetShown: Bool, host: PlanSheetHost, other: PlanSheetHost
    ) async throws {
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client)
        let place = ShellPlace()
        place.settingsSheetShown = settingsSheetShown
        presenter.present(.plan, from: .planGroup)

        #expect(host.shown(presenter, place: place).wrappedValue?.reason == .plan)
        #expect(other.shown(presenter, place: place).wrappedValue == nil)

        // The sheet that a resize takes down must not close the one that replaces it.
        other.shown(presenter, place: place).wrappedValue = nil
        #expect(presenter.presented == .plan)
        host.shown(presenter, place: place).wrappedValue = nil
        #expect(presenter.presented == nil)
    }

    @Test func aDeletedRecordingOpensNoPlanSheet() async throws {
        let store = try root.open()
        try await storeAcceptedRecordings(store, count: 1)
        try await store.write { writer in
            try Recording.filter(key: "r1").updateAll(writer.db, Recording.CodingKeys.deletedAt.set(to: noon))
        }
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client)

        #expect(!presenter.gatePlay(of: PremiumSubject(recordingID: "r1"), from: .recordingRow, player: nil))
        #expect(presenter.presented == nil)
    }

    @Test func aShowingKeepsTheRecordingItOpenedFromUntilItCloses() async throws {
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client)
        let subject = PremiumSubject(recordingID: "r1")

        #expect(presenter.gatePlay(of: subject, from: .recordingRow, player: nil))

        #expect(presenter.presentation?.subject == subject)
        #expect(
            sink.captures == [
                .init(
                    name: "premium_sheet_shown",
                    properties: [
                        "reason": .string("recordings"), "from": .string("recording_row"),
                        "presentation": .string("sheet"),
                    ])
            ])
        presenter.presentation = nil
        #expect(presenter.presentation?.subject == nil)
    }

    @Test func closingTheSheetForgetsWhereItCameFrom() async throws {
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client)

        _ = presenter.gateAddition(from: .upload)
        #expect(presenter.presentation?.entry == .upload)
        presenter.presentation = nil
        #expect(presenter.presentation?.entry == nil)
    }

    @Test(arguments: [(true, "recordings_line"), (false, "recording_row")])
    func aDimmedRowOnTheTunePageReportsTheLineOnlyUnderIt(underLine: Bool, from: String) async throws {
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client)
        let recording = Recording(id: "r1", tuneID: "t1", source: "microphone", addedAt: noon, state: "ready")
        let view = RecordingView(recording: recording, file: nil, tuneID: "t1", tuneTitle: "Kitchen Girl")

        TuneMediaRows.item(view, underLine: underLine, uploadLimits: nil) { _ in }.offerPremium(presenter, player: nil)

        #expect(presenter.presented == .recordings)
        #expect(
            sink.captures == [
                .init(
                    name: "premium_sheet_shown",
                    properties: [
                        "reason": .string("recordings"), "from": .string(from),
                        "presentation": .string("sheet"),
                    ])
            ])
    }

    @Test func aDimmedRowOnTheRecordingsScreenReportsTheRow() async throws {
        let presenter = PremiumPresenter(
            plan: try await plan(entitlement(source: nil), kind: .free), analytics: sink.client)
        let recording = Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready")
        let view = RecordingView(recording: recording, file: nil, tuneID: nil, tuneTitle: nil)

        RecordingItem(view: view, source: .recordingsList) { _ in }.offerPremium(presenter, player: nil)

        #expect(
            sink.captures == [
                .init(
                    name: "premium_sheet_shown",
                    properties: [
                        "reason": .string("recordings"), "from": .string("recording_row"),
                        "presentation": .string("sheet"),
                    ])
            ])
    }
}
