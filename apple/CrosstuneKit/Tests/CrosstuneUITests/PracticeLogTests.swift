import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneUI

@MainActor
struct PracticeLogTests {
    private let clock = ActivityClock()
    private let recorded = ActivityRecorded()

    private func makeLog() -> PracticeLog {
        let clock = clock
        let recorded = recorded
        return PracticeLog(clock: { clock.instant }, now: { clock.date }, write: { recorded.writer.practice($0) })
    }

    @Test func aLoopSessionIsPractice() throws {
        let log = makeLog()
        log.open("rec-1", speedPercent: 100, pitchCents: 0)
        clock.advance(1_000)
        let startedAt = clock.timestamp
        log.playing(true)
        log.usedLoop("loop-1")
        clock.advance(8_000)
        log.usedLoop("loop-2")
        log.usedLoop("loop-1")
        clock.advance(4_000)
        log.playing(false)
        #expect(log.close() == .practice)
        let session = try #require(recorded.sessions.only)
        #expect(session.recordingID == "rec-1")
        #expect(session.startedAt == startedAt)
        #expect(session.durationMs == 12_000)
        #expect(session.loopIDs == ["loop-1", "loop-2"])
        #expect(session.speedPercent == 100)
        #expect(session.pitchCents == 0)
        #expect(session.createdAt == clock.timestamp)
    }

    /// Plays a looped visit, setting each of `played` in turn for 5 seconds, after setting each
    /// of `paused` before any audio plays, and returns the session written.
    private func session(
        paused: [@MainActor (PracticeLog) -> Void], played: [@MainActor (PracticeLog) -> Void]
    ) throws -> PracticeSession {
        let log = makeLog()
        log.open("rec-1", speedPercent: 100, pitchCents: 0, isolate: nil)
        log.usedLoop("loop-1")
        for setting in paused { setting(log) }
        log.playing(true)
        clock.advance(10_000)
        for setting in played {
            setting(log)
            clock.advance(5_000)
        }
        #expect(log.close() == .practice)
        return try #require(recorded.sessions.only)
    }

    @Test(arguments: [
        ([Int](), [Int](), 100), ([], [75], 75), ([], [75, 90], 90), ([], [75, 100], 75), ([75, 100], [], 100),
    ])
    func aSessionKeepsTheLastSpeedPlayedAwayFromNormal(paused: [Int], played: [Int], expected: Int) throws {
        let set = { (speed: Int) -> @MainActor (PracticeLog) -> Void in { $0.setSpeed(speed) } }
        #expect(try session(paused: paused.map(set), played: played.map(set)).speedPercent == expected)
    }

    @Test(arguments: [
        ([Int](), [Int](), 0), ([], [-100], -100), ([], [-100, 200], 200), ([], [-100, 0], -100), ([-100, 0], [], 0),
    ])
    func aSessionKeepsTheLastPitchPlayedAwayFromNormal(paused: [Int], played: [Int], expected: Int) throws {
        let set = { (cents: Int) -> @MainActor (PracticeLog) -> Void in { $0.setPitch(cents) } }
        #expect(try session(paused: paused.map(set), played: played.map(set)).pitchCents == expected)
    }

    @Test(arguments: [
        ([Vocabulary.IsolateEffect?](), [Vocabulary.IsolateEffect?](), String?.none), ([], [.solo], "solo"),
        ([], [.solo, .mute], "mute"), ([], [.solo, nil], "solo"), ([.mute, nil], [], nil),
    ])
    func aSessionKeepsTheLastIsolateEffectPlayed(
        paused: [Vocabulary.IsolateEffect?], played: [Vocabulary.IsolateEffect?], expected: String?
    ) throws {
        let set = { (effect: Vocabulary.IsolateEffect?) -> @MainActor (PracticeLog) -> Void in
            { $0.setIsolate(effect) }
        }
        #expect(try session(paused: paused.map(set), played: played.map(set)).isolate == expected)
    }

    @Test func aSettingChangedWhilePausedCountsOnlyOnceItPlays() {
        let log = makeLog()
        log.open("rec-1", speedPercent: 100, pitchCents: 0)
        log.setSpeed(50)
        clock.advance(60_000)
        log.setSpeed(100)
        log.playing(true)
        clock.advance(30_000)
        #expect(log.close() == .play)
        #expect(recorded.sessions.isEmpty)
    }

