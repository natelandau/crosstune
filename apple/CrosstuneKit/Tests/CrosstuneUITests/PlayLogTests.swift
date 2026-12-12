import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneUI

/// A clock a test moves by hand: the monotonic instant audible time is measured on, and the wall
/// time a play or session starts at, moved together.
@MainActor
final class ActivityClock {
    private(set) var instant = SuspendingClock.now
    private(set) var date = noon.date

    func advance(_ milliseconds: Int64) {
        instant += .milliseconds(milliseconds)
        date += Double(milliseconds) / 1000
    }

    var timestamp: Timestamp { Timestamp(date) }
}

/// What the player wrote, in order.
@MainActor
final class ActivityRecorded {
    private(set) var plays: [PlayEvent] = []
    private(set) var sessions: [PracticeSession] = []
    /// The tune each recording is filed under in the store.
    var tunes: [String: String] = [:]

    var writer: ActivityWriter {
        ActivityWriter(
            owner: ObjectIdentifier(self), play: { [self] in plays.append($0) },
            practice: { [self] in sessions.append($0) },
            findTune: { [self] recordingID, _ in recordingID.flatMap { tunes[$0] } })
    }
}

/// A player on fakes, timed on a test clock, writing what it logs to `recorded`.
@MainActor
struct ActivityFixture {
    let clock: ActivityClock
    let audio = FakeAudio()
    let music = FakeMusic()
    let recorded = ActivityRecorded()
    let sink = RecordingAnalyticsSink()
    let player: PlayerModel

    init() {
        let clock = ActivityClock()
        self.clock = clock
        player = PlayerModel(
            audio: audio, appleMusic: AppleMusic(access: FakeAccess(.fullTracks), player: music),
            clock: { clock.instant }, now: { clock.date }, analytics: sink.client)
        player.audioSource = { id in
            RecordingAudioFile(
                url: URL(filePath: "/tmp/\(id).m4a"), file: RecordingFile(id: id, localState: .downloaded))
        }
        audio.duration = 60
        player.activityWriter = recorded.writer
    }

    /// Waits until the player's activity has been told of a state that meets `condition`.
    func fed(_ condition: @MainActor (ActivitySnapshot) -> Bool, sourceLocation: SourceLocation = #_sourceLocation)
        async throws
    {
        try await eventually(sourceLocation: sourceLocation) { player.activity.lastFed.map(condition) ?? false }
    }

    /// Waits until the play log has heard the player start or stop.
    func heard(playing: Bool) async throws {
        try await fed { $0.playing == playing }
    }

    /// Plays recording `id` from `origin`, or from a recording page with its saved settings when
    /// `onPage`, and waits until its audio plays and is being timed.
    func playRecording(
        _ id: String = "r1", tuneID: String? = "t1", origin: PlayOrigin = .row, onPage: Bool = false,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        player.play(
            .recording(loggedRecording(id, tuneID: tuneID), tuneTitle: nil), origin: origin,
            page: onPage ? UUID() : nil)
        try await eventually(sourceLocation: sourceLocation) { audio.isPlaying }
        try await heard(playing: true)
    }

    func pause() async throws {
        player.transport?.pause()
        try await heard(playing: false)
    }

    func resume() async throws {
        player.transport?.play()
        try await heard(playing: true)
    }

    /// The properties of each event named `name` sent so far, in order.
    func sent(_ name: String) -> [[String: AnalyticsValue]] {
        sink.captures.filter { $0.name == name }.map(\.properties)
    }
}

func loggedRecording(_ id: String = "r1", tuneID: String? = "t1") -> Recording {
    Recording(
        id: id, tuneID: tuneID, source: "microphone", recordedAt: noon, label: "Jam", state: "ready",
        sourceDurationMs: 60_000, speedPercent: 100, pitchCents: 0)
}

private let songURL = "https://music.apple.com/us/album/the-silver-spear/1440833081?i=1440833090"

private func link(
    _ id: String = "l1", url: String = songURL, provider: String = "apple_music"
) -> RecordingLink {
    RecordingLink(id: id, tuneID: "t1", url: url, provider: provider, providerRef: detectProvider(url).providerRef)
}

/// A recording tapped in the bar, and a link likewise, as a play log is told to report them.
private let tap = PlayAttribution(
    source: .player, queue: .single, trigger: .chosen, kind: .recorded, service: nil, tune: .known(nil))
private let linkTap = PlayAttribution(
    source: .player, queue: .single, trigger: .chosen, kind: .link, service: .youtube, tune: .known("t1"))

@MainActor
struct PlayLogTests {
    private let clock = ActivityClock()
    private let recorded = ActivityRecorded()
    private let recording = PlaySubject(kind: .recording, id: "rec-1")

    private func makeLog() -> PlayLog {
        let clock = clock
        let recorded = recorded
        return PlayLog(clock: { clock.instant }, now: { clock.date }, write: { recorded.writer.play($0) })
    }

    @Test func writesNothingUnderTenSeconds() {
        let log = makeLog()
        log.start(recording, origin: .row, attribution: tap, lengthMs: 60_000)
        log.playing(true)
        clock.advance(9_999)
        log.playing(false)
        log.end(.closed)
        #expect(recorded.plays.isEmpty)
    }

