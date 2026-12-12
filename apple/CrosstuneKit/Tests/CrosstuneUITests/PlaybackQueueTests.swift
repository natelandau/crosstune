import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneWidgetData
import Foundation
import Testing

@testable import CrosstuneUI

/// Notes whether next and previous are offered, and presses them as the system would.
@MainActor
final class FakeTrackCommands: TrackCommands {
    private(set) var isEnabled = false
    private(set) var nextAvailable = false
    private(set) var previousAvailable = false
    /// Every value next's availability has taken, so a brief offer cannot go unseen.
    private(set) var nextOffers: [Bool] = []
    private var onNext: (@MainActor () -> Void)?
    private var onPrevious: (@MainActor () -> Void)?

    func enable(
        nextAvailable: Bool, previousAvailable: Bool, next: @escaping @MainActor () -> Void,
        previous: @escaping @MainActor () -> Void
    ) {
        isEnabled = true
        self.nextAvailable = nextAvailable
        self.previousAvailable = previousAvailable
        nextOffers.append(nextAvailable)
        onNext = next
        onPrevious = previous
    }

    func setAvailable(next: Bool, previous: Bool) {
        nextAvailable = next
        previousAvailable = previous
        nextOffers.append(next)
    }

    func disable() {
        isEnabled = false
        nextAvailable = false
        previousAvailable = false
        onNext = nil
        onPrevious = nil
    }

    func pressNext() { onNext?() }
    func pressPrevious() { onPrevious?() }
}

/// Answers each tune from `items`, read when asked so a test can change it mid-play, and holds
/// the tunes in `holding` until the test releases them.
@MainActor
private final class FakeResolver {
    var items: [String: PlayerItem]
    var holding: Set<String> = []
    private var held: [String: CheckedContinuation<Void, Never>] = [:]
    private(set) var asked: [String] = []
    /// The tunes whose answers have come back, in order.
    private(set) var answered: [String] = []

    init(_ items: [String: PlayerItem]) {
        self.items = items
    }

    private(set) var sources: [QueueSource] = []

    func resolve(_ source: QueueSource, _ tuneID: String) async -> CrosstuneUI.PlaybackQueue.Turn? {
        asked.append(tuneID)
        sources.append(source)
        if holding.contains(tuneID) { await withCheckedContinuation { held[tuneID] = $0 } }
        answered.append(tuneID)
        return items[tuneID].map { CrosstuneUI.PlaybackQueue.Turn(title: "Tune \(tuneID)", item: $0) }
    }

    func isHolding(_ tuneID: String) -> Bool { held[tuneID] != nil }

    func release(_ tuneID: String) {
        holding.remove(tuneID)
        held.removeValue(forKey: tuneID)?.resume()
    }
}

private let listName = "Session"

private func recording(_ tune: String) -> PlayerItem {
    let row = Recording(
        id: "r\(tune)", tuneID: tune, source: "microphone", addedAt: noon, label: "Recording \(tune)", state: "ready")
    return .recording(row, tuneTitle: "Tune \(tune)")
}

