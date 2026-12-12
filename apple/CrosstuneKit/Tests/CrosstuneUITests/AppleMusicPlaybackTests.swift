import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import MusicKit
import Observation
import Synchronization
import Testing

@testable import CrosstuneUI

/// Replaces the device's Apple Music access: answers `state`, and a request moves a
/// never-asked state to `answer`. With `holdsRequests` on, a request waits until
/// ``releaseRequest()``, as the system prompt waits on the person.
@MainActor
final class FakeAccess: AppleMusicAccess {
    var state: AppleMusicAccessState
    var answer: AppleMusicAccessState
    var holdsRequests = false
    /// Once a request has been answered, every later read of the state waits until cancelled, as
    /// a subscription lookup can on a stalled network.
    var stallsAfterRequest = false
    /// Each read of the state waits until ``releaseRead(answering:)``, as a subscription lookup
    /// waits on the network.
    var holdsReads = false
    private(set) var requests = 0
    private var held: CheckedContinuation<Void, Never>?
    private var heldReads: [CheckedContinuation<AppleMusicAccessState, Never>] = []

    var heldReadCount: Int { heldReads.count }

    /// Answers the oldest held read with `state`.
    func releaseRead(answering state: AppleMusicAccessState) {
        heldReads.removeFirst().resume(returning: state)
    }

    init(_ state: AppleMusicAccessState, answer: AppleMusicAccessState = .fullTracks) {
        self.state = state
        self.answer = answer
    }

    var isHoldingRequest: Bool { held != nil }

    func releaseRequest() {
        held?.resume()
        held = nil
    }

    func current() async -> AppleMusicAccessState {
        if holdsReads { return await withCheckedContinuation { heldReads.append($0) } }
        if stallsAfterRequest && requests > 0 {
            try? await Task.sleep(for: .seconds(3600))
        }
        return state
    }

    func request() async -> AppleMusicAccessState {
        guard state == .notAsked else { return state }
        requests += 1
        if holdsRequests { await withCheckedContinuation { held = $0 } }
        state = answer
        return state
    }
}

/// Replaces the device's MusicKit player, noting what the model asked of it. With
/// `holdsLoads` on, each load waits until ``release()``, and notes whether its task was
/// cancelled by then. Observable, as the device's player is.
@MainActor
@Observable
final class FakeMusic: MusicPlayback {
    var isPlaying = false
    var elapsed: TimeInterval = 0
    var duration: TimeInterval?
    var trackTitle: String?
    var artistName: String?
    var artwork: Artwork? { nil }
    var hasAlbum = false
    var found = true
    var starts = true
    var holdsLoads = false
    /// Each start waits until ``releaseStart()``, as MusicKit's play waits on buffering.
    var holdsStarts = false
    private var heldStart: CheckedContinuation<Void, Never>?
    /// Each settle after a previous waits until ``releaseSettle()``, as iOS waits on MusicKit.
    var holdsSettles = false
    private var heldSettle: CheckedContinuation<Void, Never>?
    /// Counts the settles that have returned.
    private(set) var settled = 0
    private(set) var loaded: [AppleMusicItem] = []
    /// Whether each load asked for a guarded song, in the order of `loaded`.
    private(set) var guardedLoads: [Bool] = []
    private(set) var cancelledLoads: [AppleMusicItem] = []
    /// What each finished load returned, in the order they finished.
    private(set) var loadResults: [Bool] = []
    /// Moves on with each play, as the device's player counts starts.
    private var plays = 0
    private(set) var calls: [String] = []
    private var held: [CheckedContinuation<Void, Never>] = []
    var onTrackEnd: (@MainActor (TrackEnd) -> Void)?

    /// Ends the track on its own, paused, as the device's player does.
    func end(_ end: TrackEnd) {
        isPlaying = false
        onTrackEnd?(end)
    }