    @Test func writesAPlayAtTenSeconds() throws {
        let log = makeLog()
        let startedAt = clock.timestamp
        log.start(recording, origin: .row, attribution: tap, lengthMs: 60_000)
        log.playing(true)
        clock.advance(10_000)
        log.end(.closed)
        let play = try #require(recorded.plays.only)
        #expect(play.recordingID == "rec-1")
        #expect(play.linkID == nil)
        #expect(play.context == "row")
        #expect(play.listID == nil)
        #expect(play.startedAt == startedAt)
        #expect(play.listenedMs == 10_000)
        #expect(play.createdAt == clock.timestamp)
    }

    @Test func aShortItemPlayedToTheEndCounts() {
        let log = makeLog()
        log.start(recording, origin: .dock, attribution: tap, lengthMs: 4_000)
        log.playing(true)
        clock.advance(4_000)
        log.playing(false)
        log.end(.closed)
        #expect(recorded.plays.map(\.listenedMs) == [4_000])
    }

    @Test func theWholeItemIsScaledByPlaybackSpeed() {
        #expect(heardLengthMs(6_000, speedPercent: 100) == 6_000)
        #expect(heardLengthMs(6_000, speedPercent: 150) == 4_000)
        #expect(heardLengthMs(6_000, speedPercent: 50) == 12_000)
    }

    @Test func pauseAndResumeIsOnePlay() throws {
        let log = makeLog()
        log.start(recording, origin: .row, attribution: tap, lengthMs: 60_000)
        clock.advance(500)
        let startedAt = clock.timestamp
        log.playing(true)
        clock.advance(6_000)
        log.playing(false)
        // Paused time is not audible.
        clock.advance(30_000)
        log.playing(true)
        clock.advance(6_000)
        log.end(.closed)
        let play = try #require(recorded.plays.only)
        #expect(play.startedAt == startedAt)
        #expect(play.listenedMs == 12_000)
    }

    @Test func aNewItemEndsThePreviousOne() {
        let log = makeLog()
        log.start(recording, origin: .row, attribution: tap, lengthMs: 60_000)
        log.playing(true)
        clock.advance(15_000)
        log.start(PlaySubject(kind: .recording, id: "rec-2"), origin: .row, attribution: tap, lengthMs: 60_000)
        #expect(recorded.plays.map(\.recordingID) == ["rec-1"])
        #expect(recorded.plays.map(\.listenedMs) == [15_000])
        #expect(log.current?.id == "rec-2")
        // The new item starts paused; only a fresh playing signal counts toward it.
        clock.advance(20_000)
        log.end(.closed)
        #expect(recorded.plays.count == 1)
    }

    @Test func keepsTheContextAndListID() throws {
        let log = makeLog()
        log.start(recording, origin: .list(id: "list-1"), attribution: tap, lengthMs: 60_000)
        log.playing(true)
        clock.advance(11_000)
        log.end(.closed)
        let play = try #require(recorded.plays.only)
        #expect(play.context == "list")
        #expect(play.listID == "list-1")
        #expect(play.listenedMs == 11_000)
    }

    @Test func anUnknownLengthWaitsForTenSeconds() {
        let log = makeLog()
        log.start(recording, origin: .row, attribution: tap)
        log.playing(true)
        clock.advance(5_000)
        log.end(.closed)
        #expect(recorded.plays.isEmpty)
    }

    @Test func takesTheLengthOnceLoaded() {
        let log = makeLog()
        log.start(recording, origin: .row, attribution: tap)
        log.setLength(3_000)
        log.playing(true)
        clock.advance(3_000)
        log.end(.closed)
        #expect(recorded.plays.map(\.listenedMs) == [3_000])
    }

    @Test func flushWritesTheOpenPlayAndOpensAFreshOne() throws {
        let log = makeLog()
        log.start(recording, origin: .list(id: "list-1"), attribution: tap, lengthMs: 60_000)
        log.playing(true)
        clock.advance(20_000)
        log.flush()
        #expect(recorded.plays.map(\.listenedMs) == [20_000])
        #expect(log.current == recording)
        let resumedAt = clock.timestamp
        log.playing(true)
        clock.advance(12_000)
        log.end(.closed)
        let second = try #require(recorded.plays.last)
        #expect(recorded.plays.count == 2)
        #expect(second.context == "list")
        #expect(second.listID == "list-1")
        #expect(second.startedAt == resumedAt)
    }

    @Test func dropForgetsTheOpenPlay() {
        let log = makeLog()
        log.start(recording, origin: .row, attribution: tap, lengthMs: 60_000)
        log.playing(true)
        clock.advance(30_000)
        log.drop()
        log.end(.closed)
        #expect(recorded.plays.isEmpty)
        #expect(log.current == nil)
    }

    @Test func aLinkPlayNamesTheLink() throws {
        let log = makeLog()
        log.start(PlaySubject(kind: .link, id: "link-1"), origin: .row, attribution: linkTap, lengthMs: 200_000)
        log.playing(true)
        clock.advance(10_000)
        log.end(.closed)
        let play = try #require(recorded.plays.only)
        #expect(play.linkID == "link-1")
        #expect(play.recordingID == nil)
    }