private func song(_ tune: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> PlayerItem {
    let track = ["a": "1440833091", "b": "1440833092", "c": "1440833093"][tune] ?? "1440833099"
    let url = "https://music.apple.com/us/album/the-silver-spear/1440833081?i=\(track)"
    let link = RecordingLink(
        id: "l\(tune)", tuneID: tune, url: url, provider: "apple_music", providerRef: detectProvider(url).providerRef)
    return try #require(PlayerItem.link(link), sourceLocation: sourceLocation)
}

private func video(_ id: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> PlayerItem {
    let url = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
    let link = RecordingLink(
        id: id, tuneID: "t1", url: url, provider: "youtube", providerRef: detectProvider(url).providerRef)
    return try #require(PlayerItem.link(link), sourceLocation: sourceLocation)
}

private func audioFile(_ recordingID: String) -> RecordingAudioFile {
    RecordingAudioFile(
        url: URL(filePath: "/tmp/\(recordingID).m4a"), file: RecordingFile(id: recordingID, localState: .downloaded))
}

private func songKind(_ tune: String, sourceLocation: SourceLocation = #_sourceLocation) throws -> AppleMusicItem {
    try #require(try song(tune, sourceLocation: sourceLocation).link?.appleMusic, sourceLocation: sourceLocation)
}

@MainActor
@Suite final class PlaybackQueueTests {
    private struct Fixture {
        let player: PlayerModel
        let audio: FakeAudio
        let music: FakeMusic
        let commands: FakeTrackCommands
        let resolver: FakeResolver
        let playback: CrosstuneUI.PlaybackQueue
    }

    private let suite = TemporaryDefaults("PlaybackQueueTests")
    private var defaults: UserDefaults { suite.defaults }

    private func fixture(_ items: [String: PlayerItem]? = nil) -> Fixture {
        let audio = FakeAudio()
        let music = FakeMusic()
        let player = PlayerModel(audio: audio, appleMusic: AppleMusic(access: FakeAccess(.fullTracks), player: music))
        player.audioSource = { audioFile($0) }
        let commands = FakeTrackCommands()
        // A length above zero, so each finish counts as a tune that played.
        audio.duration = 60
        let resolver = FakeResolver(
            items ?? [
                "a": recording("a"), "b": recording("b"), "c": recording("c"), "d": recording("d"), "e": recording("e"),
            ])
        let playback = CrosstuneUI.PlaybackQueue(
            player: player, commands: commands, defaults: defaults, rng: SplitMix64(seed: 1))
        playback.resolve = { await resolver.resolve($0, $1) }
        return Fixture(
            player: player, audio: audio, music: music, commands: commands, resolver: resolver, playback: playback)
    }

    private func start(_ fixture: Fixture, _ keys: [QueueKey] = ["a", "b", "c"], at key: QueueKey? = nil) {
        fixture.playback.startList(listID: "list1", name: listName, keys: keys, shuffled: false, at: key)
    }

    private func playing(_ fixture: Fixture, _ itemID: String, sourceLocation: SourceLocation = #_sourceLocation)
        async throws
    {
        try await eventually(sourceLocation: sourceLocation) {
            fixture.player.item?.id == itemID && fixture.player.transport?.isPlaying == true
        }
    }

    private func loads(_ fixture: Fixture) -> Int {
        fixture.audio.calls.count(where: { $0 == "load" })
    }

    @Test func playsInOrderAndAdvancesOnFinish() async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        #expect(fixture.playback.isActive)
        #expect(fixture.playback.listID == "list1")
        #expect(fixture.playback.sourceName == listName)
        #expect(fixture.playback.currentKey == "a")
        #expect(fixture.playback.position == 1)
        #expect(fixture.playback.count == 3)
        #expect(fixture.commands.isEnabled)
        #expect(fixture.player.queue === fixture.playback)
        #expect(fixture.audio.nowPlaying == NowPlaying(title: "Tune a", tuneTitle: listName))

        fixture.audio.end(.finished)
        try await playing(fixture, "rb")
        #expect(fixture.playback.position == 2)
        fixture.audio.end(.finished)
        try await playing(fixture, "rc")
        #expect(fixture.playback.position == 3)

        // With repeat off the playlist ends on the last tune, paused.
        fixture.audio.end(.finished)
        try await eventually { !fixture.playback.isActive }
        #expect(fixture.player.item?.id == "rc")
        #expect(fixture.player.queue == nil)
        #expect(fixture.audio.isPlaying == false)
        #expect(fixture.commands.isEnabled == false)
        #expect(fixture.playback.endMessage == nil)
        #expect(fixture.resolver.asked == ["a", "b", "c"])
    }

    @Test func startingFromAReportStopsWhatWasLoadedAtOnce() async throws {
        let fixture = fixture()
        fixture.player.play(recording("x"))
        try await playing(fixture, "rx")
        fixture.resolver.holding = ["a"]
        let report = PlaylistReport(playable: ["a", "b"], total: 2)
        fixture.playback.startList(listID: "list1", name: listName, report: report, shuffled: false)
        // The first tune is still resolving, and what was loaded is already gone.
        try await eventually { fixture.resolver.isHolding("a") }
        #expect(fixture.player.item == nil)
        fixture.resolver.release("a")
        try await playing(fixture, "ra")
    }

    @Test func startDropsARepeatedTune() async throws {
        let fixture = fixture()
        start(fixture, ["a", "b", "a"])
        try await playing(fixture, "ra")
        #expect(fixture.playback.count == 2)
    }

    @Test func skipsAnUnresolvableTune() async throws {
        let fixture = fixture(["a": recording("a"), "c": recording("c")])
        start(fixture)
        try await playing(fixture, "ra")
        fixture.audio.end(.finished)
        try await playing(fixture, "rc")
        #expect(fixture.resolver.asked == ["a", "b", "c"])
        #expect(fixture.playback.position == 3)
    }

    @Test func skipsWhenThePlayerCouldNotPlay() async throws {
        let fixture = fixture()
        fixture.player.audioSource = { id in
            guard id != "rb" else { return nil }
            return audioFile(id)
        }
        start(fixture)
        try await playing(fixture, "ra")
        fixture.audio.end(.finished)
        try await playing(fixture, "rc")
        #expect(fixture.resolver.asked == ["a", "b", "c"])
    }

    @Test func stopsAfterOneFailedPassWithRepeatList() async throws {
        let fixture = fixture([:])
        fixture.playback.cycleRepeat()
        #expect(fixture.playback.repeatMode == .list)
        start(fixture, at: "b")
        try await eventually { !fixture.playback.isActive }
        #expect(fixture.playback.endMessage == PlaybackQueueText.nothingLeft)
        #expect(fixture.resolver.asked == ["b", "c", "a"])
        #expect(fixture.player.isLoaded == false)
        #expect(fixture.player.queue == nil)
        #expect(fixture.commands.isEnabled == false)
    }

    @Test func failingTunesAfterOneThatPlayedStopWithTheMessage() async throws {
        let fixture = fixture()
        fixture.playback.cycleRepeat()
        start(fixture)
        try await playing(fixture, "ra")
        fixture.resolver.items = [:]
        fixture.audio.end(.finished)
        try await eventually { !fixture.playback.isActive }
        #expect(fixture.playback.endMessage == PlaybackQueueText.nothingLeft)
        #expect(fixture.resolver.asked == ["a", "b", "c", "a"])
        #expect(fixture.player.isLoaded == false)
    }

    @Test func aStaleResolveNeverPlays() async throws {
        let fixture = fixture()
        fixture.resolver.holding = ["a"]
        start(fixture)
        try await eventually { fixture.resolver.isHolding("a") }
        fixture.playback.next()
        try await playing(fixture, "rb")
        fixture.resolver.release("a")
        try await eventually { fixture.resolver.answered.contains("a") }
        #expect(fixture.player.item?.id == "rb")
        #expect(loads(fixture) == 1)
        #expect(fixture.playback.currentKey == "b")
        #expect(fixture.playback.position == 2)
    }

    @Test func musicKitNextGoesToTheNextTune() async throws {
        let fixture = fixture(["a": try song("a"), "b": try song("b")])
        start(fixture, ["a", "b"])
        try await playing(fixture, "la")
        fixture.music.end(.next)
        try await playing(fixture, "lb")
        #expect(fixture.music.loaded == [try songKind("a"), try songKind("b")])
        #expect(fixture.music.guardedLoads == [true, true])
    }

    @Test func musicKitPreviousPastThreeSecondsReplaysTheSong() async throws {
        let fixture = fixture(["a": try song("a"), "b": try song("b")])
        start(fixture, ["a", "b"], at: "b")
        try await playing(fixture, "lb")
        fixture.music.end(.previous(elapsed: 5))
        try await eventually { fixture.music.loaded.count == 2 && fixture.music.isPlaying }
        #expect(fixture.music.loaded == [try songKind("b"), try songKind("b")])
        #expect(fixture.player.item?.id == "lb")
        #expect(fixture.playback.position == 2)
    }

    @Test func musicKitPreviousWithinThreeSecondsGoesBack() async throws {
        let fixture = fixture(["a": try song("a"), "b": try song("b")])
        start(fixture, ["a", "b"], at: "b")
        try await playing(fixture, "lb")
        fixture.music.end(.previous(elapsed: 2))
        try await playing(fixture, "la")
        #expect(fixture.playback.position == 1)

        // At the first tune it replays.
        fixture.music.end(.previous(elapsed: 1))
        try await eventually { fixture.music.loaded.count == 3 && fixture.music.isPlaying }
        #expect(fixture.music.loaded.last == (try songKind("a")))
        #expect(fixture.playback.position == 1)
    }

    @Test func musicKitPreviousWaitsForMusicKitToSettle() async throws {
        let fixture = fixture(["a": try song("a"), "b": try song("b"), "c": try song("c")])
        fixture.music.holdsSettles = true
        start(fixture, at: "b")
        try await playing(fixture, "lb")
        fixture.music.end(.previous(elapsed: 1))
        try await eventually { fixture.music.isHoldingSettle }
        #expect(fixture.music.loaded.count == 1)
        #expect(fixture.resolver.asked == ["b"])
        fixture.music.releaseSettle()
        try await playing(fixture, "la")

        // A next while it waits wins over the previous.
        fixture.music.end(.previous(elapsed: 1))
        try await eventually { fixture.music.isHoldingSettle }
        fixture.playback.next()
        try await playing(fixture, "lb")
        fixture.music.releaseSettle()
        try await eventually { fixture.music.settled == 2 }
        #expect(fixture.player.item?.id == "lb")
        #expect(fixture.playback.position == 2)
        #expect(fixture.resolver.asked == ["b", "a", "b"])
    }

    @Test func jumpToAnUnplayableTuneReturnsFalse() async throws {
        let fixture = fixture(["a": recording("a"), "c": recording("c")])
        start(fixture)
        try await playing(fixture, "ra")
        #expect(await fixture.playback.jump(to: "b") == false)
        #expect(fixture.player.item?.id == "ra")
        #expect(fixture.playback.position == 1)

        // The tune still playing carries on through the playlist.
        fixture.audio.end(.finished)
        try await playing(fixture, "rc")

        #expect(await fixture.playback.jump(to: "a"))
        try await playing(fixture, "ra")
        #expect(fixture.playback.position == 1)
        #expect(fixture.playback.currentKey == "a")
    }

    @Test func aDeletedTuneIsSkippedWhenItsTurnComes() async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        fixture.resolver.items["b"] = nil
        fixture.audio.end(.finished)
        try await playing(fixture, "rc")
        #expect(fixture.playback.position == 3)
    }

    @Test func aPinChangedMidPlayAppliesFromTheNextTune() async throws {
        let fixture = fixture(["a": recording("a"), "b": recording("b")])
        start(fixture, ["a", "b"])
        try await playing(fixture, "ra")
        fixture.resolver.items = ["a": try song("a"), "b": try song("b")]
        #expect(fixture.player.item?.id == "ra")
        #expect(loads(fixture) == 1)
        fixture.audio.end(.finished)
        try await playing(fixture, "lb")
        #expect(fixture.music.loaded == [try songKind("b")])
    }

    /// Close Player, from the bar, the full player, or the Now Playing panel, ends the list and
    /// takes down whatever showed it.
    @Test func closeEndsThePlaylistAndClosesThePlayer() async throws {
        let fixture = fixture()
        let window = UUID()
        start(fixture)
        try await playing(fixture, "ra")
        fixture.player.showPlayer(in: window, recordingPage: nil)
        #expect(fixture.player.showsExpanded(in: window))
        #expect(NowPlayingPanel.isShown(isOpen: true, fixture.player, fixture.playback, in: window))

        PlayerBar.closePlayer(fixture.player, fixture.playback)
        #expect(fixture.player.showsExpanded(in: window) == false)
        #expect(NowPlayingPanel.isShown(isOpen: true, fixture.player, fixture.playback, in: window) == false)
        #expect(PlayerBar.isShown(fixture.player, fixture.playback, in: window) == false)
        #expect(fixture.playback.isActive == false)
        #expect(fixture.playback.listID == nil)
        #expect(fixture.playback.currentKey == nil)
        #expect(fixture.playback.count == 0)
        #expect(fixture.playback.endMessage == nil)
        #expect(fixture.commands.isEnabled == false)
        #expect(fixture.player.isLoaded == false)
    }

    @Test func aWidgetPausesAndResumesThePlayingList() async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        await fixture.playback.pause()
        #expect(fixture.audio.isPlaying == false)
        #expect(fixture.playback.isActive)
        await fixture.playback.resume()
        #expect(fixture.audio.isPlaying)
    }

    /// A widget's Pause and Resume do nothing while the player holds what the list has left.
    @Test(arguments: [false, true])
    func aWidgetControlLeavesWhatPlaysOutsideTheList(pause: Bool) async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        fixture.playback.end(.closed)
        if pause {
            await fixture.playback.pause()
            #expect(fixture.audio.isPlaying)
        } else {
            fixture.audio.pause()
            await fixture.playback.resume()
            #expect(fixture.audio.isPlaying == false)
        }
    }

    @Test func endLeavesTheLoadedTune() async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        fixture.playback.end(.closed)
        #expect(fixture.playback.isActive == false)
        #expect(fixture.commands.isEnabled == false)
        #expect(fixture.player.queue == nil)
        #expect(fixture.player.item?.id == "ra")
        // The tune's end no longer reaches the playlist.
        let asked = fixture.resolver.asked
        fixture.audio.end(.finished)
        fixture.music.end(.next)
        #expect(fixture.resolver.asked == asked)
        #expect(fixture.player.item?.id == "ra")
        #expect(loads(fixture) == 1)
    }

    @Test func repeatAndShuffleSurviveARestart() {
        let fixture = fixture()
        fixture.playback.cycleRepeat()
        fixture.playback.setShuffled(true)
        #expect(defaults.string(forKey: "listPlayback.repeat") == "list")
        #expect(defaults.bool(forKey: "listPlayback.shuffle"))

        let again = CrosstuneUI.PlaybackQueue(player: fixture.player, commands: FakeTrackCommands(), defaults: defaults)
        #expect(again.repeatMode == .list)
        #expect(again.isShuffled)
        again.cycleRepeat()
        again.cycleRepeat()
        #expect(again.repeatMode == .off)
        #expect(
            CrosstuneUI.PlaybackQueue(player: fixture.player, commands: FakeTrackCommands(), defaults: defaults)
                .repeatMode == .off)
    }

    @Test func resolvesEachTuneWithinThePlayingList() async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        #expect(fixture.resolver.sources == [.list(id: "list1")])
    }

    @Test func startFromAReportPlaysOnlyTheTunesThatWillPlay() async throws {
        let fixture = fixture()
        let report = PlaylistReport(playable: ["a", "c"], total: 3)
        fixture.playback.startList(listID: "list1", name: listName, report: report, shuffled: false)
        try await playing(fixture, "ra")
        #expect(fixture.playback.count == 2)
        fixture.audio.end(.finished)
        try await playing(fixture, "rc")
        #expect(fixture.playback.position == 2)
        #expect(fixture.resolver.asked == ["a", "c"])
    }

    @Test func theBarAndNowPlayingNameTheTuneNotItsSource() async throws {
        let fixture = fixture(["a": recording("a"), "b": try song("b")])
        start(fixture, ["a", "b"])
        try await playing(fixture, "ra")
        #expect(fixture.player.title != "Tune a")
        #expect(fixture.playback.title == "Tune a")
        #expect(PlayerBar.title(fixture.player, fixture.playback) == "Tune a")
        #expect(PlayerBar.showLabel(fixture.player, playback: fixture.playback).contains("Tune a"))
        fixture.audio.end(.finished)
        try await playing(fixture, "lb")
        #expect(PlayerBar.title(fixture.player, fixture.playback) == "Tune b")

        // Played on its own, the bar names what the player holds.
        fixture.playback.end(.closed)
        #expect(PlayerBar.title(fixture.player, fixture.playback) == fixture.player.title)
    }

    @Test func theBarTitleAndPositionChangeTogetherWhenTheNextTuneLoads() async throws {
        let fixture = fixture()
        start(fixture, ["a", "b"])
        try await playing(fixture, "ra")
        fixture.resolver.holding = ["b"]
        fixture.playback.next()
        try await eventually { fixture.resolver.isHolding("b") }
        #expect(fixture.playback.currentKey == "b")
        #expect(PlayerBar.title(fixture.player, fixture.playback) == "Tune a")
        #expect(fixture.playback.position == 1)
        fixture.resolver.release("b")
        try await playing(fixture, "rb")
        #expect(PlayerBar.title(fixture.player, fixture.playback) == "Tune b")
        #expect(fixture.playback.position == 2)
    }

    @Test func aSecondNextAtTheEndPausesTheTuneStillPlaying() async throws {
        let fixture = fixture()
        start(fixture, ["a", "b"])
        try await playing(fixture, "ra")
        fixture.resolver.holding = ["b"]
        fixture.playback.next()
        try await eventually { fixture.resolver.isHolding("b") }
        fixture.playback.next()
        #expect(fixture.playback.isActive == false)
        #expect(fixture.audio.isPlaying == false)
        fixture.resolver.release("b")
        try await eventually { fixture.resolver.answered.contains("b") }
        #expect(fixture.player.item?.id == "ra")
    }

    @Test func aZeroLengthTrackDoesNotCountAsPlayed() async throws {
        let fixture = fixture(["a": recording("a")])
        fixture.audio.duration = 0
        fixture.playback.cycleRepeat()
        start(fixture)
        try await playing(fixture, "ra")
        fixture.audio.end(.finished)
        try await eventually { self.loads(fixture) == 2 && fixture.audio.isPlaying }
        fixture.audio.end(.finished)
        try await eventually { !fixture.playback.isActive }
        #expect(fixture.playback.endMessage == PlaybackQueueText.nothingLeft)
    }

    @Test func aTrackThatPlayedLetsRepeatGoRound() async throws {
        let fixture = fixture(["a": recording("a")])
        fixture.playback.cycleRepeat()
        start(fixture)
        try await playing(fixture, "ra")
        for round in 2...3 {
            fixture.audio.end(.finished)
            try await eventually { self.loads(fixture) == round && fixture.audio.isPlaying }
        }
        #expect(fixture.playback.isActive)
    }

    @Test func settlesOnceTheNewTuneLoads() async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        #expect(fixture.playback.isSettled)
        fixture.resolver.holding = ["b"]
        fixture.playback.next()
        #expect(fixture.playback.isSettled == false)
        try await eventually { fixture.resolver.isHolding("b") }
        fixture.resolver.release("b")
        try await playing(fixture, "rb")
        #expect(fixture.playback.isSettled)
    }

    enum Drop: CaseIterable {
        case limitChanged
        case deleted
    }

    /// The recording is paused from the player's own transport, as the Now Playing controls do.
    @Test(arguments: Drop.allCases, [true, false])
    func aDroppedRecordingHandsItsPauseToTheNextTune(drop: Drop, paused: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        // `ra` is the newest, so a limit of two holds it back.
        try await store.write { writer in
            for (index, id) in ["rb", "rc", "ra"].enumerated() {
                try Recording(
                    id: id, createdAt: Timestamp(noon.date.addingTimeInterval(Double(index))),
                    serverSeq: Int64(index + 1), tuneID: nil, source: "microphone", state: "ready"
                ).insert(writer.db)
            }
        }
        let plan = PlanModel(store: store)
        try await eventually { plan.isLoaded }
        let fixture = fixture()
        fixture.player.plan = plan
        start(fixture)
        try await playing(fixture, "ra")
        if paused { fixture.player.transport?.pause() }

        switch drop {
        case .limitChanged:
            try await store.write { writer in
                try Entitlement(id: "e-1", createdAt: noon, premiumQuotaBytes: 10, freeRecordingLimit: 2)
                    .upsert(writer.db)
            }
        case .deleted:
            let row = deleted(try #require(recording("a").recording))
            fixture.player.recordingChanged(id: "ra", to: row, audioFile: nil, tuneTitle: nil)
        }

        // The load settles whether the tune plays in the turn that marks it loaded.
        try await eventually { fixture.player.item?.id == "rb" && fixture.player.recordingAudio == .loaded }
        #expect(fixture.audio.isPlaying == !paused)
        #expect(fixture.playback.isActive)
    }

    /// The widgets show playing through a tune change, so each change does not write and reload
    /// them twice.
    @Test func aTuneChangeKeepsTheWidgetsPlayingUntilPaused() async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        fixture.resolver.holding = ["b"]
        fixture.playback.next()
        try await eventually { fixture.resolver.isHolding("b") }
        let whileResolving = WidgetListPlayback(fixture.playback)?.isPlaying
        fixture.resolver.release("b")
        try await playing(fixture, "rb")
        await fixture.playback.pause()

        #expect(whileResolving == true)
        try await eventually { WidgetListPlayback(fixture.playback)?.isPlaying == false }
    }

    /// The widgets offer Pause through a tune change, so a Pause made then holds once the next
    /// tune loads.
    @Test func aPauseDuringATuneChangeHolds() async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        fixture.resolver.holding = ["b"]
        fixture.playback.next()
        try await eventually { fixture.resolver.isHolding("b") }

        await fixture.playback.pause()
        fixture.resolver.release("b")

        try await eventually { fixture.player.item?.id == "rb" && fixture.player.transport != nil }
        #expect(fixture.audio.isPlaying == false)
        #expect(WidgetListPlayback(fixture.playback)?.isPlaying == false)
    }

    /// A jump to a tune with nothing to play replaces the turn that was resolving, so nothing
    /// will start and the widgets must not keep offering Pause.
    @Test func aFailedJumpLeavesTheWidgetsOnPlayWhenNothingPlays() async throws {
        let fixture = fixture(["a": recording("a"), "b": recording("b")])
        fixture.resolver.holding = ["a"]
        start(fixture)
        try await eventually { fixture.resolver.isHolding("a") }

        let jumped = await fixture.playback.jump(to: "c")

        #expect(jumped == false)
        #expect(WidgetListPlayback(fixture.playback)?.isPlaying == false)
        fixture.resolver.release("a")
    }

    @Test func shuffleOnDuringPlayShufflesOnlyTheTunesAhead() async throws {
        let fixture = fixture()
        start(fixture, ["a", "b", "c", "d", "e"], at: "b")
        try await playing(fixture, "rb")
        fixture.playback.setShuffled(true)
        #expect(fixture.playback.isShuffled)
        #expect(fixture.playback.position == 2)
        #expect(fixture.playback.currentKey == "b")
        #expect(self.loads(fixture) == 1)
        var played: [String] = []
        for position in 3...5 {
            fixture.playback.next()
            try await eventually {
                fixture.playback.position == position && fixture.audio.isPlaying && self.loads(fixture) == position - 1
            }
            played.append(try #require(fixture.playback.currentKey))
        }
        #expect(played.sorted() == ["c", "d", "e"])
    }

    @Test func shuffleOffDuringPlayGoesOnInListOrder() async throws {
        let fixture = fixture()
        fixture.playback.startList(
            listID: "list1", name: listName, keys: ["a", "b", "c", "d", "e"], shuffled: true, at: "c")
        try await playing(fixture, "rc")
        fixture.playback.setShuffled(false)
        #expect(fixture.playback.isShuffled == false)
        #expect(fixture.playback.position == 3)
        #expect(self.loads(fixture) == 1)
        fixture.playback.next()
        try await playing(fixture, "rd")
        fixture.playback.next()
        try await playing(fixture, "re")
    }

    @Test func aJumpWhileTheNextTuneResolvesWins() async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        fixture.resolver.holding = ["b"]
        fixture.playback.next()
        try await eventually { fixture.resolver.isHolding("b") }
        #expect(await fixture.playback.jump(to: "c"))
        try await playing(fixture, "rc")
        fixture.resolver.release("b")
        try await eventually { fixture.resolver.answered.contains("b") }
        #expect(fixture.player.item?.id == "rc")
        #expect(fixture.playback.currentKey == "c")
        #expect(fixture.playback.position == 3)
    }

    @Test func aSecondStartReplacesTheFirstWhileItResolves() async throws {
        let fixture = fixture()
        fixture.resolver.holding = ["a"]
        start(fixture)
        try await eventually { fixture.resolver.isHolding("a") }
        fixture.playback.startList(listID: "list2", name: "Other", keys: ["c"], shuffled: false)
        try await playing(fixture, "rc")
        fixture.resolver.release("a")
        try await eventually { fixture.resolver.answered.contains("a") }
        #expect(fixture.player.item?.id == "rc")
        #expect(fixture.playback.listID == "list2")
        #expect(fixture.playback.count == 1)
        #expect(self.loads(fixture) == 1)
    }

    // MARK: Following the source

    @Test func repeatOneMovesOnWhenThePlayingTuneWasRemovedFromTheList() async throws {
        let fixture = fixture()
        fixture.playback.cycleRepeat()
        fixture.playback.cycleRepeat()
        start(fixture, at: "b")
        try await playing(fixture, "rb")
        fixture.playback.follow(["a", "c"], playable: ["a", "c"])
        #expect(fixture.playback.currentKey == "b")
        fixture.audio.end(.finished)
        try await playing(fixture, "rc")
        #expect(fixture.playback.position == 2)
        #expect(fixture.playback.count == 2)
    }

    @Test func aTuneThatCannotPlayStaysQueuedAndIsPassedOver() async throws {
        let fixture = fixture()
        start(fixture, ["a", "b"])
        try await playing(fixture, "ra")
        fixture.resolver.items["b"] = nil
        fixture.playback.follow(["a", "b", "c"], playable: ["a", "c"])
        #expect(fixture.playback.count == 3)
        fixture.audio.end(.finished)
        try await playing(fixture, "rc")
        #expect(fixture.resolver.asked == ["a", "b", "c"])
    }

    // MARK: A tune page's sources

    private func startTune(_ fixture: Fixture, _ keys: [QueueKey], at key: QueueKey? = nil) {
        fixture.playback.startTune(tuneID: "t1", title: "The Silver Spear", keys: keys, at: key)
    }

    @Test func remoteNextMovesATuneQueueWhileAnEmbedPlays() async throws {
        let fixture = fixture([
            TuneSourceKey.link(id: "v").key: try video("v"),
            TuneSourceKey.recording(id: "r1").key: recording("1"),
        ])
        startTune(fixture, ["link:v", "recording:r1"])
        try await eventually { fixture.player.item?.id == "v" && fixture.player.linkAudio == .embed }
        #expect(fixture.playback.source == .tune(id: "t1"))
        #expect(fixture.playback.sourceName == "The Silver Spear")
        #expect(fixture.commands.isEnabled)
        fixture.commands.pressNext()
        try await playing(fixture, "r1")
        #expect(fixture.playback.currentKey == "recording:r1")
        #expect(fixture.playback.position == 2)
        #expect(fixture.resolver.sources == [.tune(id: "t1"), .tune(id: "t1")])
    }

    @Test func aRemoteNextMarksOnlyThePlayItEndsSystemControlled() async throws {
        let activity = ActivityFixture()
        let commands = FakeTrackCommands()
        let resolver = FakeResolver(["a": recording("a"), "b": recording("b")])
        let playback = CrosstuneUI.PlaybackQueue(
            player: activity.player, commands: commands, defaults: defaults, rng: SplitMix64(seed: 1))
        playback.resolve = { await resolver.resolve($0, $1) }
        playback.startList(listID: "list1", name: listName, keys: ["a", "b"], shuffled: false, at: nil)
        try await eventually { activity.player.item?.id == "ra" && activity.audio.isPlaying }
        try await activity.heard(playing: true)
        activity.clock.advance(12_000)
        commands.pressNext()
        try await eventually { activity.player.item?.id == "rb" && activity.audio.isPlaying }
        try await activity.fed { $0.playing && $0.loaded?.id == "rb" }
        activity.clock.advance(12_000)
        activity.player.close()
        try await eventually { activity.sent("playback_ended").count == 2 }
        let reports = activity.sent("playback_ended")
        let first = try #require(reports.first { $0["recording_id"] == .string("ra") })
        let second = try #require(reports.first { $0["recording_id"] == .string("rb") })
        #expect(first["system_controlled"] == .bool(true))
        #expect(second["system_controlled"] == .bool(false))
    }

    @Test func aTuneQueueHasNoShuffleOrRepeat() async throws {
        let fixture = fixture(["recording:r1": recording("1"), "recording:r2": recording("2")])
        startTune(fixture, ["recording:r1", "recording:r2"])
        try await playing(fixture, "r1")
        fixture.playback.cycleRepeat()
        fixture.playback.setShuffled(true)
        #expect(fixture.playback.repeatMode == .off)
        #expect(fixture.playback.isShuffled == false)
    }

    @Test func aTuneQueueKeepsTheListsShuffleAndRepeatForTheNextList() async throws {
        let fixture = fixture(["recording:r1": recording("1")])
        fixture.playback.cycleRepeat()
        fixture.playback.setShuffled(true)
        startTune(fixture, ["recording:r1"])
        try await playing(fixture, "r1")
        #expect(fixture.playback.repeatMode == .off)
        fixture.playback.end(.closed)
        #expect(fixture.playback.repeatMode == .list)
        #expect(fixture.playback.isShuffled)
    }

    @Test func aTuneQueueStopsPausedOnItsLastSource() async throws {
        let fixture = fixture(["recording:r1": recording("1"), "recording:r2": recording("2")])
        startTune(fixture, ["recording:r1", "recording:r2"], at: "recording:r2")
        try await playing(fixture, "r2")
        fixture.audio.end(.finished)
        try await eventually { !fixture.playback.isActive }
        #expect(fixture.player.item?.id == "r2")
        #expect(fixture.audio.isPlaying == false)
    }

    /// Stop on a link in its embed keeps the queue's place, and next loads the next link playing.
    @Test func stopKeepsTheQueuesPlaceAndNextLoadsTheNextLinkPlaying() async throws {
        let fixture = fixture([
            TuneSourceKey.link(id: "v").key: try video("v"), TuneSourceKey.link(id: "w").key: try video("w"),
        ])
        startTune(fixture, ["link:v", "link:w"])
        try await eventually { fixture.player.item?.id == "v" && fixture.player.embed != nil }
        fixture.player.toggleEmbed()
        #expect(fixture.playback.isActive)
        #expect(fixture.playback.currentKey == "link:v")
        fixture.playback.next()
        try await eventually { fixture.player.item?.id == "w" }
        #expect(fixture.player.embed != nil)
    }

    /// A row's Play on the loaded link stopped in its embed plays it again in place, as the bar's
    /// Play does, so the queue keeps its place.
    @Test func aRowsPlayOnTheStoppedLinkPlaysItAgainInPlace() async throws {
        let fixture = fixture([
            TuneSourceKey.link(id: "v").key: try video("v"), TuneSourceKey.link(id: "w").key: try video("w"),
        ])
        startTune(fixture, ["link:v", "link:w"])
        try await eventually { fixture.player.item?.id == "v" && fixture.player.embed != nil }
        let item = try #require(fixture.player.item)
        fixture.player.toggleEmbed()
        ListRowPlay.playAlone(
            item, loaded: true, listID: "list1", player: fixture.player, playbackQueue: fixture.playback)
        #expect(fixture.player.embed != nil)
        #expect(fixture.playback.isActive)
        #expect(fixture.playback.currentKey == "link:v")
    }

    @Test func aTuneQueueOnItsLastSourceCannotGoNext() async throws {
        let fixture = fixture([
            TuneSourceKey.recording(id: "r1").key: recording("1"), TuneSourceKey.link(id: "v").key: try video("v"),
        ])
        startTune(fixture, ["recording:r1", "link:v"], at: "link:v")
        try await eventually { fixture.player.item?.id == "v" && fixture.player.linkAudio == .embed }
        #expect(fixture.playback.canGoNext == false)
        #expect(fixture.playback.canGoPrevious)
        #expect(fixture.commands.nextAvailable == false)
        #expect(fixture.commands.previousAvailable)
        // The embed plays on, and the queue stays where it is.
        fixture.commands.pressNext()
        fixture.playback.next()
        #expect(fixture.playback.isActive)
        #expect(fixture.playback.currentKey == "link:v")
        #expect(fixture.player.linkAudio == .embed)

        fixture.commands.pressPrevious()
        try await playing(fixture, "r1")
        #expect(fixture.playback.canGoNext)
        #expect(fixture.commands.nextAvailable)
    }

    @Test func aOneItemQueueHasNoNextAndPreviousRestarts() async throws {
        let fixture = fixture()
        fixture.playback.cycleRepeat()
        start(fixture, ["a"])
        try await playing(fixture, "ra")
        #expect(fixture.playback.canGoNext == false)
        #expect(fixture.playback.canGoPrevious)
        #expect(fixture.commands.nextAvailable == false)
        #expect(fixture.commands.previousAvailable)
        fixture.audio.elapsed = 1
        fixture.commands.pressPrevious()
        #expect(fixture.audio.calls.last == "seek")
        #expect(fixture.player.item?.id == "ra")
    }

    @Test func aOneItemQueueNeverOffersNext() async throws {
        let fixture = fixture()
        start(fixture, ["a"])
        try await playing(fixture, "ra")
        #expect(fixture.commands.nextOffers.isEmpty == false)
        #expect(fixture.commands.nextOffers.contains(true) == false)
    }

    @Test func aTuneQueueEndsWhenMusicKitNextLeavesItsLastSong() async throws {
        let fixture = fixture(["recording:r1": recording("1"), "link:la": try song("a")])
        startTune(fixture, ["recording:r1", "link:la"], at: "link:la")
        try await playing(fixture, "la")
        fixture.music.end(.next)
        try await eventually { !fixture.playback.isActive }
        #expect(fixture.player.queue == nil)
        #expect(fixture.commands.isEnabled == false)
    }

    @Test func followKeepsTheCountCurrentWhileTheNextItemResolves() async throws {
        let fixture = fixture()
        start(fixture)
        try await playing(fixture, "ra")
        fixture.resolver.holding = ["b"]
        fixture.playback.next()
        try await eventually { fixture.resolver.isHolding("b") }
        fixture.playback.follow(["a", "b", "c", "d"], playable: ["a", "b", "c", "d"])
        #expect(fixture.playback.count == 4)
        fixture.resolver.release("b")
        try await playing(fixture, "rb")
        #expect(fixture.playback.position == 2)
        #expect(fixture.playback.count == 4)
    }

    @Test func aTuneQueueStartsAtTheChosenSource() async throws {
        let fixture = fixture(["recording:r1": recording("1"), "recording:r2": recording("2")])
        startTune(fixture, ["recording:r1", "recording:r2"], at: "recording:r2")
        try await playing(fixture, "r2")
        #expect(fixture.playback.position == 2)
        #expect(fixture.playback.count == 2)
        #expect(fixture.playback.listID == nil)
    }

    @Test func aSongInATuneQueuePlaysGuarded() async throws {
        let fixture = fixture(["link:la": try song("a"), "recording:r1": recording("1")])
        startTune(fixture, ["link:la", "recording:r1"])
        try await playing(fixture, "la")
        #expect(fixture.music.guardedLoads == [true])
        fixture.music.end(.next)
        try await playing(fixture, "r1")
    }
}