    @Test func anIsolatedSessionIsPractice() throws {
        let log = makeLog()
        var ended: [EndedVisit] = []
        log.onEnd = { ended.append($0) }
        log.open("rec-1", speedPercent: 100, pitchCents: 0, isolate: nil)
        log.setIsolate(.mute)
        log.playing(true)
        clock.advance(15_000)
        #expect(log.close() == .practice)
        let session = try #require(recorded.sessions.only)
        #expect(session.durationMs == 15_000)
        #expect(ended.map(\.usedIsolate) == [true])
        #expect(ended.map(\.usedSpeed) == [false])
    }

    @Test func anIsolateSetAndPutBackWhilePausedIsNoPractice() {
        let log = makeLog()
        log.open("rec-1", speedPercent: 100, pitchCents: 0, isolate: nil)
        log.setIsolate(.mute)
        log.setIsolate(nil)
        log.playing(true)
        clock.advance(30_000)
        #expect(log.close() == .play)
        #expect(recorded.sessions.isEmpty)
    }

    @Test func defaultSettingsFallBackToAPlay() {
        let log = makeLog()
        log.open("rec-1", speedPercent: 100, pitchCents: 0)
        log.playing(true)
        clock.advance(40_000)
        #expect(log.close() == .play)
        #expect(recorded.sessions.isEmpty)
    }

    @Test func practiceUnderTenSecondsWritesNothing() {
        let log = makeLog()
        log.open("rec-1", speedPercent: 80, pitchCents: 0)
        log.playing(true)
        clock.advance(9_000)
        #expect(log.close() == nil)
        #expect(recorded.sessions.isEmpty)
    }

    @Test func closingResetsForTheNextVisit() {
        let log = makeLog()
        log.open("rec-1", speedPercent: 100, pitchCents: 0)
        log.playing(true)
        log.usedLoop("loop-1")
        clock.advance(12_000)
        log.close()
        log.open("rec-1", speedPercent: 100, pitchCents: 0)
        log.playing(true)
        clock.advance(12_000)
        #expect(log.close() == .play)
        #expect(recorded.sessions.count == 1)
    }
}

private func loop(_ id: String) -> RecordingLoop {
    RecordingLoop(
        id: id, createdAt: noon, updatedAt: noon, recordingID: "r1", label: nil, startMs: 1_000, endMs: 5_000,
        color: 0)
}

/// The recording screen's visits, as the player's activity sees them.
@MainActor
@Suite struct RecordingScreenPracticeTests {
    private let noLoopWrites = LoopWriter(
        add: { _, _ in throw CancellationError() }, update: { _, _, _ in }, remove: { _ in })

