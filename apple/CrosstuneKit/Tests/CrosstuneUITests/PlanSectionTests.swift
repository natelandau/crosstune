import CrosstuneAnalytics
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import SwiftUI
import Testing

@testable import CrosstuneUI

@MainActor
@Suite struct PlanSectionTests {
    private let root = TemporaryRoot()

    /// A plan model over a store holding an entitlements row from `source`, once it has judged it.
    private func plan(source: String?, sourceLocation: SourceLocation = #_sourceLocation) async throws -> PlanModel {
        let store = try root.open()
        let ends = noon.date.addingTimeInterval(30 * 86_400)
        let row = Entitlement(
            id: "entitlement-\(source ?? "free")", createdAt: noon, premiumSource: source,
            premiumExpiresAt: source == nil || source == "comp" ? nil : Timestamp(ends), autoRenews: source != nil,
            premiumQuotaBytes: 10_000)
        try await store.write { writer in try row.upsert(writer.db) }
        let model = PlanModel(store: store, now: { noon.date })
        try await eventually(sourceLocation: sourceLocation) { model.isLoaded && model.plan.kind != .unknown }
        return model
    }

    @Test(arguments: [nil, "trial", "comp", "apple", "stripe"] as [String?])
    func thePlanRowOpensThePlanSheetForEveryAccount(source: String?) async throws {
        let sink = RecordingAnalyticsSink()
        let presenter = PremiumPresenter(plan: try await plan(source: source), analytics: sink.client)

        PlanSection.open(presenter)

        #expect(presenter.presented == .plan)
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

    @Test func thePlanRowSaysItOpensThePlan() {
        #expect(PlanSection.hint == PlanText.seePlan)
    }

    #if os(macOS)
        /// At the width the Settings window opens at, where the help alone runs wider than the row.
        /// No count is zero, which text recognition reads as a letter.
        @Test(arguments: [2, 7])
        func theMacPlanRowShowsTheRecordingCountBesideItsHelp(held: Int) async throws {
            let playing = PlayingRecordings.from(acceptedRecordings(held), limit: 5)
            let count = try #require(PlanText.limitCount(playing, within: PlanText.planCount))
            let section = PlanSection(plan: Plan(kind: .free, recordingLimit: 5), playing: playing, storage: nil)
                .padding(MacStyle.sheetMargin)

            let text = try await DrawnView(section, size: CGSize(width: MacSettingsTabs.size.width, height: 200)).text()

            #expect(text.contains(count))
            #expect(text.contains(String(PlanText.freeHelp(5).suffix(12))))
        }

        /// At the widest the Settings window grows, where the second sentence has room to start on
        /// the first one's line.
        @Test func theMacPlanRowStartsEachSentenceOfItsHelpOnItsOwnLine() async throws {
            let section = PlanSection(
                plan: Plan(kind: .free, recordingLimit: 5), playing: .from(acceptedRecordings(2), limit: 5),
                storage: nil
            )
            .padding(MacStyle.sheetMargin)

            let lines = try await DrawnView(section, size: CGSize(width: MacSettingsTabs.maxWidth, height: 200)).lines()

            #expect(lines.filter { $0.hasSuffix(".") }.count == 2, "\(lines)")
            #expect(lines.allSatisfy { $0.dropLast().contains(".") == false }, "\(lines)")
        }
    #endif
}