/// A queue started from a tune page or following its source in the store.
@MainActor
@Suite final class PlaybackQueueSourceTests {
    private let root = TemporaryRoot()
    private let suite = TemporaryDefaults("PlaybackQueueSourceTests")
    private let soldiersJoy = SampleCatalog.entries[0]

    private struct Fixture {
        let player: PlayerModel
        let audio: FakeAudio
        let resolver: FakeResolver
        let playback: CrosstuneUI.PlaybackQueue
    }

    private func fixture(_ items: [String: PlayerItem]) -> Fixture {
        let audio = FakeAudio()
        audio.duration = 60
        let player = PlayerModel(audio: audio, appleMusic: nil)
        player.audioSource = { audioFile($0) }
        let resolver = FakeResolver(items)
        let playback = CrosstuneUI.PlaybackQueue(
            player: player, commands: FakeTrackCommands(), defaults: suite.defaults, rng: SplitMix64(seed: 1))
        playback.resolve = { await resolver.resolve($0, $1) }
        return Fixture(player: player, audio: audio, resolver: resolver, playback: playback)
    }

    private func playing(_ fixture: Fixture, _ itemID: String, sourceLocation: SourceLocation = #_sourceLocation)
        async throws
    {
        try await eventually(sourceLocation: sourceLocation) {
            fixture.player.item?.id == itemID && fixture.player.transport?.isPlaying == true
        }
    }

    /// Follows the queue's source in `store` until the test ends, as the shell does.
    private func follow(_ fixture: Fixture, in store: CrosstuneStore) -> Task<Void, Never> {
        Task {
            await fixture.playback.followSource(in: store)
        }
    }

    /// Gives `tuneID` a recording held on this device, so a list can play it offline.
    private func putHeldRecording(
        _ store: CrosstuneStore, _ id: String, tuneID: String, origin: String = "own",
        position: Int = 0
    ) async throws {
        var draft = Recording(id: id, tuneID: tuneID, source: "microphone", addedAt: noon, state: "ready")
        draft.origin = origin
        draft.position = position
        let recording = draft
        try await store.write { writer in
            try writer.put(recording, at: noon)
            try RecordingFile(id: id, localState: .downloaded, fileName: "\(id).m4a").upsert(writer.db)
        }
    }

    /// Soldier's Joy's page: its own recording, an imported one placed before it, and its two links.
    private func tunePage() async throws -> TuneDetail {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        try await putHeldRecording(
            store, "imported", tuneID: soldiersJoy.tune.id, origin: "slippery_hill", position: -1)
        let settings = settingsID(clerkUserID: store.userID)
        let tuneID = soldiersJoy.tune.id
        return try #require(
            try await store.read { db in try TuneDetail.fetch(db, tuneID: tuneID, settingsID: settings) })
    }

