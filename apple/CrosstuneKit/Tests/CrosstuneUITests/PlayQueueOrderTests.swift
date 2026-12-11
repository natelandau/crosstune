import Testing

@testable import CrosstuneUI

/// A small seeded generator so a shuffle is repeatable.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct PlayQueueOrderTests {
    let ids = ["a", "b", "c", "d", "e"]
    /// Every key a test adds, all playable now.
    let everyKey: Set<QueueKey> = ["a", "b", "c", "d", "e", "f"]

    private func order(
        _ keys: [QueueKey], shuffled: Bool = false, startAt: String? = nil, seed: UInt64 = 1
    ) -> PlayQueueOrder {
        var rng = SplitMix64(seed: seed)
        return PlayQueueOrder(keys: keys, shuffled: shuffled, startAt: startAt, using: &rng)
    }

    /// Walks the whole queue from the current tune and returns every ID it plays.
    private func drain(_ order: inout PlayQueueOrder, rng: inout SplitMix64) -> [String] {
        var played = [order.current!]
        while let next = order.next(repeat: .off, using: &rng) { played.append(next) }
        return played
    }

    @Test(
        arguments: [
            ("c", RepeatMode.off, false, "d"), ("e", .off, false, nil), ("e", .list, false, "a"),
            ("e", .one, false, "a"),
            ("e", .list, true, nil),
        ] as [(String, RepeatMode, Bool, String?)])
    func theUpcomingTuneIsTheOneASkipMovesTo(start: String, mode: RepeatMode, shuffled: Bool, expected: String?) {
        var order = order(ids, startAt: start)
        if shuffled {
            var rng = SplitMix64(seed: 4)
            order.setShuffled(true, using: &rng)
        }
        #expect(order.upcoming(repeat: mode) == expected)
    }

    @Test(arguments: [nil, "not_in_list"] as [String?])
    func anUnshuffledOrderStartsAtTheFirstTune(startAt: String?) {
        let order = order(ids, startAt: startAt)
        #expect(order.current == "a")
        #expect(order.position == 1)
        #expect(order.count == 5)
    }

    @Test func anUnshuffledStartAtBeginsAtThatTune() {
        var rng = SplitMix64(seed: 2)
        var order = order(ids, startAt: "c")
        #expect(order.current == "c")
        #expect(order.position == 3)
        #expect(order.next(repeat: .off, using: &rng) == "d")
    }

    @Test func aShuffledStartWithoutATuneBeginsAtARandomOneAndPlaysEveryTuneOnce() throws {
        var rng = SplitMix64(seed: 3)
        var starts = Set<String>()
        for seed in 0..<40 as Range<UInt64> {
            var order = order(ids, shuffled: true, seed: seed)
            starts.insert(try #require(order.current))
            #expect(drain(&order, rng: &rng).sorted() == ids)
        }
        #expect(starts.count > 1)
    }

    @Test func aShuffledStartAtKeepsThatTuneFirst() {
        let order = order(ids, shuffled: true, startAt: "d")
        #expect(order.current == "d")
        #expect(order.position == 1)
    }

    @Test func previousStepsBackAndRestartsTheFirstTune() {
        var rng = SplitMix64(seed: 6)
        var order = order(ids)
        #expect(order.previous() == "a")
        _ = order.next(repeat: .off, using: &rng)
        #expect(order.previous() == "a")
        #expect(order.position == 1)
    }

    @Test(arguments: 0..<200 as Range<UInt64>)
    func aShuffledWrapReshufflesAndNeverLeadsWithTheTuneThatJustPlayed(seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        var order = order(["a", "b", "c"], shuffled: true, seed: seed)
        for _ in 0..<2 { _ = order.next(repeat: .list, using: &rng) }
        let last = try #require(order.current)
        let first = try #require(order.next(repeat: .list, using: &rng))
        #expect(first != last)
        #expect(order.position == 1)
        #expect(order.count == 3)
    }

    @Test func aOneTuneShuffledListRepeatsItself() {
        var rng = SplitMix64(seed: 7)
        var order = order(["a"], shuffled: true)
        #expect(order.afterFinish(repeat: .list, using: &rng) == "a")
        #expect(order.afterFinish(repeat: .list, using: &rng) == "a")
        #expect(order.afterFinish(repeat: .off, using: &rng) == nil)
    }

    @Test func turningShuffleOnKeepsThePlayedTunesAndTheCurrentOneInPlace() {
        var rng = SplitMix64(seed: 8)
        var order = order(ids, startAt: "c")
        order.setShuffled(true, using: &rng)
        #expect(order.current == "c")
        #expect(order.position == 3)
        #expect(order.count == 5)
        #expect(order.previous() == "b")
        #expect(order.previous() == "a")
    }

    @Test(arguments: 0..<40 as Range<UInt64>)
    func turningShuffleOnNeverReplaysAPlayedTune(seed: UInt64) {
        var rng = SplitMix64(seed: seed)
        var order = order(ids, startAt: "c")
        order.setShuffled(true, using: &rng)
        let played = drain(&order, rng: &rng)
        #expect(played.first == "c")
        #expect(played.dropFirst().sorted() == ["d", "e"])
    }

    @Test func turningShuffleOnMovesTheTunesAhead() {
        var orders = Set<[String]>()
        for seed in 0..<40 as Range<UInt64> {
            var rng = SplitMix64(seed: seed)
            var order = order(ids)
            order.setShuffled(true, using: &rng)
            orders.insert(drain(&order, rng: &rng))
        }
        #expect(orders.count > 1)
        #expect(orders.allSatisfy { $0.first == "a" && $0.sorted() == ids })
    }

    @Test(arguments: 0..<40 as Range<UInt64>)
    func aShuffledTwoTuneListWrapsToTheOtherTune(seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        var order = order(["a", "b"], shuffled: true, seed: seed)
        _ = order.next(repeat: .list, using: &rng)
        let last = try #require(order.current)
        let first = try #require(order.next(repeat: .list, using: &rng))
        #expect(first != last)
        #expect(order.position == 1)
        #expect(order.next(repeat: .list, using: &rng) == last)
    }

    @Test func turningShuffleOffContinuesInListOrderAfterTheCurrentTune() {
        var rng = SplitMix64(seed: 9)
        var order = order(ids, shuffled: true, startAt: "c")
        order.setShuffled(false, using: &rng)
        #expect(order.current == "c")
        #expect(order.position == 3)
        #expect(order.next(repeat: .off, using: &rng) == "d")
        #expect(order.next(repeat: .off, using: &rng) == "e")
        #expect(order.next(repeat: .off, using: &rng) == nil)
    }

    @Test func jumpRejectsATuneOutsideTheQueueAndStaysPut() {
        var order = order(ids, startAt: "c")
        let strayed = order.jump(to: "zzz")
        #expect(strayed == false)
        #expect(order.current == "c")
    }

    @Test func anEmptyListHasNothingToPlay() {
        var rng = SplitMix64(seed: 11)
        var order = order([], shuffled: true)
        #expect(order.current == nil)
        #expect(order.count == 0)
        #expect(order.position == 0)
        #expect(order.next(repeat: .list, using: &rng) == nil)
        #expect(order.previous() == nil)
        order.setShuffled(false, using: &rng)
        #expect(order.current == nil)
    }

    // MARK: Following the source

    /// A shuffled order of `ids` moved on to its third key, so keys lie on both sides of the
    /// current one.
    private func shuffledMidway(seed: UInt64, rng: inout SplitMix64) -> PlayQueueOrder {
        var order = order(ids, shuffled: true, seed: seed)
        for _ in 0..<2 { _ = order.next(repeat: .off, using: &rng) }
        return order
    }

    @Test(arguments: 0..<40 as Range<UInt64>)
    func aKeyAddedDuringShufflePlaysOnceAfterTheCurrentKey(seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        var order = shuffledMidway(seed: seed, rng: &rng)
        let current = try #require(order.current)
        order.follow(ids + ["f"], playable: everyKey, using: &rng)
        #expect(order.current == current)
        #expect(order.position == 3)
        #expect(order.count == 6)
        let played = drain(&order, rng: &rng)
        #expect(played.filter { $0 == "f" }.count == 1)
    }

    @Test(arguments: 0..<40 as Range<UInt64>)
    func aKeyRemovedDuringShuffleNeverPlays(seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        var order = shuffledMidway(seed: seed, rng: &rng)
        let current = try #require(order.current)
        let removed = try #require(ids.first { $0 != current })
        order.follow(ids.filter { $0 != removed }, playable: everyKey, using: &rng)
        #expect(order.count == 4)
        var played = drain(&order, rng: &rng)
        // Round again with repeat list, which reshuffles what is left.
        played.append(try #require(order.next(repeat: .list, using: &rng)))
        played += drain(&order, rng: &rng).dropFirst()
        #expect(!played.contains(removed))
    }

    @Test(arguments: 0..<40 as Range<UInt64>)
    func aReorderDuringShuffleLeavesTheShuffledOrder(seed: UInt64) {
        var rng = SplitMix64(seed: seed)
        var order = shuffledMidway(seed: seed, rng: &rng)
        var untouched = order
        order.follow(ids.reversed(), playable: everyKey, using: &rng)
        #expect(drain(&order, rng: &rng) == drain(&untouched, rng: &rng))
    }

    @Test(arguments: 0..<200 as Range<UInt64>)
    func repeatListReshufflesAFollowedQueueWithoutStartingOnTheLastKey(seed: UInt64) throws {
        var rng = SplitMix64(seed: seed)
        var order = order(["a", "b", "c"], shuffled: true, seed: seed)
        order.follow(["a", "b", "c", "d"], playable: everyKey, using: &rng)
        while order.position < order.count { _ = order.next(repeat: .list, using: &rng) }
        let last = try #require(order.current)
        let first = try #require(order.next(repeat: .list, using: &rng))
        #expect(first != last)
        #expect(order.position == 1)
        #expect(order.count == 4)
    }

    @Test func repeatOneMovesOnFromACurrentKeyTheSourceRemoved() {
        var rng = SplitMix64(seed: 12)
        var order = order(["a", "b", "c"], startAt: "b")
        order.follow(["a", "c"], playable: everyKey, using: &rng)
        #expect(order.current == "b")
        #expect(order.afterFinish(repeat: .one, using: &rng) == "c")
        #expect(order.count == 2)
    }

    @Test func aRemovedCurrentKeyWrapsWithRepeatListAndLeavesTheQueue() {
        var rng = SplitMix64(seed: 13)
        var order = order(["a", "b", "c"], startAt: "c")
        order.follow(["a", "b"], playable: everyKey, using: &rng)
        #expect(order.position == 3)
        #expect(order.next(repeat: .list, using: &rng) == "a")
        #expect(order.count == 2)
    }

    @Test func turningShuffleOffKeepsARemovedCurrentKeyInItsOldPlace() {
        var rng = SplitMix64(seed: 14)
        var order = order(ids, shuffled: true, startAt: "c")
        order.follow(["a", "b", "d", "e"], playable: everyKey, using: &rng)
        order.setShuffled(false, using: &rng)
        #expect(order.current == "c")
        #expect(order.position == 3)
        #expect(order.next(repeat: .off, using: &rng) == "d")
        #expect(order.position == 3)
        #expect(order.count == 4)
    }

    @Test func aQueuedKeyThatCannotPlayStaysAndAnAddedOneJoinsOnlyIfItCanPlay() {
        var rng = SplitMix64(seed: 15)
        var order = order(["a", "b", "c"])
        // b stays though it cannot play now; d joins, e cannot play and stays out.
        order.follow(["a", "b", "c", "d", "e"], playable: ["a", "c", "d"], using: &rng)
        #expect(order.count == 4)
        #expect(order.next(repeat: .off, using: &rng) == "b")
        #expect(order.next(repeat: .off, using: &rng) == "c")
        #expect(order.next(repeat: .off, using: &rng) == "d")
        #expect(order.next(repeat: .off, using: &rng) == nil)
    }
}
