import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneStore

private let now = Date(timeIntervalSince1970: 1_791_633_600)  // 2026-10-10T12:00:00Z
private let day: TimeInterval = 86_400

private func at(_ offset: TimeInterval) -> Timestamp { Timestamp(now.addingTimeInterval(offset)) }

private func row(source: String? = nil, expiresAt: Timestamp? = nil, trialEndsAt: Timestamp? = nil) -> Entitlement {
    Entitlement(
        id: "entitlement-1", createdAt: Timestamp(iso: "2026-01-01T00:00:00.000Z")!, premiumSource: source,
        premiumExpiresAt: expiresAt, trialEndsAt: trialEndsAt, premiumQuotaBytes: 10_000)
}

struct PlanFromTests {
    @Test func reportsNoSourceThisBuildDoesNotKnow() {
        let plan = Plan.from(row(source: "gift"), now: now)
        #expect(plan.kind == .premium)
        #expect(plan.source == nil)
    }
}

struct NextChangeTests {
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

    @Test func aFreeRowListsNoStores() {
        var entitlement = row()
        entitlement.paidGrants = [PaidGrant(source: "apple")]
        #expect(Plan.from(entitlement, now: now).paidSources.isEmpty)
    }
}