    private func pageItems() throws -> [String: PlayerItem] {
        [
            "recording:sample_recording_ready_here": recording("own"), "recording:imported": recording("imported"),
            "link:sample_link_youtube": try video("sample_link_youtube"),
            "link:sample_link_spotify": try video("sample_link_spotify"),
        ]
    }

    /// Plays `detail`'s source `key` as a tap on its row does.
    private func startPage(_ fixture: Fixture, _ detail: TuneDetail, from key: QueueKey) throws {
        let item = try #require(Self.item(detail, key))
        fixture.playback.playTunePage(detail, from: item)
    }

    private static func item(_ detail: TuneDetail, _ key: QueueKey) -> PlayerItem? {
        switch TuneSourceKey(key) {
        case .recording(let id)?:
            detail.recordings.first { $0.id == id }.map { .recording($0.recording, tuneTitle: detail.tune.title) }
        case .link(let id)?: detail.links.first { $0.id == id }.flatMap(PlayerItem.link)
        case nil: nil
        }
    }

    @Test func aSourceTheQueueCannotPlayNowPlaysOnItsOwn() async throws {
        let activity = ActivityFixture()
        let playback = CrosstuneUI.PlaybackQueue(
            player: activity.player, commands: FakeTrackCommands(), defaults: suite.defaults)
        playback.isOnline = { false }
        let tune = soldiersJoy.tune
        // Only the server holds it, and the device is offline.
        let remote = loggedRecording("remote", tuneID: tune.id)
        let held = loggedRecording("held", tuneID: tune.id)
        let detail = TuneDetail(
            tune: tune, userTune: soldiersJoy.userTune,
            recordings: [
                TuneRecording(recording: held, file: RecordingFile(id: "held", localState: .downloaded)),
                TuneRecording(recording: remote, file: nil),
            ])
        playback.playTunePage(detail, from: .recording(remote, tuneTitle: tune.title))
        try await eventually { activity.audio.isPlaying }
        try await activity.heard(playing: true)
        #expect(activity.player.item?.id == "remote")
        #expect(playback.isActive == false)
        activity.clock.advance(10_000)
        activity.player.close()
        try await eventually { activity.recorded.plays.count == 1 }
        #expect(activity.recorded.plays.first?.context == "tune")
    }