    /// nil plays the skipped item not at all.
    @Test(arguments: [(Int64?.none, false), (0, false), (2_000, true)])
    func aQueueSkipWritesThePlayUnderWayOnlyOnceItSounded(playedMs: Int64?, written: Bool) throws {
        let log = makeLog()
        log.start(recording, origin: .list(id: "list-1"), attribution: tap, lengthMs: 60_000)
        if let playedMs {
            log.playing(true)
            clock.advance(playedMs)
        }
        log.start(
            PlaySubject(kind: .recording, id: "rec-2"), origin: .list(id: "list-1"), attribution: tap,
            lengthMs: 60_000, following: PlayTransition(skipsPlayUnderWay: true))
        guard written else {
            #expect(recorded.plays.isEmpty)
            return
        }
        let play = try #require(recorded.plays.only)
        #expect(play.recordingID == "rec-1")
        #expect(play.listenedMs == playedMs)
        #expect(play.skipped)
        #expect(!play.repeated)
    }

    @Test func aTunePagePlayIsWrittenInTheTuneContext() throws {
        let log = makeLog()
        log.start(recording, origin: .tune(id: "tune-1"), attribution: tap, lengthMs: 60_000)
        log.playing(true)
        clock.advance(10_000)
        log.end(.closed)
        let play = try #require(recorded.plays.only)
        #expect(play.context == "tune")
        #expect(play.listID == nil)
    }
}

@MainActor
@Suite struct PlayerPlayLogTests {
    private let suite = TemporaryDefaults("PlayLogTests")

    @Test func aRecordingPlayedFromARowIsLogged() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(origin: .row)
        fixture.clock.advance(12_000)
        fixture.player.close()
        let play = try #require(fixture.recorded.plays.only)
        #expect(play.recordingID == "r1")
        #expect(play.context == "row")
        #expect(play.listenedMs == 12_000)
    }

    @Test func aPausedLoadLogsNoPlay() async throws {
        let fixture = ActivityFixture()
        fixture.player.loadPaused(.recording(loggedRecording(), tuneTitle: nil))
        try await eventually { fixture.player.recordingAudio == .loaded }
        try await fixture.heard(playing: false)
        fixture.clock.advance(30_000)
        fixture.player.close()
        #expect(fixture.recorded.plays.isEmpty)
    }