    @Test func openingTheScreenEndsTheDockPlayAndAnOrdinaryVisitIsAScreenPlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(origin: .row)
        fixture.clock.advance(15_000)
        fixture.player.screenOpened("r1")
        #expect(fixture.recorded.plays.map(\.context) == ["row"])
        #expect(fixture.recorded.plays.map(\.listenedMs) == [15_000])
        fixture.clock.advance(12_000)
        fixture.player.screenClosed()
        #expect(fixture.recorded.plays.map(\.context) == ["row", "recording_screen"])
        #expect(fixture.recorded.plays.last?.listenedMs == 12_000)
        #expect(fixture.recorded.sessions.isEmpty)
    }

    @Test func aSlowedDownVisitIsPracticeAndNotAlsoAPlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        fixture.player.screenOpened("r1")
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.clock.advance(20_000)
        fixture.player.screenClosed()
        #expect(fixture.recorded.plays.isEmpty)
        let session = try #require(fixture.recorded.sessions.only)
        #expect(session.recordingID == "r1")
        #expect(session.speedPercent == 80)
        #expect(session.durationMs == 20_000)
    }

    @Test func onlyTheLatestScreenToOpenClosesTheVisit() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        let first = UUID()
        let second = UUID()
        fixture.player.screenOpened("r1", by: first)
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.clock.advance(5_000)
        // A second window shows the same recording, then the first window's screen goes.
        fixture.player.screenOpened("r1", by: second)
        fixture.player.screenClosed(by: first)
        fixture.clock.advance(15_000)
        #expect(fixture.recorded.sessions.isEmpty)

        fixture.player.screenClosed(by: second)
        let session = try #require(fixture.recorded.sessions.only)
        #expect(session.durationMs == 20_000)
    }

    @Test func anotherRecordingPlayingWhileTheScreenShowsCountsTowardNoVisit() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording("r1", onPage: true)
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.player.screenOpened("r2")
        // A pause and resume from the lock screen, while r1 is still the one loaded.
        try await fixture.pause()
        try await fixture.resume()
        fixture.clock.advance(20_000)
        fixture.player.screenClosed()
        #expect(fixture.recorded.sessions.isEmpty)
        #expect(fixture.recorded.plays.isEmpty)
    }

    @Test func aLoopPlayedOnTheScreenIsPractice() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.player.screenOpened("r1")
        fixture.player.loopsChanged(id: "r1", to: [loop("loop1")])
        fixture.player.loops.select("loop1")
        try await fixture.fed { $0.loopID == "loop1" }
        fixture.clock.advance(12_000)
        fixture.player.screenClosed()
        #expect(fixture.recorded.plays.isEmpty)
        #expect(fixture.recorded.sessions.only?.loopIDs == ["loop1"])
    }

    @Test func playingOnInTheDockAfterTheScreenIsAFreshPlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        fixture.player.screenOpened("r1")
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.clock.advance(20_000)
        fixture.player.screenClosed()
        fixture.clock.advance(11_000)
        fixture.player.close()
        #expect(fixture.recorded.sessions.map(\.durationMs) == [20_000])
        #expect(fixture.recorded.plays.map(\.context) == ["dock"])
        #expect(fixture.recorded.plays.map(\.listenedMs) == [11_000])
    }

    @Test func trimTimeYieldsNoPlay() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.player.screenOpened("r1")
        // The trim screen plays at normal speed and pitch, with nothing isolated, while it shows.
        fixture.player.hold("r1", .normal)
        try await fixture.fed { $0.trimming && $0.playing }
        fixture.clock.advance(30_000)
        fixture.player.screenClosed()
        #expect(fixture.recorded.sessions.isEmpty)
        #expect(fixture.recorded.plays.isEmpty)
        // Playing on in the dock afterward is a play of its own.
        fixture.player.hold("r1", nil)
        fixture.clock.advance(11_000)
        fixture.player.close()
        #expect(fixture.recorded.plays.map(\.context) == ["dock"])
        #expect(fixture.recorded.plays.map(\.listenedMs) == [11_000])
    }

    @Test func leavingTheForegroundPausedOnTheScreenWritesThePracticeSoFar() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        fixture.player.screenOpened("r1")
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.clock.advance(20_000)
        try await fixture.pause()
        fixture.player.leftForeground()
        #expect(fixture.recorded.sessions.map(\.durationMs) == [20_000])
        // The screen still open starts a visit of its own.
        try await fixture.resume()
        fixture.clock.advance(15_000)
        fixture.player.screenClosed()
        #expect(fixture.recorded.sessions.map(\.durationMs) == [20_000, 15_000])
        #expect(fixture.recorded.plays.isEmpty)
    }

    @Test func leavingTheForegroundPlayingOnTheScreenKeepsOneVisit() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        fixture.player.screenOpened("r1")
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.clock.advance(20_000)
        fixture.player.leftForeground()
        #expect(fixture.recorded.sessions.isEmpty)
        fixture.clock.advance(15_000)
        fixture.player.screenClosed()
        #expect(fixture.recorded.sessions.map(\.durationMs) == [35_000])
        #expect(fixture.recorded.plays.isEmpty)
    }

    @Test func closingThePlayerOnTheScreenDecidesTheVisitOnce() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        fixture.player.screenOpened("r1")
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.clock.advance(20_000)
        fixture.player.close()
        fixture.player.screenClosed()
        #expect(fixture.recorded.sessions.map(\.durationMs) == [20_000])
        #expect(fixture.recorded.plays.isEmpty)
    }

    @Test func aQueueLoadingAnotherRecordingEndsTheVisitAndOpensNoNewOne() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording("r1", onPage: true)
        let first = PracticeModel(
            player: fixture.player, recording: loggedRecording("r1"), file: nil, writer: noLoopWrites)
        first.openVisit()
        first.showPanel()
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.clock.advance(12_000)
        // A playlist moves on while the screen shows; the screen's view, keyed by recording,
        // is made again for the new one, which the playlist plays as recorded.
        fixture.player.playQueued(
            .recording(loggedRecording("r2"), tuneTitle: nil), nowPlaying: NowPlaying(title: "r2", tuneTitle: nil),
            trigger: .autoAdvance)
        #expect(fixture.recorded.sessions.map(\.recordingID) == ["r1"])
        #expect(fixture.recorded.sessions.map(\.durationMs) == [12_000])
        first.leave()
        let second = PracticeModel(
            player: fixture.player, recording: loggedRecording("r2"), file: nil, writer: noLoopWrites)
        second.openVisit()
        #expect(fixture.player.activity.screenRecordingID == nil)
    }

    @Test func showingTheScreenAgainCarriesOnItsVisit() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        let model = PracticeModel(player: fixture.player, recording: loggedRecording(), file: nil, writer: noLoopWrites)
        model.openVisit()
        model.showPanel()
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 }
        fixture.clock.advance(10_000)
        // As on coming back from the trim screen.
        model.leave()
        model.openVisit()
        model.showPanel()
        fixture.clock.advance(10_000)
        fixture.player.screenClosed()
        #expect(fixture.recorded.sessions.map(\.durationMs) == [20_000])
        #expect(fixture.recorded.sessions.map(\.speedPercent) == [80])
        #expect(fixture.recorded.plays.isEmpty)
    }
}