    /// A tap on another source of the tune page already playing moves the playing queue to it,
    /// as a tap in Up Next does: the play it leaves is a skip, and the queue is not started again.
    @Test func aSourceRowOfThePlayingTuneJumpsWithinItsQueue() async throws {
        let activity = ActivityFixture()
        let playback = CrosstuneUI.PlaybackQueue(
            player: activity.player, commands: FakeTrackCommands(), defaults: suite.defaults,
            analytics: activity.sink.client)
        let tune = soldiersJoy.tune
        let first = loggedRecording("first", tuneID: tune.id)
        let second = loggedRecording("second", tuneID: tune.id)
        let items = [first, second].map { PlayerItem.recording($0, tuneTitle: tune.title) }
        playback.resolve = { _, key in
            items.first { TuneSourceKey($0).key == key }.map { .init(title: $0.title, item: $0) }
        }
        let detail = TuneDetail(
            tune: tune, userTune: soldiersJoy.userTune,
            recordings: [first, second].map {
                TuneRecording(recording: $0, file: RecordingFile(id: $0.id, localState: .downloaded))
            })
        playback.playTunePage(detail, from: items[0])
        try await eventually { activity.player.item?.id == "first" && activity.audio.isPlaying }
        try await activity.heard(playing: true)
        activity.clock.advance(5_000)

        playback.playTunePage(detail, from: items[1])

        try await eventually { activity.player.item?.id == "second" && activity.audio.isPlaying }
        #expect(playback.position == 2)
        try await eventually { activity.recorded.plays.count == 1 }
        #expect(activity.recorded.plays.first?.skipped == true)
        playback.end(.closed)
    }