    @Test func pauseAndResumeOnTheSameRecordingIsOnePlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(6_000)
        try await fixture.pause()
        fixture.clock.advance(60_000)
        try await fixture.resume()
        fixture.clock.advance(6_000)
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.listenedMs) == [12_000])
    }

    @Test func startingAnotherItemEndsTheCurrentPlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording("r1")
        fixture.clock.advance(15_000)
        fixture.player.play(.recording(loggedRecording("r2"), tuneTitle: nil))
        #expect(fixture.recorded.plays.map(\.recordingID) == ["r1"])
        #expect(fixture.recorded.plays.map(\.listenedMs) == [15_000])
    }

    @Test func aReplayAfterTheEndIsASecondPlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(20_000)
        fixture.audio.end(.finished)
        #expect(fixture.recorded.plays.map(\.listenedMs) == [20_000])
        try await fixture.heard(playing: false)
        try await fixture.resume()
        fixture.clock.advance(11_000)
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.listenedMs) == [20_000, 11_000])
    }

    @Test func appleMusicNativePlayIsLogged() async throws {
        let fixture = ActivityFixture()
        fixture.music.duration = 200
        fixture.player.play(try #require(PlayerItem.link(link())), origin: .row)
        try await eventually { fixture.player.linkAudio == .native }
        try await fixture.heard(playing: true)
        fixture.clock.advance(30_000)
        try await fixture.pause()
        fixture.player.close()
        let play = try #require(fixture.recorded.plays.only)
        #expect(play.linkID == "l1")
        #expect(play.recordingID == nil)
        #expect(play.context == "row")
        #expect(play.listenedMs == 30_000)
    }

    @Test func anEmbedPlayIsWrittenOnceAtItsStartUntimed() async throws {
        let fixture = ActivityFixture()
        let video = link(url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", provider: "youtube")
        fixture.player.play(try #require(PlayerItem.link(video)), origin: .row)
        #expect(fixture.player.embed != nil)
        fixture.clock.advance(60_000)
        fixture.player.close()
        let play = try #require(fixture.recorded.plays.only)
        #expect(play.linkID == "l1")
        #expect(play.listenedMs == 0)
        #expect(!play.timed)
        #expect(play.service == "youtube")
        #expect(!play.openedExternally)
    }

    /// Stop ends an embed's play as a pause does, and Play, or a play of the link from a row,
    /// starts a new one.
    @Test func eachStartAfterStoppingAnEmbedIsANewPlay() async throws {
        let fixture = ActivityFixture()
        let video = try #require(
            PlayerItem.link(link(url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", provider: "youtube")))
        fixture.player.play(video, origin: .row)
        fixture.player.toggleEmbed()
        #expect(fixture.recorded.plays.count == 1)
        fixture.player.toggleEmbed()
        #expect(fixture.recorded.plays.count == 2)
        fixture.player.toggleEmbed()
        fixture.player.play(video, origin: .row)
        fixture.player.close()
        #expect(fixture.recorded.plays.count == 3)
        #expect(fixture.recorded.plays.allSatisfy { $0.timed == false && $0.context == "row" })
    }

    @Test func anAppleMusicSongPlayedThroughMusicKitIsTimed() async throws {
        let fixture = ActivityFixture()
        fixture.music.duration = 200
        fixture.player.play(try #require(PlayerItem.link(link())), origin: .row)
        try await eventually { fixture.player.linkAudio == .native }
        try await fixture.heard(playing: true)
        fixture.clock.advance(12_000)
        fixture.player.close()
        let play = try #require(fixture.recorded.plays.only)
        #expect(play.timed)
        #expect(play.service == "apple_music")
        #expect(play.listenedMs == 12_000)
    }

    private func recordingList(_ fixture: ActivityFixture) -> CrosstuneUI.PlaybackQueue {
        let playback = CrosstuneUI.PlaybackQueue(
            player: fixture.player, commands: NoTrackCommands(), defaults: suite.defaults)
        playback.resolve = { _, tuneID in
            CrosstuneUI.PlaybackQueue.Turn(
                title: "Tune \(tuneID)", item: .recording(loggedRecording("r\(tuneID)", tuneID: tuneID), tuneTitle: nil)
            )
        }
        return playback
    }

    @Test func nextWritesThePlayUnderWayAsSkipped() async throws {
        let fixture = ActivityFixture()
        let playback = recordingList(fixture)
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
        try await eventually { fixture.audio.isPlaying && fixture.player.item?.id == "ra" }
        try await fixture.heard(playing: true)
        fixture.clock.advance(2_000)
        playback.next()
        try await eventually { fixture.player.item?.id == "rb" }
        let play = try #require(fixture.recorded.plays.only)
        #expect(play.recordingID == "ra")
        #expect(play.listenedMs == 2_000)
        #expect(play.skipped)
    }

    @Test func previousAfterThreeSecondsIsAReplayNotASkip() async throws {
        let fixture = ActivityFixture()
        let playback = recordingList(fixture)
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
        try await eventually { fixture.audio.isPlaying && fixture.player.item?.id == "ra" }
        try await fixture.heard(playing: true)
        fixture.clock.advance(12_000)
        fixture.audio.elapsed = 12
        playback.previous()
        fixture.clock.advance(11_000)
        playback.end(.closed)
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.recordingID) == ["ra", "ra"])
        #expect(fixture.recorded.plays.map(\.listenedMs) == [12_000, 11_000])
        #expect(fixture.recorded.plays.map(\.skipped) == [false, false])
        #expect(fixture.recorded.plays.map(\.repeated) == [false, true])
    }

    @Test func repeatOneWritesTheReplayAsRepeated() async throws {
        let fixture = ActivityFixture()
        let playback = recordingList(fixture)
        playback.cycleRepeat()
        playback.cycleRepeat()
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
        try await eventually { fixture.audio.isPlaying && fixture.player.item?.id == "ra" }
        try await fixture.heard(playing: true)
        fixture.clock.advance(15_000)
        fixture.audio.end(.finished)
        try await eventually { fixture.audio.isPlaying }
        try await fixture.heard(playing: true)
        fixture.clock.advance(12_000)
        playback.end(.closed)
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.recordingID) == ["ra", "ra"])
        #expect(fixture.recorded.plays.map(\.skipped) == [false, false])
        #expect(fixture.recorded.plays.map(\.repeated) == [false, true])
    }

    @Test func listPlaybackLogsListContext() async throws {
        let fixture = ActivityFixture()
        let playback = CrosstuneUI.PlaybackQueue(
            player: fixture.player, commands: NoTrackCommands(), defaults: suite.defaults)
        playback.resolve = { _, tuneID in
            CrosstuneUI.PlaybackQueue.Turn(
                title: "Tune \(tuneID)", item: .recording(loggedRecording("r\(tuneID)", tuneID: tuneID), tuneTitle: nil)
            )
        }
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
        try await eventually { fixture.audio.isPlaying && fixture.player.item?.id == "ra" }
        try await fixture.heard(playing: true)
        fixture.clock.advance(15_000)
        fixture.audio.end(.finished)
        try await eventually { fixture.player.item?.id == "rb" }
        let play = try #require(fixture.recorded.plays.only)
        #expect(play.recordingID == "ra")
        #expect(play.context == "list")
        #expect(play.listID == "list1")
    }

    private func playlist(_ fixture: ActivityFixture, _ items: [String: PlayerItem]) throws -> CrosstuneUI.PlaybackQueue
    {
        let playback = CrosstuneUI.PlaybackQueue(
            player: fixture.player, commands: NoTrackCommands(), defaults: suite.defaults)
        playback.resolve = { _, tuneID in
            items[tuneID].map { CrosstuneUI.PlaybackQueue.Turn(title: "Tune \(tuneID)", item: $0) }
        }
        return playback
    }

    @Test func aPlaylistSongLogsItsListAndLink() async throws {
        let fixture = ActivityFixture()
        fixture.music.duration = 200
        let playback = try playlist(fixture, ["a": try #require(PlayerItem.link(link()))])
        playback.startList(listID: "list1", name: "Session", keys: ["a"], shuffled: false)
        try await eventually { fixture.player.linkAudio == .native }
        try await fixture.heard(playing: true)
        fixture.clock.advance(12_000)
        playback.end(.closed)
        fixture.player.close()
        let play = try #require(fixture.recorded.plays.only)
        #expect(play.linkID == "l1")
        #expect(play.recordingID == nil)
        #expect(play.context == "list")
        #expect(play.listID == "list1")
        #expect(play.listenedMs == 12_000)
    }

    @Test func aSyncedAddressChangeKeepsTheQueuedSongsPlay() async throws {
        let fixture = ActivityFixture()
        fixture.music.duration = 200
        let playback = try playlist(fixture, ["a": try #require(PlayerItem.link(link()))])
        playback.startList(listID: "list1", name: "Session", keys: ["a"], shuffled: false)
        try await eventually { fixture.player.linkAudio == .native }
        try await fixture.heard(playing: true)
        fixture.clock.advance(6_000)
        let moved = "https://music.apple.com/us/album/the-silver-spear/1440833081?i=1440833099"
        fixture.player.linkChanged(id: "l1", to: link(url: moved))
        #expect(fixture.recorded.plays.isEmpty)
        try await eventually { fixture.player.linkAudio == .native && fixture.music.isPlaying }
        try await fixture.heard(playing: true)
        fixture.clock.advance(6_000)
        playback.end(.closed)
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.listenedMs) == [12_000])
        #expect(fixture.recorded.plays.map(\.listID) == ["list1"])
    }

    @Test func aSyncedAddressMusicKitCannotPlayKeepsTheTimedPlay() async throws {
        let fixture = ActivityFixture()
        fixture.music.duration = 200
        fixture.player.play(try #require(PlayerItem.link(link())), origin: .row)
        try await eventually { fixture.player.linkAudio == .native }
        try await fixture.heard(playing: true)
        fixture.clock.advance(12_000)
        fixture.player.linkChanged(
            id: "l1", to: link(url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", provider: "youtube"))
        #expect(fixture.player.embed != nil)
        fixture.player.close()
        let play = try #require(fixture.recorded.plays.only)
        #expect(play.timed)
        #expect(play.listenedMs == 12_000)
        #expect(play.service == "apple_music")
    }

    @Test func anAppleMusicSongStoppingAtItsEndCountsAReplayAsASecondPlay() async throws {
        let fixture = ActivityFixture()
        fixture.music.duration = 200
        fixture.player.play(try #require(PlayerItem.link(link())), origin: .row)
        try await eventually { fixture.player.linkAudio == .native }
        try await fixture.heard(playing: true)
        fixture.clock.advance(30_000)
        // MusicKit stops at the end of a song played on its own without reporting an end.
        fixture.music.elapsed = 199.6
        fixture.music.isPlaying = false
        try await eventually { fixture.recorded.plays.count == 1 }
        #expect(fixture.recorded.plays.map(\.listenedMs) == [30_000])
        try await fixture.heard(playing: false)
        fixture.music.elapsed = 0
        try await fixture.resume()
        fixture.clock.advance(11_000)
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.listenedMs) == [30_000, 11_000])
    }

    @Test func aPauseBeforeTheEndKeepsOnePlay() async throws {
        let fixture = ActivityFixture()
        fixture.music.duration = 200
        fixture.player.play(try #require(PlayerItem.link(link())), origin: .row)
        try await eventually { fixture.player.linkAudio == .native }
        try await fixture.heard(playing: true)
        fixture.clock.advance(6_000)
        fixture.music.elapsed = 150
        try await fixture.pause()
        try await fixture.resume()
        fixture.clock.advance(6_000)
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.listenedMs) == [12_000])
    }

    @Test func backgroundWhilePausedFlushesThePlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(14_000)
        try await fixture.pause()
        fixture.player.leftForeground()
        #expect(fixture.recorded.plays.map(\.listenedMs) == [14_000])
        // What plays after coming back is a play of its own.
        try await fixture.resume()
        fixture.clock.advance(3_000)
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.listenedMs) == [14_000])
    }

    @Test func backgroundWhilePlayingKeepsOnePlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(8_000)
        fixture.player.leftForeground()
        #expect(fixture.recorded.plays.isEmpty)
        fixture.clock.advance(8_000)
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.listenedMs) == [16_000])
    }

    @Test func leavingTheStoreDropsTheOpenPlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(30_000)
        fixture.player.leaveStore()
        #expect(fixture.recorded.plays.isEmpty)
        #expect(fixture.player.activityWriter == nil)
    }

    @Test func anotherStoresWriterDropsTheOpenPlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(30_000)
        let other = ActivityRecorded()
        fixture.player.activityWriter = other.writer
        fixture.player.close()
        #expect(fixture.recorded.plays.isEmpty)
        #expect(other.plays.isEmpty)
    }

    @Test func theSameStoresWriterKeepsTheOpenPlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(30_000)
        fixture.player.activityWriter = fixture.recorded.writer
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.listenedMs) == [30_000])
    }
}