/// A recording screen visit reports once as it closes: as practice with the tools it used, or
/// as a play from the screen when it was not practice.
@MainActor
@Suite struct PracticeEndedTests {
    @Test func aPracticeVisitReportsTheToolsUsed() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        fixture.player.screenOpened("r1")
        fixture.player.loopsChanged(id: "r1", to: [loop("loop1")])
        fixture.player.loops.select("loop1")
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.loopID == "loop1" && $0.speedPercent == 80 && $0.playing }
        fixture.clock.advance(120_000)
        fixture.player.screenClosed()
        try await eventually { !fixture.sent("practice_ended").isEmpty }
        let report = try #require(fixture.sent("practice_ended").only)
        #expect(report["used_loops"] == .bool(true))
        #expect(report["used_speed"] == .bool(true))
        #expect(report["used_pitch"] == .bool(false))
        #expect(report["duration_bucket"] == .string("2-5m"))
        #expect(report["kind"] == .string("recorded"))
        #expect(report["recording_id"] == .string("r1"))
        #expect(fixture.sent("playback_ended").isEmpty)
    }

    @Test func usedIsolateIsTrueAfterPlayingOffTheDefault() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(onPage: true)
        fixture.player.screenOpened("r1")
        fixture.player.setIsolate(
            IsolateSetting(effect: .mute, panStart: -100, panEnd: 100, lowHz: 200, highHz: 4000))
        try await fixture.fed { $0.isolate == .mute && $0.playing }
        fixture.clock.advance(120_000)
        fixture.player.screenClosed()
        try await eventually { !fixture.sent("practice_ended").isEmpty }
        let report = try #require(fixture.sent("practice_ended").only)
        #expect(report["used_isolate"] == .bool(true))
        #expect(report["used_speed"] == .bool(false))
        #expect(report["used_loops"] == .bool(false))
        #expect(fixture.sent("playback_ended").isEmpty)
    }

    @Test func aVisitThatWasNotPracticeIsAPlayFromTheScreen() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording()
        fixture.player.screenOpened("r1")
        fixture.clock.advance(12_000)
        fixture.player.screenClosed()
        try await eventually { !fixture.sent("playback_ended").isEmpty }
        let report = try #require(fixture.sent("playback_ended").only)
        #expect(report["source"] == .string("recording"))
        #expect(report["ended_by"] == .string("closed"))
        #expect(fixture.sent("practice_ended").isEmpty)
    }

    @Test func aRecordingFiledDuringThePracticeReportsItsNewTune() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(tuneID: nil, onPage: true)
        fixture.player.screenOpened("r1")
        fixture.player.setSpeed(80)
        try await fixture.fed { $0.speedPercent == 80 && $0.playing }
        fixture.clock.advance(60_000)
        fixture.recorded.tunes["r1"] = "t9"
        fixture.player.screenClosed()
        try await eventually { !fixture.sent("practice_ended").isEmpty }
        #expect(fixture.sent("practice_ended").only?["tune_id"] == .string("t9"))
    }

    @Test func aRecordingFiledDuringTheVisitReportsItsPlayUnderItsNewTune() async throws {
        let fixture = ActivityFixture()
        try await fixture.playRecording(tuneID: nil)
        fixture.player.screenOpened("r1")
        fixture.clock.advance(12_000)
        fixture.recorded.tunes["r1"] = "t9"
        fixture.player.screenClosed()
        try await eventually { !fixture.sent("playback_ended").isEmpty }
        #expect(fixture.sent("playback_ended").only?["tune_id"] == .string("t9"))
    }
}