    @Test func anOfflineTuneQueuePassesOverItsLinks() async throws {
        let detail = try await tunePage()
        let fixture = fixture(try pageItems())
        fixture.playback.isOnline = { false }
        try startPage(fixture, detail, from: "recording:sample_recording_ready_here")
        try await playing(fixture, "rown")
        #expect(fixture.playback.count == 2)
        fixture.audio.end(.finished)
        try await playing(fixture, "rimported")
        fixture.audio.end(.finished)
        try await eventually { !fixture.playback.isActive }
        #expect(fixture.resolver.asked == ["recording:sample_recording_ready_here", "recording:imported"])
    }

    @Test func startTunePlaysTheTunePageSourcesInPageOrder() async throws {
        let detail = try await tunePage()
        let fixture = fixture(try pageItems())
        try startPage(fixture, detail, from: "recording:sample_recording_ready_here")
        try await playing(fixture, "rown")
        #expect(fixture.playback.count == 4)
        fixture.audio.end(.finished)
        try await playing(fixture, "rimported")
        fixture.audio.end(.finished)
        try await eventually { fixture.player.item?.id == "sample_link_youtube" }
        fixture.playback.next()
        try await eventually { fixture.player.item?.id == "sample_link_spotify" }
        #expect(
            fixture.resolver.asked == [
                "recording:sample_recording_ready_here", "recording:imported", "link:sample_link_youtube",
                "link:sample_link_spotify",
            ])
    }

    @Test func aSourceRowStartsTheTuneQueueAtThatSource() async throws {
        let detail = try await tunePage()
        let fixture = fixture(try pageItems())
        try startPage(fixture, detail, from: "recording:imported")
        try await playing(fixture, "rimported")
        #expect(fixture.playback.source == .tune(id: soldiersJoy.tune.id))
        #expect(fixture.playback.sourceName == "Soldier's Joy")
        #expect(fixture.playback.position == 2)
        #expect(fixture.playback.count == 4)
        #expect(fixture.playback.plays("recording:imported", ofTune: soldiersJoy.tune.id))
        #expect(fixture.playback.plays("recording:sample_recording_ready_here", ofTune: soldiersJoy.tune.id) == false)
        #expect(fixture.playback.plays("recording:imported", ofTune: "another tune") == false)
    }

    @Test func aDetachedQueueHoldsNoStoreAndStartsNothingUntilAttached() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let audio = FakeAudio()
        let player = PlayerModel(audio: audio, appleMusic: nil)
        let playback = CrosstuneUI.PlaybackQueue(
            player: player, commands: FakeTrackCommands(), defaults: suite.defaults, rng: SplitMix64(seed: 1))
        playback.attach(to: store, online: { true })
        #expect(playback.attachedStore != nil)

        playback.detach()
        #expect(playback.attachedStore == nil)
        let tuneID = SampleCatalog.entries[0].tune.id
        playback.startTune(tuneID: tuneID, title: "Tune", keys: [tuneID])
        try await eventually { !playback.isActive }
        #expect(player.item == nil)

        playback.attach(to: store, online: { true })
        #expect(playback.attachedStore != nil)
    }

    @Test func aListEditDuringPlayChangesWhatPlaysNext() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let commands = Commands(store: store)
        let listID = try await commands.createList("Queue")
        let tunes = SampleCatalog.entries.prefix(4).map(\.tune.id)
        var itemIDs: [String] = []
        for (index, entry) in SampleCatalog.entries.prefix(3).enumerated() {
            try await putHeldRecording(store, "held\(index)", tuneID: entry.tune.id)
            itemIDs.append(try await commands.addToList(listID, userTuneID: entry.userTune.id))
        }
        try await putHeldRecording(store, "held3", tuneID: tunes[3])
        let fixture = fixture(Dictionary(uniqueKeysWithValues: tunes.map { ($0, recording($0)) }))
        fixture.playback.startList(listID: listID, name: "Queue", keys: Array(tunes.prefix(3)), shuffled: false)
        try await playing(fixture, "r\(tunes[0])")
        let following = follow(fixture, in: store)
        defer { following.cancel() }

        // The second tune moved below the third, the third plays next.
        try await commands.moveItem(listID: listID, itemID: itemIDs[1], targetID: itemIDs[2])
        try await eventually { fixture.playback.nextKey == tunes[2] }
        // Added, a tune joins the queue.
        _ = try await commands.addToList(listID, userTuneID: SampleCatalog.entries[3].userTune.id)
        try await eventually { fixture.playback.count == 4 }
        // Removed, the tune that was next never plays.
        try await commands.removeFromList(itemIDs[2])
        try await eventually { fixture.playback.nextKey == tunes[1] && fixture.playback.count == 3 }
        fixture.audio.end(.finished)
        try await playing(fixture, "r\(tunes[1])")
        fixture.audio.end(.finished)
        try await playing(fixture, "r\(tunes[3])")
        #expect(fixture.playback.currentKey == tunes[3])
    }

    @Test func removingThePlayingTuneFromTheListKeepsItPlaying() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let commands = Commands(store: store)
        let listID = try await commands.createList("Queue")
        let tunes = SampleCatalog.entries.prefix(4).map(\.tune.id)
        var itemIDs: [String] = []
        for (index, entry) in SampleCatalog.entries.prefix(4).enumerated() {
            try await putHeldRecording(store, "held\(index)", tuneID: entry.tune.id)
            if index < 3 { itemIDs.append(try await commands.addToList(listID, userTuneID: entry.userTune.id)) }
        }
        let fixture = fixture(Dictionary(uniqueKeysWithValues: tunes.map { ($0, recording($0)) }))
        fixture.playback.startList(
            listID: listID, name: "Queue", keys: Array(tunes.prefix(3)), shuffled: false, at: tunes[1])
        try await playing(fixture, "r\(tunes[1])")
        let following = follow(fixture, in: store)
        defer { following.cancel() }

        try await commands.removeFromList(itemIDs[1])
        // A later add shows the follow has read the remove: the removed tune still counts while
        // it plays.
        _ = try await commands.addToList(listID, userTuneID: SampleCatalog.entries[3].userTune.id)
        try await eventually { fixture.playback.count == 4 }
        #expect(fixture.playback.currentKey == tunes[1])
        #expect(fixture.player.item?.id == "r\(tunes[1])")
        #expect(fixture.audio.isPlaying)
        #expect(fixture.playback.nextKey == tunes[2])
        fixture.playback.next()
        try await playing(fixture, "r\(tunes[2])")
        // Once playback moves off it, the removed tune leaves the queue.
        try await eventually { fixture.playback.count == 3 }
    }

    @Test func aTunePageEditDuringPlayChangesWhatPlaysNext() async throws {
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let tuneID = soldiersJoy.tune.id
        let settings = settingsID(clerkUserID: store.userID)
        let detail = try #require(
            try await store.read { db in try TuneDetail.fetch(db, tuneID: tuneID, settingsID: settings) })
        var items = try pageItems()
        items["recording:added"] = recording("added")
        let fixture = fixture(items)
        try startPage(fixture, detail, from: "recording:sample_recording_ready_here")
        try await playing(fixture, "rown")
        let following = follow(fixture, in: store)
        defer { following.cancel() }

        try await putHeldRecording(store, "added", tuneID: tuneID, position: 1)
        try await eventually { fixture.playback.nextKey == "recording:added" && fixture.playback.count == 4 }
        fixture.audio.end(.finished)
        try await playing(fixture, "radded")
    }
}