/// Offers no next or previous to the system.
@MainActor
private final class NoTrackCommands: TrackCommands {
    func enable(
        nextAvailable: Bool, previousAvailable: Bool, next: @escaping @MainActor () -> Void,
        previous: @escaping @MainActor () -> Void
    ) {}
    func setAvailable(next: Bool, previous: Bool) {}
    func disable() {}
}

@MainActor
@Suite struct StoreActivityWriterTests {
    private let root = TemporaryRoot()

    @Test func recordsAPlayUnderItsRecordingsTuneWithoutStartingASync() async throws {
        let store = try root.open()
        try await store.database.write { db in
            try Tune(id: "t1", title: "Silver Spear").insert(db)
            try loggedRecording("r1", tuneID: "t1").insert(db)
            try link("l1").insert(db)
        }
        let writer = ActivityWriter.store(store)
        writer.play(PlayEvent(context: "row", startedAt: noon, listenedMs: 12_000, recordingID: "r1"))
        writer.play(PlayEvent(context: "row", startedAt: noon, listenedMs: 12_000, linkID: "l1"))
        writer.practice(
            PracticeSession(recordingID: "r1", startedAt: noon, durationMs: 12_000, speedPercent: 80, pitchCents: 0))
        let stored = { try await store.read { db in (try PlayEvent.fetchAll(db), try PracticeSession.fetchAll(db)) } }
        try await eventually({
            let (plays, sessions) = try await stored()
            return plays.count == 2 && sessions.count == 1
        })
        let (plays, sessions) = try await stored()
        #expect(plays.map(\.tuneID) == ["t1", "t1"])
        #expect(sessions.map(\.tuneID) == ["t1"])
    }
}

