import CrosstuneAudio
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneUI

/// Answers every next and previous offer without a system to show them on.
@MainActor
private final class SilentTrackCommands: TrackCommands {
    func enable(
        nextAvailable: Bool, previousAvailable: Bool, next: @escaping @MainActor () -> Void,
        previous: @escaping @MainActor () -> Void
    ) {}
    func setAvailable(next: Bool, previous: Bool) {}
    func disable() {}
}

/// A recording practiced at 75% and two semitones up, with one loop.
private func practiced(_ id: String) -> Recording {
    Recording(
        id: id, tuneID: "t\(id)", source: "microphone", recordedAt: noon, label: "Jam", state: "ready",
        sourceDurationMs: 60_000, speedPercent: 75, pitchCents: 200)
}

private func loop(_ recordingID: String) -> RecordingLoop {
    RecordingLoop(
        id: "loop1", createdAt: noon, updatedAt: noon, recordingID: recordingID, label: nil, startMs: 1_000,
        endMs: 5_000, color: 0)
}

private let noLoopWrites = LoopWriter(
    add: { _, _ in throw CancellationError() }, update: { _, _, _ in }, remove: { _ in })

/// What practice on the recording page does to take over a recording the player plays as
/// recorded.
enum PracticeAction: CaseIterable, Sendable {
    case play, speed, pitch, isolate, loopMark
}

/// A list or tune plays each recording as recorded; only the recording page plays it with its
/// saved settings, and practice there takes the playback over.
@MainActor
@Suite final class AsRecordedPlaybackTests {
    private let suite = TemporaryDefaults("AsRecordedPlaybackTests")
    private let fixture = ActivityFixture()
    private let playback: CrosstuneUI.PlaybackQueue
    private let window = UUID()

    init() {
        playback = CrosstuneUI.PlaybackQueue(
            player: fixture.player, commands: SilentTrackCommands(), defaults: suite.defaults,
            analytics: fixture.sink.client)
        playback.resolve = { _, key in
            CrosstuneUI.PlaybackQueue.Turn(title: "Tune \(key)", item: .recording(practiced("r\(key)"), tuneTitle: nil))
        }
    }

    private var player: PlayerModel { fixture.player }
    private var audio: FakeAudio { fixture.audio }

    /// Starts the list on tunes a and b, and waits until recording ra plays.
    private func startList(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        playback.startList(listID: "list1", name: "Session", keys: ["a", "b"], shuffled: false)
        try await eventually(sourceLocation: sourceLocation) {
            player.item?.id == "ra" && player.recordingAudio == .loaded && audio.isPlaying
        }
        try await fixture.heard(playing: true)
    }

    /// Shows recording `id`'s page in the window, as opening it does.
    private func openPage(_ id: String = "ra") -> (RecordingPageModel, PracticeModel) {
        let page = RecordingPageModel(
            recordingID: id, parent: RecordingPageParent(showsClose: false) {}, analytics: .noop)
        let practice = PracticeModel(
            player: player, recording: practiced(id), file: nil, writer: noLoopWrites, page: page.screen,
            announce: { _ in })
        page.practice = practice
        page.shown(.page, on: player, window: window, practice: practice)
        return (page, practice)
    }

    private func rate() -> String? { audio.calls.last { $0.hasPrefix("setRate") } }
    private func loads() -> Int { audio.calls.count { $0 == "load" } }

    @Test func aListPlayOfARecordingSavedAt75PercentLoadsAt100() async throws {
        try await startList()

        #expect(rate() == "setRate(100)")
        #expect(audio.calls.contains("setPitch(200)") == false)
        #expect(player.speedPercent == 100)
        #expect(player.pitchCents == 0)
        #expect(player.loops.isRepeating == false)
    }

    @Test(arguments: [(onPage: true, rate: "setRate(75)"), (onPage: false, rate: "setRate(100)")])
    func aPlayStartedOnTheRecordingPageUsesItsSavedSettings(onPage: Bool, rate expected: String) async throws {
        player.play(.recording(practiced("r1"), tuneTitle: nil), page: onPage ? UUID() : nil)
        try await eventually { player.recordingAudio == .loaded }

        #expect(rate() == expected)
        #expect(player.settingsMode == (onPage ? .saved : .asRecorded))
    }

    /// Plays recording `ra` as a row does, as recorded, and waits until it plays.
    private func playRow(sourceLocation: SourceLocation = #_sourceLocation) async throws {
        player.play(.recording(practiced("ra"), tuneTitle: nil), origin: .row)
        try await eventually(sourceLocation: sourceLocation) {
            player.item?.id == "ra" && player.recordingAudio == .loaded && audio.isPlaying
        }
        try await fixture.heard(playing: true)
    }

    @Test func openingThePageOfTheRecordingAListPlaysEndsTheListAndStopsPlayback() async throws {
        try await startList()

        _ = openPage()

        #expect(playback.isActive == false)
        #expect(player.queue == nil)
        #expect(player.item == nil)
        #expect(audio.isPlaying == false)
        #expect(PlayerBar.isShown(player, playback, in: window) == false)
        #expect(fixture.sent("playlist_ended").map { $0["ended_by"] } == [.string("closed")])
    }

    @Test func openingAnotherRecordingsPageLeavesTheListPlaying() async throws {
        try await startList()
        let calls = audio.calls.count

        _ = openPage("rb")

        #expect(playback.isActive)
        #expect(player.item?.id == "ra")
        #expect(audio.calls.count == calls)
        #expect(PlayerBar.isShown(player, playback, in: window))
    }