    func load(_ kind: AppleMusicItem, guarded: Bool) async -> Bool {
        calls.append("load")
        loaded.append(kind)
        guardedLoads.append(guarded)
        let playsAtLoad = plays
        if holdsLoads { await withCheckedContinuation { held.append($0) } }
        if Task.isCancelled {
            cancelledLoads.append(kind)
            loadResults.append(false)
            return false
        }
        let result = found && plays == playsAtLoad
        loadResults.append(result)
        return result
    }

    func release() {
        let waiting = held
        held = []
        for continuation in waiting { continuation.resume() }
    }

    var heldLoads: Int { held.count }
    var isHoldingLoad: Bool { !held.isEmpty }

    var isHoldingStart: Bool { heldStart != nil }

    func releaseStart() {
        heldStart?.resume()
        heldStart = nil
    }

    func start() async -> Bool {
        plays += 1
        if holdsStarts { await withCheckedContinuation { heldStart = $0 } }
        calls.append("play")
        isPlaying = starts
        return starts
    }

    func play() {
        plays += 1
        isPlaying = true
        calls.append("play")
    }

    func pause() {
        isPlaying = false
        calls.append("pause")
    }

    func seek(to seconds: TimeInterval) {
        elapsed = seconds
        calls.append("seek")
    }

    func skipTrack(forward: Bool) {
        calls.append(forward ? "next" : "previous")
    }

    func stop() {
        isPlaying = false
        calls.append("stop")
    }

    var isHoldingSettle: Bool { heldSettle != nil }

    func releaseSettle() {
        heldSettle?.resume()
        heldSettle = nil
    }

    func settleAfterPrevious() async {
        calls.append("settle")
        if holdsSettles { await withCheckedContinuation { heldSettle = $0 } }
        settled += 1
    }
}

private let songURL = "https://music.apple.com/us/album/the-silver-spear/1440833081?i=1440833090"

private func appleLink(url: String = songURL) -> RecordingLink {
    RecordingLink(
        id: "l1", tuneID: "t1", url: url, provider: "apple_music",
        providerRef: detectProvider(url).providerRef)
}

@MainActor
@Suite struct AppleMusicPlaybackTests {
    private func model(
        _ state: AppleMusicAccessState, found: Bool = true
    ) -> (PlayerModel, FakeAccess, FakeMusic) {
        let access = FakeAccess(state)
        let music = FakeMusic()
        music.found = found
        let player = PlayerModel(audio: FakeAudio(), appleMusic: AppleMusic(access: access, player: music))
        // A held load waits on the test, never on the clock, so a stalled runner cannot let the
        // decision deadline fall back to the embed mid-test. The deadline's own tests end it with
        // a `ManualSleep`.
        player.decisionTimeout = .seconds(86_400)
        return (player, access, music)
    }