/// A list played through reports its start once, and each track as it ends with how it was
/// reached.
@MainActor
@Suite struct PlaylistEventTests {
    private let suite = TemporaryDefaults("PlaylistEventTests")
    private let commands = FakeTrackCommands()

    private func playlist(_ fixture: ActivityFixture) -> CrosstuneUI.PlaybackQueue {
        let playback = CrosstuneUI.PlaybackQueue(
            player: fixture.player, commands: commands, defaults: suite.defaults, analytics: fixture.sink.client)
        playback.resolve = { _, tuneID in
            CrosstuneUI.PlaybackQueue.Turn(
                title: "Tune \(tuneID)", item: .recording(loggedRecording("r\(tuneID)", tuneID: tuneID), tuneTitle: nil)
            )
        }
        return playback
    }

    /// Waits until recording `id` plays and the play log has heard it.
    private func playing(_ fixture: ActivityFixture, _ id: String, sourceLocation: SourceLocation = #_sourceLocation)
        async throws
    {
        try await eventually(sourceLocation: sourceLocation) {
            fixture.audio.isPlaying && fixture.player.item?.id == id
        }
        try await fixture.fed { $0.loaded == PlaySubject(kind: .recording, id: id) && $0.playing }
    }

    @Test func playingAListReportsThePlaylistOnceAndEachTrack() async throws {
        let fixture = ActivityFixture()
        let playback = playlist(fixture)
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b", "c"], shuffled: false)
        try await playing(fixture, "ra")
        fixture.clock.advance(15_000)
        fixture.audio.end(.finished)
        try await playing(fixture, "rb")
        fixture.clock.advance(15_000)
        fixture.audio.end(.finished)
        try await eventually { fixture.sent("playback_ended").count == 2 }
        #expect(
            fixture.sent("playlist_started") == [
                [
                    "shuffle": .bool(false), "repeat": .string("off"), "count_bucket": .string("1-9"),
                    "list_id": .string("list1"),
                ]
            ])
        let ended = fixture.sent("playback_ended")
        #expect(ended.map { $0["queue"] } == [.string("playlist"), .string("playlist")])
        #expect(ended.map { $0["source"] } == [.string("list"), .string("list")])
        #expect(ended.map { $0["trigger"] } == [.string("chosen"), .string("auto_advance")])
        #expect(ended.map { $0["ended_by"] } == [.string("finished"), .string("finished")])
        #expect(ended.map { $0["list_id"] } == [.string("list1"), .string("list1")])
        playback.end(.closed)
    }

    @Test func aPlaylistReportsItsStartOnceItsFirstTuneLoads() async throws {
        let fixture = ActivityFixture()
        let playback = playlist(fixture)
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
        #expect(fixture.sent("playlist_started").isEmpty)
        try await playing(fixture, "ra")
        #expect(fixture.sent("playlist_started").count == 1)
        playback.end(.closed)
    }

    @Test func aPlaylistWithNothingToPlayReportsNoStart() async throws {
        let fixture = ActivityFixture()
        let playback = playlist(fixture)
        playback.resolve = { _, _ in nil }
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
        try await eventually { playback.endMessage == PlaybackQueueText.nothingLeft }
        #expect(fixture.sent("playlist_started").isEmpty)
        #expect(fixture.sent("playlist_ended").isEmpty)
    }

    @Test func aPlaylistRefusedDuringARecordingReportsNoStart() async throws {
        let fixture = ActivityFixture()
        fixture.player.isCapturing = { true }
        let playback = playlist(fixture)
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
        try await eventually { !playback.isActive }
        #expect(fixture.sent("playlist_started").isEmpty)
    }

    @Test func nextInAPlaylistIsASkip() async throws {
        let fixture = ActivityFixture()
        let playback = playlist(fixture)
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b", "c"], shuffled: false)
        try await playing(fixture, "ra")
        fixture.clock.advance(5_000)
        commands.pressNext()
        try await playing(fixture, "rb")
        fixture.clock.advance(12_000)
        playback.end(.closed)
        fixture.player.close()
        try await eventually { fixture.sent("playback_ended").count == 2 }
        let ended = fixture.sent("playback_ended")
        #expect(ended.map { $0["recording_id"] } == [.string("ra"), .string("rb")])
        #expect(ended.first?["ended_by"] == .string("skipped"))
        #expect(ended.last?["trigger"] == .string("skip"))
        #expect(fixture.sent("playlist_started").count == 1)
    }

