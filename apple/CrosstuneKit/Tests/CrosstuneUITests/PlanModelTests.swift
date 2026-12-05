import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneUI

private func entitlement(source: String?, expiresAt: Date? = nil) -> Entitlement {
    Entitlement(
        id: "entitlement-1", createdAt: noon, premiumSource: source, premiumExpiresAt: expiresAt.map(Timestamp.init),
        autoRenews: false, premiumQuotaBytes: 10_000)
}

/// Stores a row as the pull does, with no queued change.
private func pull(_ row: Entitlement, into store: CrosstuneStore) async throws {
    try await store.write { writer in try row.upsert(writer.db) }
}

@MainActor
@Suite struct PlanModelTests {
    @Test func turnsFreeWhenATrialEndsWithNoStoreWrite() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let clock = PlanClock()
        let end = clock.now.addingTimeInterval(10)
        try await pull(entitlement(source: "trial", expiresAt: end), into: store)

        let model = PlanModel(store: store, now: { clock.now }, sleep: { try await clock.sleep($0) })

        try await eventually { model.plan.kind == .premium && clock.sleeps == [10] }
        #expect(model.plan.source == .trial)
        clock.now = end
        try await eventually { model.plan.kind == .free }
        #expect(try await store.pendingChangeCount() == 0)
    }

    @Test func followsAPulledRowAndDropsTheOldTimer() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let clock = PlanClock()
        let end = clock.now.addingTimeInterval(10)
        try await pull(entitlement(source: "trial", expiresAt: end), into: store)
        let model = PlanModel(store: store, now: { clock.now }, sleep: { try await clock.sleep($0) })
        try await eventually { clock.sleeps == [10] }

        // A comp with no end has no turning point ahead, so it asks for no new sleep.
        try await pull(entitlement(source: "comp"), into: store)
        try await eventually { model.plan.source == .comp && clock.cancelled == 1 }
        #expect(clock.sleeps == [10])
        #expect(model.plan.kind == .premium)
    }

    /// A clock set back by hand has no timer to wake the model, so the system's notice does.
    @Test func judgesAgainWhenTheSystemClockChanges() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let clock = PlanClock()
        let end = clock.now.addingTimeInterval(10)
        try await pull(entitlement(source: "trial", expiresAt: end), into: store)
        clock.now = end.addingTimeInterval(5)
        let center = NotificationCenter()
        let model = PlanModel(
            store: store, now: { clock.now }, sleep: { try await clock.sleep($0) }, notifications: center)
        try await eventually { model.plan.kind == .free }

        clock.now = end.addingTimeInterval(-5)
        center.post(name: .NSSystemClockDidChange, object: nil)

        try await eventually { model.plan.kind == .premium }
    }

    @Test func judgesAgainWhenAsked() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let clock = PlanClock()
        let end = clock.now.addingTimeInterval(10)
        try await pull(entitlement(source: "trial", expiresAt: end), into: store)
        clock.now = end.addingTimeInterval(5)
        let model = PlanModel(store: store, now: { clock.now }, sleep: { try await clock.sleep($0) })
        try await eventually { model.plan.kind == .free }

        clock.now = end.addingTimeInterval(-5)
        model.judgeAgain()

        #expect(model.plan.kind == .premium)
    }

    @Test func eachStoreGetsItsOwnPlanAndPlayerPlan() throws {
        let root = TemporaryRoot()
        let player = PlayerModel()

        let first = StorePlan.bind(try root.open("user_a"), player: player, purchases: nil)
        #expect(first != nil)
        #expect(player.plan === first)

        let second = StorePlan.bind(try root.open("user_b"), player: player, purchases: nil)
        #expect(second != nil && second !== first)
        #expect(player.plan === second)

        let none = StorePlan.bind(nil, player: player, purchases: nil)
        #expect(none == nil)
        #expect(player.plan == nil)
    }

    @Test func followsTheLocalOnlyRecordings() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = PlanModel(store: store)

        try await store.write { writer in
            try writer.put(
                Recording(id: "r1", createdAt: noon, tuneID: nil, source: "microphone", addedAt: noon), at: noon)
            try writer.addLocalOnlyRows(["r1"])
        }
        try await eventually { model.localOnlyRows == ["r1"] }
        try await store.write { writer in try writer.releaseLocalOnlyRows(["r1"]) }
        try await eventually { model.localOnlyRows.isEmpty }
    }

    @Test func playsTheOldestFiveOnAFreePlanAndTheNextAfterADelete() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await pull(entitlement(source: nil), into: store)
        try await storeAcceptedRecordings(store, count: 7)
        let model = PlanModel(store: store)
        #expect(model.playing == .unknown)

        try await eventually { model.isLoaded }
        let ids = acceptedRecordings(7).map(\.id)
        #expect(ids.filter(model.playing.plays) == ["r1", "r2", "r3", "r4", "r5"])

        try await store.write { writer in
            try Recording.filter(key: "r1").updateAll(writer.db, Recording.CodingKeys.deletedAt.set(to: noon))
        }
        try await eventually { ids.filter(model.playing.plays) == ["r2", "r3", "r4", "r5", "r6"] }
    }

    /// Such as a label, or the new sequence number the server gives each edit.
    @Test func anEditThatCannotChangeWhatPlaysDoesNotJudgeAgain() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await storeAcceptedRecordings(store, count: 1)
        let clock = PlanClock()
        // Each judging reads the clock once.
        var judgings = 0
        let model = PlanModel(
            store: store,
            now: {
                judgings += 1
                return clock.now
            }, sleep: { try await clock.sleep($0) })
        try await eventually { model.isLoaded }
        let labels = LiveQuery<String?>(store, initial: nil) { db in try Recording.fetchOne(db, key: "r1")?.label }

        try await store.write { writer in
            var row = try #require(try Recording.fetchOne(writer.db, key: "r1"))
            row.label = "Jam"
            row.serverSeq += 1
            try row.upsert(writer.db)
        }

        try await eventually { labels.value == "Jam" }

        try await store.write { writer in
            try Recording.filter(key: "r1").updateAll(writer.db, Recording.CodingKeys.deletedAt.set(to: noon))
        }
        try await eventually { model.playing.plays("r1") == false }
        #expect(judgings == 2)
    }

    /// The limit and the recordings turn together, so no observer sees a free plan that plays all or
    /// a Premium plan that does not.
    @Test func theLimitFollowsThePlanAsTheClockTurnsIt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let clock = PlanClock()
        let end = clock.now.addingTimeInterval(10)
        try await pull(entitlement(source: "comp", expiresAt: end), into: store)
        try await storeAcceptedRecordings(store, count: 7)
        let model = PlanModel(store: store, now: { clock.now }, sleep: { try await clock.sleep($0) })
        try await eventually { model.isLoaded && clock.sleeps == [10] }
        #expect(model.playing.plays("r7"))

        clock.now = end

        try await eventually { model.plan.kind == .free }
        #expect(model.playing.limit == 5)
        #expect(model.playing.plays("r5"))
        #expect(model.playing.plays("r6") == false)
    }

    @Test func readsUnknownUntilARowIsStored() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = PlanModel(store: store)
        try await eventually { model.isLoaded }
        #expect(model.plan.kind == .unknown)

        try await pull(entitlement(source: "comp"), into: store)
        try await eventually { model.plan.kind == .premium }
    }

    /// Each account's catalog is its own store, so a plan read for one never carries over to the
    /// next account signed in on the device.
    @Test func startsUnknownForAnotherAccountsStore() async throws {
        let root = TemporaryRoot()
        let first = try root.open("user_a")
        try await pull(entitlement(source: "comp"), into: first)
        let firstModel = PlanModel(store: first)
        try await eventually { firstModel.plan.kind == .premium }

        let second = try root.open("user_b")
        let secondModel = PlanModel(store: second)
        try await eventually { secondModel.isLoaded }
        #expect(secondModel.plan.kind == .unknown)
        #expect(try await second.read { db in try Entitlement.fetchCount(db) } == 0)
    }

    @Test func deviceStoreNeverSplitsAndLapsesWithItsPurchase() async throws {
        let root = TemporaryRoot()
        let store = try root.open(CrosstuneStore.deviceStoreID)
        let clock = PlanClock()
        let end = clock.now.addingTimeInterval(10)
        let model = PlanModel(store: store, now: { clock.now }, sleep: { try await clock.sleep($0) })
        #expect(model.playing.canSplit == false)

        try await eventually { model.isLoaded }
        #expect(model.plan.kind == .free)
        #expect(model.playing.canSplit == false)

        let premium = DevicePremium(active: true, expiresAt: end, checkedAt: clock.now)
        try await store.write { writer in try DevicePremium.save(premium, writer.db) }
        try await eventually { model.plan.kind == .premium && clock.sleeps == [10] }
        #expect(model.plan.recordingLimit == nil)
        #expect(model.playing.canSplit == false)

        clock.now = end
        try await eventually { model.plan.kind == .free }
        #expect(model.plan.recordingLimit == BuiltInLimits.freeRecordings)
    }
}