extension Array {
    /// The one element, or nil when there are none or several.
    var only: Element? { count == 1 ? first : nil }
}

/// Collects what a play log reports as each play ends.
@MainActor
private final class EndedPlays {
    private(set) var all: [ReportedPlay] = []

    func take(_ ended: ReportedPlay) { all.append(ended) }
}

/// Every play that sounded reports once as it ends, however short, beside the plays the log
/// writes.
@MainActor
@Suite struct PlaybackEndedTests {
    @Test func aSkipAfterThreeSecondsStillReportsAnEnd() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording("r1")
        fixture.clock.advance(3_000)
        fixture.player.play(.recording(loggedRecording("r2"), tuneTitle: nil))
        try await eventually { fixture.sent("playback_ended").count == 1 }
        let report = try #require(fixture.sent("playback_ended").only)
        #expect(report["listened_bucket"] == .string("<10s"))
        #expect(report["ended_by"] == .string("skipped"))
        #expect(report["completed"] == .bool(false))
        #expect(report["recording_id"] == .string("r1"))
        #expect(fixture.recorded.plays.isEmpty)
    }

    @Test func aPauseAndResumeIsOnePlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(20_000)
        try await fixture.pause()
        fixture.clock.advance(60_000)
        try await fixture.resume()
        fixture.clock.advance(20_000)
        fixture.audio.end(.finished)
        try await eventually { !fixture.sent("playback_ended").isEmpty }
        let report = try #require(fixture.sent("playback_ended").only)
        #expect(report["listened_bucket"] == .string("30s-2m"))
        #expect(report["completed"] == .bool(true))
        #expect(report["ended_by"] == .string("finished"))
    }

    @Test func playEndedAfterALockScreenPauseIsSystemControlled() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(20_000)
        fixture.audio.onSystemCommand?()
        try await fixture.pause()
        fixture.player.leftForeground()
        try await eventually { !fixture.sent("playback_ended").isEmpty }
        let report = try #require(fixture.sent("playback_ended").only)
        #expect(report["ended_by"] == .string("paused"))
        #expect(report["system_controlled"] == .bool(true))
    }

    @Test func playEndedWithOnlyInAppControlsIsNotSystemControlled() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(20_000)
        try await fixture.pause()
        fixture.player.leftForeground()
        try await eventually { !fixture.sent("playback_ended").isEmpty }
        let report = try #require(fixture.sent("playback_ended").only)
        #expect(report["ended_by"] == .string("paused"))
        #expect(report["system_controlled"] == .bool(false))
    }

    @Test func aSystemCommandMarksOnlyThePlayItActedOn() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording("r1")
        fixture.clock.advance(12_000)
        fixture.audio.onSystemCommand?()
        try await fixture.playRecording("r2")
        fixture.clock.advance(12_000)
        fixture.player.close()
        try await eventually { fixture.sent("playback_ended").count == 2 }
        let reports = fixture.sent("playback_ended")
        let first = try #require(reports.first { $0["recording_id"] == .string("r1") })
        let second = try #require(reports.first { $0["recording_id"] == .string("r2") })
        #expect(first["system_controlled"] == .bool(true))
        #expect(second["system_controlled"] == .bool(false))
    }

    @Test func aPlayThatNeverSoundedReportsNothing() {
        let clock = ActivityClock()
        let ended = EndedPlays()
        let log = PlayLog(clock: { clock.instant }, now: { clock.date }, write: { _ in })
        log.onEnd = { ended.take($0) }
        log.start(PlaySubject(kind: .recording, id: "rec-1"), origin: .row, attribution: tap, lengthMs: 60_000)
        clock.advance(30_000)
        log.end(.closed)
        #expect(ended.all.isEmpty)
    }

    @Test func aSingleListRowPlayIsNotAPlaylist() async throws {
        let fixture = ActivityFixture()
        fixture.player.play(.recording(loggedRecording(), tuneTitle: nil), origin: .list(id: "list1"), source: .list)
        try await eventually { fixture.audio.isPlaying }
        try await fixture.heard(playing: true)
        fixture.clock.advance(12_000)
        fixture.player.close()
        try await eventually { !fixture.sent("playback_ended").isEmpty }
        let report = try #require(fixture.sent("playback_ended").only)
        #expect(report["queue"] == .string("single"))
        #expect(report["source"] == .string("list"))
        #expect(report["trigger"] == .string("chosen"))
        #expect(report["list_id"] == .string("list1"))
        #expect(report["ended_by"] == .string("closed"))
    }

    @Test func aSlipperyHillRecordingPlaysAsSlipperyHill() async throws {
        let fixture = ActivityFixture()
        let saved = Recording(
            id: "r1", tuneID: "t1", source: "import", origin: "slippery_hill", recordedAt: noon, label: "Jam",
            state: "ready", sourceDurationMs: 60_000, speedPercent: 100, pitchCents: 0)
        fixture.player.play(.recording(saved, tuneTitle: nil), origin: .row, source: .tune)
        try await eventually { fixture.audio.isPlaying }
        try await fixture.heard(playing: true)
        fixture.clock.advance(12_000)
        fixture.player.close()
        try await eventually { !fixture.sent("playback_ended").isEmpty }
        let report = try #require(fixture.sent("playback_ended").only)
        #expect(report["kind"] == .string("archive"))
        #expect(report["source"] == .string("tune"))
        #expect(report["service"] == nil)
    }

    @Test func aLinkPlayCarriesItsService() async throws {
        let fixture = ActivityFixture()
        fixture.music.duration = 200
        fixture.player.play(try #require(PlayerItem.link(link())), origin: .row, source: .tune)
        try await eventually { fixture.player.linkAudio == .native }
        try await fixture.heard(playing: true)
        fixture.clock.advance(30_000)
        try await fixture.pause()
        fixture.player.close()
        try await eventually { !fixture.sent("playback_ended").isEmpty }
        let report = try #require(fixture.sent("playback_ended").only)
        #expect(report["kind"] == .string("link"))
        #expect(report["service"] == .string("apple_music"))
        #expect(report["link_id"] == .string("l1"))
        #expect(report["recording_id"] == nil)
    }

    @Test func anUnfiledRecordingsPlaySendsNoTuneID() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.database.write { db in
            try Tune(id: "t1", title: "Silver Spear").insert(db)
            try loggedRecording("r1", tuneID: "t1").insert(db)
            try loggedRecording("r2", tuneID: nil).insert(db)
        }
        let fixture = ActivityFixture()
        fixture.player.activityWriter = .store(store)
        try await fixture.playRecording("r1")
        fixture.clock.advance(12_000)
        try await fixture.playRecording("r2", tuneID: nil)
        fixture.clock.advance(12_000)
        fixture.player.close()
        try await eventually { fixture.sent("playback_ended").count == 2 }
        let reports = fixture.sent("playback_ended")
        let filed = try #require(reports.first { $0["recording_id"] == .string("r1") })
        let unfiled = try #require(reports.first { $0["recording_id"] == .string("r2") })
        #expect(filed["tune_id"] == .string("t1"))
        #expect(unfiled["tune_id"] == nil)
    }
}

