import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneStore

private let now = Date(timeIntervalSince1970: 1_791_633_600)  // 2026-10-10T12:00:00Z
private let day: TimeInterval = 86_400

private func at(_ offset: TimeInterval) -> Timestamp { Timestamp(now.addingTimeInterval(offset)) }

private func row(
    source: String? = nil, expiresAt: Timestamp? = nil, autoRenews: Bool = false, trialEndsAt: Timestamp? = nil
) -> Entitlement {
    Entitlement(
        id: "entitlement-1", createdAt: Timestamp(iso: "2026-01-01T00:00:00.000Z")!, premiumSource: source,
        premiumExpiresAt: expiresAt, autoRenews: autoRenews, trialEndsAt: trialEndsAt, premiumQuotaBytes: 10_000)
}

struct PlanFromTests {
    @Test func carriesAutoRenewsForAPremiumRowOnly() {
        #expect(Plan.from(row(source: "apple", expiresAt: at(day), autoRenews: true), now: now).autoRenews)
        #expect(Plan.from(row(source: "apple", expiresAt: at(day), autoRenews: false), now: now).autoRenews == false)
        #expect(
            Plan.from(row(source: "apple", expiresAt: at(-30 * day), autoRenews: true), now: now).autoRenews == false)
        #expect(Plan.from(row(), now: now).autoRenews == false)
        #expect(Plan.from(nil, now: now).autoRenews == false)
    }

    @Test(arguments: ["stripe", "apple", "comp", "trial"])
    func hadPremiumWhenAFreeRowNamesAnyGrant(source: String) {
        #expect(Plan.from(row(source: source, expiresAt: at(-day)), now: now).hadPremium)
    }

    @Test(arguments: ["stripe", "apple", "comp", "trial"])
    func isNotPastPremiumWhileAGrantIsLive(source: String) {
        #expect(Plan.from(row(source: source, expiresAt: at(day)), now: now).hadPremium == false)
    }

    @Test func neverHadPremiumWithoutAGrantOrARow() {
        #expect(Plan.from(row(), now: now).hadPremium == false)
        #expect(Plan.from(nil, now: now).hadPremium == false)
    }

    @Test func isUnknownWithNoRowAndGatesNothing() {
        let plan = Plan.from(nil, now: now)
        #expect(plan.kind == .unknown)
        #expect(plan.quotaBytes == nil)
        #expect(plan.recordingLimit == nil)
    }

    @Test func isPremiumDuringATrialWithThePremiumQuota() {
        let plan = Plan.from(row(source: "trial", expiresAt: at(day), trialEndsAt: at(day)), now: now)
        #expect(plan == Plan(kind: .premium, source: .trial, premiumEndsAt: at(day).date, quotaBytes: 10_000))
    }

    @Test func isFreeOnceATrialExpiredASecondAgoWithTheFreeLimits() {
        let plan = Plan.from(row(source: "trial", expiresAt: at(-1)), now: now)
        #expect(plan.kind == .free)
        #expect(plan.source == nil)
        #expect(plan.quotaBytes == 100_000_000)
        #expect(plan.recordingLimit == 5)
    }

    @Test func isFreeAtTheVeryInstantAGrantExpires() {
        #expect(Plan.from(row(source: "stripe", expiresAt: at(0)), now: now).kind == .free)
    }

    @Test func keepsAnAutoRenewingGrantPremiumForSevenDaysPastItsExpiry() {
        let grant = { (daysAgo: Double) in row(source: "apple", expiresAt: at(-daysAgo * day), autoRenews: true) }
        #expect(Plan.from(grant(3), now: now).kind == .premium)
        #expect(Plan.from(grant(8), now: now).kind == .free)
        #expect(Plan.from(grant(7), now: now).kind == .free)
        #expect(PlanRules.offlineLeeway == 7 * day)
    }

    @Test func givesAGrantThatDoesNotAutoRenewNoLeeway() {
        #expect(Plan.from(row(source: "stripe", expiresAt: at(-day)), now: now).kind == .free)
    }

    @Test func isPremiumForACompWithNoExpiry() {
        let plan = Plan.from(row(source: "comp"), now: now)
        #expect(plan.kind == .premium)
        #expect(plan.source == .comp)
        #expect(plan.premiumEndsAt == nil)
    }

    @Test func isFreeWithNoPremiumSource() {
        #expect(Plan.from(row(), now: now).kind == .free)
    }

    @Test func reportsNoSourceThisBuildDoesNotKnow() {
        let plan = Plan.from(row(source: "gift"), now: now)
        #expect(plan.kind == .premium)
        #expect(plan.source == nil)
    }
}