    private func play(
        _ player: PlayerModel, _ row: RecordingLink = appleLink(), sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        player.play(try #require(PlayerItem.link(row), sourceLocation: sourceLocation))
        try await eventually(sourceLocation: sourceLocation) { player.linkAudio != .deciding }
    }

    /// Ends the decision deadline on `sleep` once it is waiting.
    private func passDeadline(_ sleep: ManualSleep, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await eventually(sourceLocation: sourceLocation) { !sleep.pending.isEmpty }
        sleep.wake()
    }

    @Test func playsASongInFullInTheBarForASubscriber() async throws {
        let (player, _, music) = model(.fullTracks)
        try await play(player)
        #expect(player.linkAudio == .native)
        #expect(music.loaded == [.song(id: "1440833090")])
        #expect(music.calls == ["load", "play"])
        #expect(player.isExpanded == false)
        #expect(player.playsInBar)
        #expect(player.embed == nil)
        #expect(player.music === music)
        #expect(player.transport === music)
        // Pause stays: only a link in its embed stops.
        #expect(player.playsInEmbed == false)
        player.toggleEmbed()
        #expect(music.calls == ["load", "play"])
    }

    @Test(arguments: [AppleMusicAccessState.noSubscription, .declined])
    func fallsBackToTheEmbedWithoutAccessOrSubscription(state: AppleMusicAccessState) async throws {
        let (player, _, music) = model(state)
        try await play(player)
        #expect(player.linkAudio == .embed)
        #expect(player.isExpanded)
        #expect(player.embed != nil)
        #expect(player.playsInBar == false)
        #expect(player.music == nil)
        #expect(player.transport == nil)
        #expect(music.calls.isEmpty)
    }

    @Test func asksOnceWhenNotAskedAndPlaysWhenAllowed() async throws {
        let (player, access, music) = model(.notAsked)
        try await play(player)
        #expect(access.requests == 1)
        #expect(player.linkAudio == .native)
        #expect(music.calls == ["load", "play"])
    }

    @Test(arguments: [(AppleMusicAccessState.fullTracks, true), (.declined, false)])
    func reportsWhatThePlayerGotFromThePrompt(answer: AppleMusicAccessState, granted: Bool) async throws {
        let sink = RecordingAnalyticsSink()
        let access = FakeAccess(.notAsked, answer: answer)
        let player = PlayerModel(
            audio: FakeAudio(), appleMusic: AppleMusic(access: access, player: FakeMusic()), analytics: sink.client)

        try await play(player)

        #expect(sink.captures == [.init(name: "apple_music_authorized", properties: ["granted": .bool(granted)])])
    }

    @Test func fallsBackToTheEmbedWhenTheTrackIsNotFound() async throws {
        let (player, _, _) = model(.fullTracks, found: false)
        try await play(player)
        #expect(player.linkAudio == .embed)
        #expect(player.isExpanded)
        #expect(player.embed != nil)
    }

    @Test func playsVideosAndPlaylistsInTheEmbedWithoutAsking() async throws {
        let (player, access, music) = model(.notAsked)
        try await play(player, appleLink(url: "https://music.apple.com/us/music-video/x/1440833099"))
        #expect(player.linkAudio == .embed)
        #expect(access.requests == 0)
        #expect(music.calls.isEmpty)
    }

    @Test func usesTheEmbedWhenNoAppleMusicIsGiven() throws {
        let player = PlayerModel(audio: FakeAudio())
        player.play(try #require(PlayerItem.link(appleLink())))
        #expect(player.linkAudio == .embed)
        #expect(player.isExpanded)
    }

    @Test func closeStopsAndEmptiesTheQueue() async throws {
        let (player, _, music) = model(.fullTracks)
        try await play(player)
        player.close()
        #expect(music.calls.last == "stop")
        #expect(player.linkAudio == nil)
        #expect(player.music == nil)
    }

    @Test func aDecisionThatLandsAfterCloseNeverPlays() async throws {
        let (player, _, music) = model(.fullTracks)
        music.holdsLoads = true
        player.play(try #require(PlayerItem.link(appleLink())))
        try await eventually { music.isHoldingLoad }
        let decision = player.deciding
        player.close()
        music.release()
        await decision?.value
        #expect(music.calls.contains("play") == false)
        #expect(player.isLoaded == false)
        #expect(player.linkAudio == nil)
    }

    @Test func aDecisionThatLandsDuringARecordingEmptiesTheQueueAndCloses() async throws {
        let (player, _, music) = model(.fullTracks)
        let capturing = Mutex(false)
        player.isCapturing = { capturing.withLock { $0 } }
        music.holdsLoads = true
        player.play(try #require(PlayerItem.link(appleLink())))
        try await eventually { music.isHoldingLoad }
        capturing.withLock { $0 = true }
        music.release()
        try await eventually { !player.isLoaded }
        #expect(music.calls.contains("play") == false)
        #expect(music.calls.last == "stop")
    }

    @Test func decidesAgainOnEachPlayTap() async throws {
        let (player, access, _) = model(.fullTracks)
        try await play(player)
        #expect(player.linkAudio == .native)
        player.close()
        access.state = .noSubscription
        try await play(player)
        #expect(player.linkAudio == .embed)
    }

    @Test func aPlayTapOnTheLoadedNativeLinkResumes() async throws {
        let (player, _, music) = model(.fullTracks)
        try await play(player)
        music.pause()
        try await play(player)
        #expect(music.calls == ["load", "play", "pause", "play"])
        #expect(player.linkAudio == .native)
    }

    @Test func playingARecordingStopsTheNativeLink() async throws {
        let (player, _, music) = model(.fullTracks)
        try await play(player)
        player.play(PlayerItem(kind: .recording, id: "r1", title: "Kitchen Girl"))
        #expect(music.calls.last == "stop")
        #expect(player.linkAudio == nil)
    }

    @Test func aDeletedLinkStopsTheNativePlayer() async throws {
        let (player, _, music) = model(.fullTracks)
        try await play(player)
        var deleted = appleLink()
        deleted.deletedAt = .now
        player.linkChanged(id: "l1", to: deleted)
        #expect(music.calls.last == "stop")
        #expect(player.isLoaded == false)
    }

    @Test func aRetitledLinkKeepsPlaying() async throws {
        let (player, _, music) = model(.fullTracks)
        try await play(player)
        var renamed = appleLink()
        renamed.title = "The Silver Spear"
        player.linkChanged(id: "l1", to: renamed)
        #expect(player.title == "The Silver Spear")
        #expect(player.linkAudio == .native)
        #expect(music.calls == ["load", "play"])
    }

    @Test func namesTheAlbumTrackUnderTheLinkTitle() async throws {
        let (player, _, music) = model(.fullTracks)
        music.hasAlbum = true
        music.trackTitle = "The Mason's Apron"
        try await play(player, appleLink(url: "https://music.apple.com/us/album/reels/1440833081"))
        #expect(PlayerBar.subtitle(player) == "The Mason's Apron")
    }

    @Test func namesNoTrackForASongOrAnEmbed() async throws {
        let (player, access, music) = model(.fullTracks)
        music.trackTitle = "The Silver Spear"
        try await play(player)
        #expect(PlayerBar.subtitle(player) == nil)
        player.close()
        access.state = .declined
        try await play(player)
        #expect(PlayerBar.subtitle(player) == nil)
    }

    @Test func aSecondAppleMusicPlayCancelsTheFirstLoad() async throws {
        let (player, _, music) = model(.fullTracks)
        music.holdsLoads = true
        player.play(try #require(PlayerItem.link(appleLink())))
        try await eventually { music.heldLoads == 1 }
        var other = appleLink(url: "https://music.apple.com/us/song/the-mason-s-apron/1440833095")
        other.id = "l2"
        player.play(try #require(PlayerItem.link(other)))
        try await eventually { music.heldLoads == 2 }
        music.release()
        try await eventually { player.linkAudio == .native }
        #expect(music.cancelledLoads == [.song(id: "1440833090")])
        #expect(player.holds(.link, id: "l2"))
        #expect(music.calls.count(where: { $0 == "play" }) == 1)
    }

    @Test func closeWhileThePromptIsUpNeverLoads() async throws {
        let (player, access, music) = model(.notAsked)
        access.holdsRequests = true
        player.play(try #require(PlayerItem.link(appleLink())))
        try await eventually { access.isHoldingRequest }
        let decision = player.deciding
        player.close()
        access.releaseRequest()
        await decision?.value
        #expect(music.calls.contains("load") == false)
        #expect(player.isLoaded == false)
    }

    @Test func aFailedLoadEmptiesTheQueueBeforeTheEmbed() async throws {
        let (player, _, music) = model(.fullTracks, found: false)
        try await play(player)
        #expect(player.linkAudio == .embed)
        #expect(music.calls == ["load", "stop"])
    }

    @Test func decidesAgainWhenASubscriptionStarts() async throws {
        let (player, access, _) = model(.noSubscription)
        try await play(player)
        #expect(player.linkAudio == .embed)
        player.close()
        access.state = .fullTracks
        try await play(player)
        #expect(player.linkAudio == .native)
    }

    /// A subscription lookup that stalls counts as no full tracks once the deadline passes, so a
    /// list's counts never wait without end, and its late answer never overwrites a newer one.
    @Test func aStalledAccessReadCountsAsNoFullTracksAndNeverWritesLate() async throws {
        let (player, access, _) = model(.notAsked)
        access.stallsAfterRequest = true
        _ = await access.request()
        let sleep = ManualSleep()
        player.sleep = sleep.sleep
        let read = Task { await player.readAppleMusicAccess(online: true) }
        try await passDeadline(sleep)
        try await eventually { player.playsFullAppleMusicSongs == false }
        // Cancelling the read, which the stalled lookup never answers, leaves the deadline's answer.
        read.cancel()
        await read.value
        #expect(player.playsFullAppleMusicSongs == false)
    }

    /// Overlapping reads keep the answer of the one begun last, even when an older one finishes
    /// after it began, so a read from before a grant never replaces the read after it.
    @Test func theAccessReadBegunLastWins() async throws {
        let (player, access, _) = model(.fullTracks)
        access.holdsReads = true
        let older = Task { await player.readAppleMusicAccess(online: true) }
        try await eventually { access.heldReadCount == 1 }
        let newer = Task { await player.readAppleMusicAccess(online: true) }
        try await eventually { access.heldReadCount == 2 }
        access.releaseRead(answering: .noSubscription)
        await older.value
        #expect(player.awaitsAppleMusicAccess)
        access.releaseRead(answering: .fullTracks)
        await newer.value
        #expect(player.playsFullAppleMusicSongs)
    }

    /// Offline a full song cannot play, so the read answers at once without a lookup.
    @Test func anOfflineAccessReadCountsAsNoFullTracks() async {
        let (player, access, _) = model(.notAsked)
        access.stallsAfterRequest = true
        _ = await access.request()
        await player.readAppleMusicAccess(online: false)
        #expect(player.playsFullAppleMusicSongs == false)
    }

    @Test func aStalledDecisionFallsBackToTheEmbed() async throws {
        let (player, _, music) = model(.fullTracks)
        let sleep = ManualSleep()
        player.sleep = sleep.sleep
        music.holdsLoads = true
        player.play(try #require(PlayerItem.link(appleLink())))
        try await eventually { music.isHoldingLoad }
        let decision = player.deciding
        try await passDeadline(sleep)
        try await eventually { player.linkAudio == .embed }
        #expect(player.isExpanded)
        #expect(music.calls.last == "stop")
        music.release()
        await decision?.value
        #expect(music.loadResults == [false])
        #expect(music.calls.contains("play") == false)
        #expect(player.linkAudio == .embed)
    }

    @Test func theDeadlineWaitsOutTheAccessPrompt() async throws {
        let (player, access, _) = model(.notAsked)
        let sleep = ManualSleep()
        player.sleep = sleep.sleep
        access.holdsRequests = true
        player.play(try #require(PlayerItem.link(appleLink())))
        try await eventually { access.isHoldingRequest }
        try await eventually { sleep.cancelled == 1 }
        #expect(sleep.pending.isEmpty)
        #expect(player.linkAudio == .deciding)
        access.releaseRequest()
        try await eventually { player.linkAudio == .native }
    }

    @Test func aTrackThatWillNotStartFallsBackToTheEmbed() async throws {
        let (player, _, music) = model(.fullTracks)
        music.starts = false
        try await play(player)
        #expect(player.linkAudio == .embed)
        #expect(player.isExpanded)
        #expect(music.calls == ["load", "play", "stop"])
    }

    @Test func aSyncedAddressChangeKeepsThePlayerAsTheMusicianLeftIt() async throws {
        let (player, _, music) = model(.fullTracks)
        try await play(player)
        music.pause()
        player.linkChanged(
            id: "l1", to: appleLink(url: "https://music.apple.com/us/song/the-mason-s-apron/1440833095"))
        try await eventually { player.linkAudio == .native }
        #expect(music.loaded.last == .song(id: "1440833095"))
        #expect(music.calls.count(where: { $0 == "play" }) == 1)
        #expect(player.isExpanded == false)
    }

    @Test func aSyncedAddressChangeThatFallsBackLeavesTheCollapsedPlayerCollapsed() async throws {
        let (player, _, _) = model(.noSubscription)
        try await play(player)
        player.isExpanded = false
        player.linkChanged(
            id: "l1", to: appleLink(url: "https://music.apple.com/us/song/the-mason-s-apron/1440833095"))
        try await eventually { player.linkAudio == .embed }
        #expect(player.isExpanded == false)
        #expect(player.embed != nil)
    }

    @Test func aSyncedChangeFromAnEmbedLoadsTheTrackPaused() async throws {
        let (player, _, music) = model(.fullTracks)
        try await play(player, appleLink(url: "https://music.apple.com/us/music-video/x/1440833099"))
        player.linkChanged(id: "l1", to: appleLink())
        try await eventually { player.linkAudio == .native }
        #expect(music.calls == ["load"])
    }

    @Test func aSyncedChangeFromAnEmbedNeverAsksForAccess() async throws {
        let (player, access, music) = model(.notAsked)
        try await play(player, appleLink(url: "https://music.apple.com/us/music-video/x/1440833099"))
        player.linkChanged(id: "l1", to: appleLink())
        try await eventually { player.linkAudio == .embed }
        #expect(access.requests == 0)
        #expect(music.calls.contains("load") == false)
    }

    @Test func aDecidingBarShowsOnlyTheTitle() async throws {
        let (player, _, music) = model(.fullTracks)
        music.holdsLoads = true
        player.play(try #require(PlayerItem.link(appleLink())))
        try await eventually { music.isHoldingLoad }
        #expect(PlayerBar.canExpand(player) == false)
        music.release()
        try await eventually { player.linkAudio == .native }
        #expect(PlayerBar.canExpand(player))
    }

    @Test func readsTheAlbumTrackInTheBarsSpokenName() async throws {
        let (player, _, music) = model(.fullTracks)
        music.hasAlbum = true
        music.trackTitle = "The Mason's Apron"
        var row = appleLink(url: "https://music.apple.com/us/album/reels/1440833081")
        row.title = "Reels"
        try await play(player, row)
        #expect(PlayerBar.showLabel(player) == "Show player, Reels, The Mason's Apron")
    }

    @Test func aStalledSubscriptionReadAfterThePromptFallsBackToTheEmbed() async throws {
        let (player, access, music) = model(.notAsked)
        access.stallsAfterRequest = true
        let sleep = ManualSleep()
        player.sleep = sleep.sleep
        player.play(try #require(PlayerItem.link(appleLink())))
        // The prompt cancels the first deadline; the second runs while the subscription is read.
        try await eventually { access.requests == 1 && sleep.cancelled == 1 }
        try await passDeadline(sleep)
        try await eventually { player.linkAudio == .embed }
        #expect(access.requests == 1)
        #expect(music.calls.contains("load") == false)
        #expect(music.calls.contains("play") == false)
    }

    @Test func aTrackThatStartsAfterTheDeadlineIsStoppedAgain() async throws {
        let (player, _, music) = model(.fullTracks)
        let sleep = ManualSleep()
        player.sleep = sleep.sleep
        music.holdsStarts = true
        player.play(try #require(PlayerItem.link(appleLink())))
        try await eventually { music.isHoldingStart }
        try await passDeadline(sleep)
        try await eventually { player.linkAudio == .embed }
        music.releaseStart()
        try await eventually { music.calls.last == "stop" && music.calls.contains("play") }
        #expect(player.linkAudio == .embed)
        #expect(music.isPlaying == false)
    }
}