/// The play and visit open as the Mac app quits are reported at once, so the flush that
/// follows sends them.
@MainActor
@Suite struct AppQuitReportTests {
    /// The names of the captures and flushes the sink has heard, in order.
    private func heard(_ fixture: ActivityFixture) -> [String] {
        fixture.sink.calls.compactMap {
            switch $0 {
            case .capture(let name, _, _): name
            case .flush: "flush"
            default: nil
            }
        }
    }

    @Test func quittingMidPlayReportsThePlayAsClosedBeforeTheFlush() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(12_000)

        fixture.player.appQuitting()
        fixture.sink.client.flush()

        #expect(heard(fixture) == ["playback_ended", "flush"])
        let report = try #require(fixture.sent("playback_ended").only)
        #expect(report["ended_by"] == .string("closed"))
        #expect(report["tune_id"] == .string("t1"))
        #expect(fixture.recorded.plays.map(\.listenedMs) == [12_000])
    }

    @Test func quittingMidPracticeReportsThePracticeBeforeTheFlush() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        fixture.player.screenOpened("r1")
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.clock.advance(20_000)

        fixture.player.appQuitting()
        fixture.sink.client.flush()

        #expect(heard(fixture) == ["practice_ended", "flush"])
        let report = try #require(fixture.sent("practice_ended").only)
        #expect(report["tune_id"] == .string("t1"))
        #expect(fixture.recorded.sessions.map(\.durationMs) == [20_000])
    }

    @Test func quittingWithTheTuneUnknownStillReportsBeforeTheFlush() async throws {
        let fixture = ActivityFixture()
        fixture.player.play(PlayerItem(kind: .recording, id: "r1", title: "Jam"), origin: .row)
        try await eventually { fixture.audio.isPlaying }
        try await fixture.heard(playing: true)
        fixture.clock.advance(12_000)

        fixture.player.appQuitting()
        fixture.sink.client.flush()

        #expect(heard(fixture) == ["playback_ended", "flush"])
        #expect(fixture.sent("playback_ended").only?["tune_id"] == nil)
    }

    @Test func backgroundingWhilePausedReportsThePlayAtOnceWithItsTune() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.clock.advance(14_000)
        try await fixture.pause()

        fixture.player.leftForeground()

        #expect(fixture.sent("playback_ended").map { $0["tune_id"] } == [.string("t1")])
    }

    @Test func aLinkPlayReportsItsTuneAtOnce() async throws {
        let fixture = ActivityFixture()
        fixture.music.duration = 200
        fixture.player.play(try #require(PlayerItem.link(link())), origin: .row, source: .tune)
        try await eventually { fixture.player.linkAudio == .native }
        try await fixture.heard(playing: true)
        fixture.clock.advance(12_000)

        fixture.player.close()

        #expect(fixture.sent("playback_ended").map { $0["tune_id"] } == [.string("t1")])
    }

    /// The recording screen's play carries on in the dock as the screen's, not as a tap there.
    @Test func playingOnAfterTheScreenClosesKeepsTheScreensAttribution() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        fixture.player.screenOpened("r1")
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.clock.advance(20_000)
        fixture.player.screenClosed()
        fixture.clock.advance(11_000)

        fixture.player.close()

        let report = try #require(fixture.sent("playback_ended").last)
        #expect(report["source"] == .string("recording"))
        #expect(report["trigger"] == .string("chosen"))
        #expect(report["queue"] == .string("single"))
        #expect(fixture.recorded.plays.map(\.context) == ["dock"])
    }
}