struct NextChangeTests {
    @Test func isNilWithNoRowACompOrNothingAhead() {
        #expect(PlanRules.nextChange(nil, now: now) == nil)
        #expect(PlanRules.nextChange(row(source: "comp"), now: now) == nil)
        #expect(PlanRules.nextChange(row(trialEndsAt: at(-day)), now: now) == nil)
    }

    @Test func isTheExpiryPlusTheLeewayForAnAutoRenewingGrant() {
        let grant = row(source: "apple", expiresAt: at(-3 * day), autoRenews: true)
        #expect(PlanRules.nextChange(grant, now: now) == at(4 * day).date)
    }

    @Test func isTheExpiryForAGrantThatDoesNotRenew() {
        #expect(PlanRules.nextChange(row(source: "stripe", expiresAt: at(2 * day)), now: now) == at(2 * day).date)
    }

    /// Every plan follows its grant, so a stored trial's dates change no answer.
    @Test(arguments: [(nil, nil), ("comp", nil), ("apple", 20), ("trial", 5)] as [(String?, Double?)])
    func ignoresTheTrialsOwnDates(source: String?, expiresInDays: Double?) {
        let grant = row(source: source, expiresAt: expiresInDays.map { at($0 * day) }, trialEndsAt: at(3 * day))
        #expect(PlanRules.nextChange(grant, now: now) == expiresInDays.map { at($0 * day).date })
    }
}

@Suite(.timeLimit(.minutes(1))) struct CurrentEntitlementTests {
    @Test func readsTheLiveRowAndIgnoresADeletedOne() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        #expect(try await store.read { db in try Entitlement.current(db) } == nil)

        var tombstoned = row(source: "comp")
        tombstoned.id = "entitlement-0"
        tombstoned.deletedAt = noon
        let deleted = tombstoned
        try await store.write { writer in try deleted.insert(writer.db) }
        #expect(try await store.read { db in try Entitlement.current(db) } == nil)

        let live = row(source: "trial", expiresAt: at(day))
        try await store.write { writer in try live.insert(writer.db) }
        #expect(try await store.read { db in try Entitlement.current(db) } == live)
    }
}

struct PaidSourcesTests {
    private func comp(over grants: [PaidGrant]) -> Entitlement {
        var entitlement = row(source: "comp")
        entitlement.paidGrants = grants
        return entitlement
    }

    @Test func listsAStoreUnderACompUntilItsGrantEndsWithTheLeewayWhenItRenews() {
        let lapsing = comp(over: [PaidGrant(source: "stripe", expiresAt: at(-day))])
        let renewing = comp(over: [PaidGrant(source: "stripe", expiresAt: at(-day), autoRenews: true)])
        let lapsed = comp(over: [PaidGrant(source: "stripe", expiresAt: at(-8 * day), autoRenews: true)])
        #expect(Plan.from(lapsing, now: now).paidSources.isEmpty)
        #expect(Plan.from(renewing, now: now).paidSources == [.stripe])
        #expect(Plan.from(lapsed, now: now).paidSources.isEmpty)
    }

    @Test func theNextChangeIncludesAPaidGrantsEnd() {
        let entitlement = comp(over: [PaidGrant(source: "apple", expiresAt: at(day))])
        #expect(PlanRules.nextChange(entitlement, now: now) == at(day).date)
    }

    @Test func aFreeRowListsNoStores() {
        var entitlement = row()
        entitlement.paidGrants = [PaidGrant(source: "apple")]
        #expect(Plan.from(entitlement, now: now).paidSources.isEmpty)
    }
}