    /// The list plays tune a while the page of recording rb is open, then moves on onto it.
    private func listReachesOpenPage() async throws -> (RecordingPageModel, PracticeModel) {
        let opened = openPage("rb")
        try await startList()
        playback.next()
        try await eventually { player.item?.id == "rb" && player.recordingAudio == .loaded && audio.isPlaying }
        return opened
    }

    @Test func aListReachingTheRecordingOfAnOpenPageKeepsPlayingItWithTheBar() async throws {
        let (page, _) = try await listReachesOpenPage()
        defer { page.hidden(.page) }

        #expect(playback.isActive)
        #expect(player.queue === playback)
        #expect(rate() == "setRate(100)")
        #expect(PlayerBar.isShown(player, playback, in: window))
    }

    @Test func practiceOnAPageTheListReachedEndsTheListAndTakesTheRecordingOver() async throws {
        let (page, practice) = try await listReachesOpenPage()
        defer { page.hidden(.page) }

        practice.setSpeed(80)

        #expect(playback.isActive == false)
        #expect(player.settingsMode == .saved)
        #expect(rate() == "setRate(80)")
        #expect(audio.isPlaying)
        #expect(PlayerBar.isShown(player, playback, in: window) == false)
        #expect(fixture.sent("playlist_ended").map { $0["ended_by"] } == [.string("closed")])
    }

    @Test(arguments: PracticeAction.allCases)
    func practiceOnThePageTakesOverARowPlayWithTheSavedSettings(_ action: PracticeAction) async throws {
        try await playRow()
        let (_, practice) = openPage()
        player.loopsChanged(id: "ra", to: [loop("ra")])
        audio.seek(to: 12)
        let loaded = loads()
        let releases = audio.calls.count { $0 == "releaseSession" }

        switch action {
        case .play:
            practice.togglePlay()
            #expect(audio.isPlaying == false)
            practice.togglePlay()
        case .speed: practice.setSpeed(80)
        case .pitch: practice.setPitch(-100)
        case .isolate:
            practice.setIsolate(IsolateSetting(effect: .mute, panStart: -60, panEnd: 20, lowHz: 200, highHz: 4000))
        case .loopMark: practice.toggleRepeat(loopID: "loop1")
        }

        #expect(player.settingsMode == .saved)
        #expect(rate() == (action == .speed ? "setRate(80)" : "setRate(75)"))
        // The recording plays on where it was, with no reload.
        #expect(loads() == loaded)
        #expect(audio.calls.count { $0 == "releaseSession" } == releases)
        #expect(audio.isPlaying)
        #expect(action == .loopMark ? player.loops.isRepeating : audio.elapsed == 12)
        #expect(PlayerBar.isShown(player, playback, in: window) == false)
    }

    @Test(arguments: [RecordingRoute.trim, .split])
    func playInTheTrimOrSplitViewOnThePageTakesOverARowPlay(_ route: RecordingRoute) async throws {
        let root = TemporaryRoot()
        let commands = CrosstuneCommands.Commands(store: try root.open())
        try await playRow()
        let (page, _) = openPage()
        audio.pause()
        let rows = ScreenRows(
            recording: practiced("ra"), file: nil, tuneID: nil, tuneTitle: nil, partStructure: nil, shownPlace: nil)
        let unlimited = PlayingRecordings.from([practiced("ra")], limit: nil)

        switch route {
        case .trim:
            page.openTrim(rows, disabledReason: nil, playing: unlimited, commands: commands, player: player)
            try #require(page.trim).startPractice()
        case .split:
            page.openSplit(rows, disabledReason: nil, playing: unlimited, commands: commands, player: player)
            let split = try #require(page.split)
            split.attach(audio)
            split.togglePlay()
        }

        #expect(player.settingsMode == .saved)
        // The editor holds normal speed while it shows, and the saved settings apply after.
        #expect(rate() == "setRate(100)")
        page.leaveEditor()
        #expect(rate() == "setRate(75)")
    }

    @Test func practiceTakingOverARowPlayWritesThePlayThenAPracticeSession() async throws {
        try await playRow()
        fixture.clock.advance(12_000)
        let (page, practice) = openPage()

        practice.setSpeed(80)
        // As the page's view does once practice starts.
        page.openVisit(practice)
        try await fixture.fed { $0.playing && $0.speedPercent == 80 }
        #expect(fixture.recorded.plays.map(\.context) == ["row"])
        #expect(fixture.recorded.plays.map(\.listenedMs) == [12_000])
        fixture.clock.advance(15_000)
        page.hidden(.page)
        try await eventually { player.shownPages.isEmpty }

        let session = try #require(fixture.recorded.sessions.only)
        #expect(session.durationMs == 15_000)
        #expect(session.speedPercent == 80)
        #expect(fixture.recorded.plays.count == 1)
    }

    @Test func anAsRecordedRowPlayOfThePracticedRecordingEndsTheVisit() async throws {
        player.play(.recording(practiced("ra"), tuneTitle: nil), page: UUID())
        try await eventually { player.recordingAudio == .loaded && audio.isPlaying }
        let (page, _) = openPage()
        player.setSpeed(80)
        try await fixture.fed { $0.playing && $0.speedPercent == 80 }
        fixture.clock.advance(12_000)

        player.play(.recording(practiced("ra"), tuneTitle: nil), origin: .row)
        try await fixture.fed { $0.playing && $0.speedPercent == 100 }
        #expect(fixture.recorded.sessions.map(\.durationMs) == [12_000])
        fixture.clock.advance(15_000)
        player.close()
        page.hidden(.page)

        #expect(fixture.recorded.sessions.count == 1)
        #expect(fixture.recorded.plays.map(\.listenedMs) == [15_000])
        #expect(fixture.recorded.plays.map(\.context) == ["row"])
    }
}