    /// Previous reports its play as started by previous, whether it went back a tune or
    /// restarted the one playing. The play it ends still ends as skipped.
    @Test func previousReportsItsPlayAsPrevious() async throws {
        let fixture = ActivityFixture()
        let playback = playlist(fixture)
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false, at: "b")
        try await playing(fixture, "rb")
        fixture.clock.advance(2_000)
        fixture.audio.elapsed = 2
        commands.pressPrevious()
        try await playing(fixture, "ra")
        fixture.clock.advance(5_000)
        fixture.audio.elapsed = 5
        commands.pressPrevious()
        fixture.clock.advance(5_000)
        playback.end(.closed)
        fixture.player.close()
        try await eventually { fixture.sent("playback_ended").count == 3 }
        let ended = fixture.sent("playback_ended")
        #expect(ended.map { $0["recording_id"] } == [.string("rb"), .string("ra"), .string("ra")])
        #expect(ended.map { $0["trigger"] } == [.string("chosen"), .string("previous"), .string("previous")])
        #expect(ended.map { $0["ended_by"] } == [.string("skipped"), .string("skipped"), .string("closed")])
    }

    @Test func aTuneQueueReportsItsPlaysAsTheTunes() async throws {
        let fixture = ActivityFixture()
        let playback = playlist(fixture)
        playback.startTune(tuneID: "t1", title: "Soldier's Joy", keys: ["a", "b"])
        try await playing(fixture, "ra")
        fixture.clock.advance(15_000)
        commands.pressNext()
        try await playing(fixture, "rb")
        fixture.clock.advance(15_000)
        fixture.audio.end(.finished)
        try await eventually { fixture.sent("playback_ended").count == 2 }
        let ended = fixture.sent("playback_ended")
        #expect(ended.map { $0["queue"] } == [.string("tune"), .string("tune")])
        #expect(ended.map { $0["source"] } == [.string("tune"), .string("tune")])
        #expect(ended.map { $0["trigger"] } == [.string("chosen"), .string("skip")])
        #expect(ended.map { $0["list_id"] } == [nil, nil])
        // A tune page is no list, so its end is no list's end.
        #expect(fixture.sent("playlist_ended").isEmpty)
    }

    enum ListEnd: CaseIterable {
        case playedThrough, nothingLeft, closed, anotherPlay, anotherList, anotherListRow
        case recordingStarted, closedAtTheLastOfTen, repeatOneReplays, closedWhileTheFirstTuneResolves
    }

    /// Holds a resolve open until the test lets it go.
    @MainActor
    private final class ResolveGate {
        var asked = false
        let released = AsyncStream<Void>.makeStream()
    }

    /// Every end of a list that played reports how it ended, once, with the distinct tunes it
    /// played. A list ended before its first tune loads reported no start, so it reports no end.
    @Test(arguments: ListEnd.allCases)
    func aListReportsItsEnd(_ end: ListEnd) async throws {
        let fixture = ActivityFixture()
        let playback = playlist(fixture)
        let resolveRecording = playback.resolve
        if end == .closedWhileTheFirstTuneResolves {
            let gate = ResolveGate()
            playback.resolve = { _, _ in
                gate.asked = true
                for await _ in gate.released.stream {}
                return nil
            }
            playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
            try await eventually { gate.asked }
            PlayerBar.closePlayer(fixture.player, playback)
            gate.released.continuation.finish()
            // Lets a late report from the abandoned resolve land before the checks.
            for _ in 0..<20 { await Task.yield() }
            #expect(playback.isActive == false)
            #expect(fixture.sent("playlist_started").isEmpty)
            #expect(fixture.sent("playlist_ended").isEmpty)
            return
        }
        if end == .nothingLeft {
            playback.resolve = { source, key in key == "b" ? nil : await resolveRecording(source, key) }
        }
        if end == .recordingStarted {
            let songB = try song("b")
            playback.resolve = { source, key in
                key == "b" ? .init(title: key, item: songB) : await resolveRecording(source, key)
            }
            // The recording starts once the song is the item loaded, while MusicKit decides on it.
            fixture.player.isCapturing = { fixture.player.item?.kind == .link }
        }
        // Started at the last of ten tunes, a list's place is ten while it has played one.
        let ten = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"]
        if end == .closedAtTheLastOfTen || end == .repeatOneReplays {
            playback.startList(listID: "list1", name: "Session", keys: ten, shuffled: false, at: "j")
            try await playing(fixture, "rj")
        } else {
            playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
            try await playing(fixture, "ra")
        }
        let expected: String
        switch end {
        case .playedThrough:
            fixture.audio.end(.finished)
            try await playing(fixture, "rb")
            fixture.audio.end(.finished)
            expected = "finished"
        case .nothingLeft:
            fixture.audio.end(.finished)
            try await eventually { playback.endMessage == PlaybackQueueText.nothingLeft }
            expected = "finished"
        case .closed, .closedAtTheLastOfTen:
            PlayerBar.closePlayer(fixture.player, playback)
            expected = "closed"
        case .repeatOneReplays:
            playback.cycleRepeat()
            playback.cycleRepeat()
            fixture.clock.advance(15_000)
            fixture.audio.end(.finished)
            try await eventually { fixture.sent("playback_ended").count == 1 }
            try await playing(fixture, "rj")
            PlayerBar.closePlayer(fixture.player, playback)
            expected = "closed"
        case .anotherPlay:
            fixture.player.play(.recording(loggedRecording("other"), tuneTitle: nil))
            expected = "replaced"
        case .anotherList:
            playback.startList(listID: "list2", name: "Waltzes", keys: ["c"], shuffled: false)
            expected = "replaced"
        case .anotherListRow:
            ListRowPlay.playAlone(
                .recording(loggedRecording("other"), tuneTitle: nil), loaded: false, listID: "list1",
                player: fixture.player, playbackQueue: playback)
            expected = "replaced"
        case .recordingStarted:
            commands.pressNext()
            expected = "replaced"
        case .closedWhileTheFirstTuneResolves:
            return
        }
        try await eventually { !fixture.sent("playlist_ended").isEmpty }
        #expect(
            fixture.sent("playlist_ended") == [
                ["ended_by": .string(expected), "count_bucket": .string("1-9"), "list_id": .string("list1")]
            ])
        playback.end(.closed)
    }

    /// Shuffle and repeat changed during a list's play report their new setting, from whichever
    /// control changed them; changed with nothing playing, they report nothing.
    @Test func shuffleAndRepeatChangedDuringPlayReportTheChange() async throws {
        let fixture = ActivityFixture()
        let playback = playlist(fixture)
        playback.setShuffled(true)
        playback.cycleRepeat()
        #expect(fixture.sent("shuffle_changed").isEmpty)
        #expect(fixture.sent("repeat_changed").isEmpty)

        playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
        try await playing(fixture, "ra")
        playback.setShuffled(true)
        playback.cycleRepeat()
        #expect(fixture.sent("shuffle_changed") == [["shuffle": .bool(true), "queue": .string("playlist")]])
        #expect(fixture.sent("repeat_changed") == [["repeat": .string("tune"), "queue": .string("playlist")]])
        playback.end(.closed)
    }

    enum Playing: CaseIterable {
        case list, tune, single
    }

    /// Opening the full player or the Now Playing panel reports which, and what plays from where.
    @Test(arguments: Playing.allCases)
    func openingThePlayerReportsWhatPlays(_ playing: Playing) async throws {
        let fixture = ActivityFixture()
        let playback = playlist(fixture)
        let expected: (queue: String, source: String)
        switch playing {
        case .list:
            playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
            expected = ("playlist", "list")
        case .tune:
            playback.startTune(tuneID: "t1", title: "Soldier's Joy", keys: ["a", "b"])
            expected = ("tune", "tune")
        case .single:
            fixture.player.play(.recording(loggedRecording("ra"), tuneTitle: nil), origin: .row, source: .catalog)
            expected = ("single", "catalog")
        }
        try await self.playing(fixture, "ra")
        var isOpen = false
        let panel = NowPlayingPanelToggle(isOpen: isOpen, player: fixture.player) { isOpen = $0 }

        fixture.player.showPlayer(in: nil, recordingPage: nil)
        panel.toggle()
        // Closing the panel is no open, nor is opening one the Mac window has no room for.
        NowPlayingPanelToggle(isOpen: isOpen, player: fixture.player) { isOpen = $0 }.toggle()
        NowPlayingPanelToggle(isOpen: false, player: fixture.player, showsOnOpen: false) { _ in }.toggle()
        // With nothing loaded, there is nothing to report the open of.
        PlayerBar.closePlayer(fixture.player, playback)
        NowPlayingPanelToggle(isOpen: false, player: fixture.player) { _ in }.toggle()

        #expect(
            fixture.sent("player_opened")
                == ["sheet", "panel"].map {
                    [
                        "presentation": .string($0), "queue": .string(expected.queue),
                        "source": .string(expected.source),
                    ]
                })
        playback.end(.closed)
    }

    /// Up Next reports its open with the kind of queue it shows.
    @Test(arguments: [true, false])
    func openingUpNextReportsTheQueue(list: Bool) async throws {
        let fixture = ActivityFixture()
        let playback = playlist(fixture)
        if list {
            playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
        } else {
            playback.startTune(tuneID: "t1", title: "Soldier's Joy", keys: ["a", "b"])
        }
        try await playing(fixture, "ra")

        playback.reportUpNextOpened()

        #expect(fixture.sent("up_next_opened") == [["queue": .string(list ? "playlist" : "tune")]])
        playback.end(.closed)
    }
}