/// The URLs a test's opener was handed, in order.
@MainActor
private final class OpenedURLs {
    private(set) var all: [URL] = []

    func open(_ url: URL) { all.append(url) }
}

/// The loaded link followed out to its provider reports once, from the bar, the dock, or the
/// embed's own link to its site.
@MainActor
@Suite struct LoadedLinkOpenTests {
    private let video = "https://www.youtube.com/watch?v=dQw4w9WgXcQ"

    @Test func openingTheLoadedLinkInItsProviderReportsOnce() async throws {
        let fixture = ActivityFixture()
        let item = try #require(PlayerItem.link(link()))
        fixture.player.play(item, origin: .row)
        let opened = OpenedURLs()

        fixture.player.openLinkInProvider(with: opened.open)

        #expect(
            fixture.sink.captures.filter { $0.name == "link_opened_externally" } == [
                .init(
                    name: "link_opened_externally",
                    properties: ["service": .string("apple_music"), "link_id": .string("l1")])
            ])
        #expect(opened.all == [try #require(item.link?.providerURL)])
    }

    @Test func theEmbedOpeningItsProviderReportsTheLoadedLink() throws {
        let fixture = ActivityFixture()
        fixture.player.play(try #require(PlayerItem.link(link("l2", url: video, provider: "youtube"))), origin: .row)
        let opened = OpenedURLs()
        let stage = EmbedStage(openExternally: opened.open)
        stage.onOpened = { [player = fixture.player] in player.embedOpened($0) }
        let page = try #require(URL(string: video))

        stage.openFromEmbed(page)

        #expect(fixture.sent("link_opened_externally") == [["service": .string("youtube"), "link_id": .string("l2")]])
        #expect(opened.all == [page])
    }

    @Test(arguments: [false, true])
    func theLoadedLinkOpenedInItsProviderIsWrittenAsAPlay(fromEmbed: Bool) throws {
        let fixture = ActivityFixture()
        fixture.player.play(
            try #require(PlayerItem.link(link("l2", url: video, provider: "youtube"))),
            origin: .list(id: "list1"))
        let opened = OpenedURLs()

        if fromEmbed {
            fixture.player.embedOpened(try #require(URL(string: video)))
        } else {
            fixture.player.openLinkInProvider(with: opened.open)
        }

        // The embed's own start was written first, as a play in the app.
        #expect(fixture.recorded.plays.map(\.openedExternally) == [false, true])
        let play = try #require(fixture.recorded.plays.last)
        #expect(play.linkID == "l2")
        #expect(play.listenedMs == 0)
        #expect(!play.timed)
        #expect(play.service == "youtube")
        #expect(play.context == "list")
        #expect(play.listID == "list1")
    }

    @Test func theEmbedOpeningAnotherSiteReportsNoOpen() throws {
        let fixture = ActivityFixture()
        fixture.player.play(try #require(PlayerItem.link(link("l2", url: video, provider: "youtube"))), origin: .row)
        let opened = OpenedURLs()
        let stage = EmbedStage(openExternally: opened.open)
        stage.onOpened = { [player = fixture.player] in player.embedOpened($0) }
        let page = try #require(URL(string: "https://consent.google.com/ml?continue=https://www.youtube.com"))

        stage.openFromEmbed(page)

        #expect(fixture.sent("link_opened_externally").isEmpty)
        #expect(opened.all == [page])
    }

    @Test(arguments: [
        ("https://geo.music.apple.com/us/album/1440833081", "apple_music", true),
        ("https://www.spotify.com/", "spotify", true),
        ("https://m.youtube.com/watch?v=dQw4w9WgXcQ", "youtube", true),
        ("https://artist.bandcamp.com/track/reel", "bandcamp", true),
        ("https://consent.youtube.com.example.com/", "youtube", false),
        ("https://accounts.google.com/", "youtube", false),
        ("https://music.apple.com/", "spotify", false),
    ])
    func anEmbedsProviderSiteIsAnyPageUnderItsDomains(url: String, provider: String, isProvider: Bool) throws {
        #expect(PlayerModel.isProviderSite(try #require(URL(string: url)), provider: provider) == isProvider)
    }

    @Test func nothingLoadedReportsNoOpen() {
        let fixture = ActivityFixture()
        let opened = OpenedURLs()

        fixture.player.openLinkInProvider(with: opened.open)
        fixture.player.embedOpened(URL(string: songURL)!)

        #expect(fixture.sink.captures.isEmpty)
        #expect(opened.all.isEmpty)
    }
}
