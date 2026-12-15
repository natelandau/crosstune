import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneUI

private let audioURL = URL(filePath: "/tmp/r1-aaaaaaaa.m4a")

private func recording(
    id: String = "r1", trimStartMs: Int64 = 0, trimEndMs: Int64? = nil, sourceDurationMs: Int64? = 60_000
) -> Recording {
    Recording(
        id: id, tuneID: nil, source: "microphone", addedAt: noon, label: "Jam", state: "ready",
        sourceDurationMs: sourceDurationMs, trimStartMs: trimStartMs, trimEndMs: trimEndMs, speedPercent: 100,
        pitchCents: 0)
}

private func loop(_ id: String, _ startMs: Int64, _ endMs: Int64, label: String? = nil) -> RecordingLoop {
    RecordingLoop(
        id: id, createdAt: noon, updatedAt: noon, recordingID: "r1", label: label, startMs: startMs, endMs: endMs,
        color: 0)
}

/// A queue that drives the player and does nothing.
@MainActor
private final class IdleQueue: PlayerQueue {
    func playerTrackEnded(_ end: TrackEnd) {}
    func playerCouldNotPlay(wasPaused: Bool) {}
    func playerLeftQueue(_ reason: QueueEnd) {}
}

/// A clock a test moves by hand.
@MainActor
private final class Now {
    var instant = ContinuousClock.now
}

/// The recording's loops as the store would hold them: each write lands in `rows` and is fed
/// back to the player, as the live observation does.
@MainActor
private final class FakeLoops {
    let player: PlayerModel
    var rows: [String: RecordingLoop] = [:]
    private(set) var calls: [String] = []
    var refusal: (any Error)?
    private var nextID = 1

    init(player: PlayerModel) {
        self.player = player
    }

    func put(_ loops: [RecordingLoop]) {
        for row in loops { rows[row.id] = row }
        feed()
    }

    /// While set, writes land in `rows` but the player does not hear of them, as while the live
    /// observation has yet to deliver them.
    var paused = false

    func feed() {
        guard !paused else { return }
        player.loopsChanged(id: "r1", to: Array(rows.values))
    }

    func resume() {
        paused = false
        feed()
    }

    var writer: LoopWriter {
        LoopWriter(
            add: { [self] recordingID, span in
                if let refusal { throw refusal }
                calls.append("add(\(span.startMs)-\(span.endMs))")
                let row = loop("n\(nextID)", span.startMs, span.endMs)
                nextID += 1
                rows[row.id] = row
                feed()
                return row
            },
            update: { [self] id, span, label in
                if let refusal { throw refusal }
                guard var row = rows[id] else { return }
                if let span {
                    calls.append("update(\(id), \(span.startMs)-\(span.endMs))")
                    row.startMs = span.startMs
                    row.endMs = span.endMs
                }
                if case .value(let text) = label {
                    calls.append("label(\(id), \(text ?? "nil"))")
                    row.label = text
                }
                rows[id] = row
                feed()
            },
            remove: { [self] id in
                calls.append("remove(\(id))")
                rows[id]?.deletedAt = noon
                feed()
            })
    }
}

@MainActor
@Suite struct PracticeModelTests {
    private let audio = FakeAudio()
    private let sink = RecordingAnalyticsSink()
    private let player: PlayerModel
    private let store: FakeLoops
    private let spoken = Spoken()

    @MainActor
    private final class Spoken {
        var said: [String] = []
    }

    init() {
        player = PlayerModel(audio: audio, analytics: sink.client)
        audio.duration = 60
        store = FakeLoops(player: player)
    }

    private func load(_ row: Recording = recording(), sourceLocation: SourceLocation = #_sourceLocation) async throws {
        player.audioSource = { _ in
            RecordingAudioFile(url: audioURL, file: RecordingFile(id: "r1", localState: .downloaded))
        }
        player.play(.recording(row, tuneTitle: nil), page: UUID())
        try await eventually(sourceLocation: sourceLocation) { player.recordingAudio == .loaded }
    }

    /// Practice 300 points wide, which opens on 30 seconds: 10 points a second.
    private func practice(_ row: Recording = recording(), file: RecordingFile? = nil) -> PracticeModel {
        let model = PracticeModel(
            player: player, recording: row, file: file, writer: store.writer,
            announce: { [spoken] in spoken.said.append($0) })
        model.setWidth(300)
        return model
    }

    /// Seconds into the playback window of a loop from `startMs` to `endMs`, with no trim.
    private func window(_ startMs: Int64, _ endMs: Int64, trimStartMs: Int64 = 0) -> PlaybackWindow {
        PlaybackWindow(from: Double(startMs - trimStartMs) / 1000, to: Double(endMs - trimStartMs) / 1000)
    }

    /// Where `sourceMs` sits on the waveform now.
    private func x(_ model: PracticeModel, _ sourceMs: Int64, sourceLocation: SourceLocation = #_sourceLocation) throws
        -> Double
    {
        try #require(model.zoomedWaveformView, sourceLocation: sourceLocation).x(ofSourceMs: Double(sourceMs))
    }

    // MARK: Scrolling the audio

    @Test func aScrubHoldsPlaybackAndResumesFromTheNewSpot() async throws {
        try await load()
        let model = practice()
        audio.elapsed = 10
        #expect(audio.isPlaying)
        model.beginScrub()
        #expect(audio.isPlaying == false)
        model.scrub(dx: -50)
        #expect(model.scrubbingMs == 15_000)
        #expect(model.centerMs == 15_000)
        #expect(audio.elapsed == 10)
        model.endScrub(predictedDx: -50)
        #expect(model.scrubbingMs == nil)
        #expect(audio.elapsed == 15)
        #expect(audio.isPlaying)
    }

    @Test func aMomentumScrollPastEitherEndStopsThere() async throws {
        try await load()
        let model = practice()
        model.momentumScrollRun = .milliseconds(30)
        audio.elapsed = 50
        model.beginScrub()
        model.scrub(dx: -20)
        model.endScrub(predictedDx: -100_000)
        try await eventually { model.scrubbingMs == nil }
        #expect(audio.elapsed == 60)
        // A momentum scroll to the end ends playback there rather than starting over.
        #expect(audio.isPlaying == false)

        audio.play()
        model.beginScrub()
        model.scrub(dx: 20)
        model.endScrub(predictedDx: 100_000)
        try await eventually { model.scrubbingMs == nil }
        #expect(audio.elapsed == 0)
        #expect(audio.isPlaying)
    }

    @Test func aPinchDuringAScrubLeavesThePlayheadWhereItWas() async throws {
        try await load()
        let model = practice()
        audio.elapsed = 10
        model.beginScrub()
        model.scrub(dx: -50)
        model.pinch(2)
        model.endPinch()
        model.scrub(dx: -60)
        model.endScrub(predictedDx: -60)
        #expect(model.scrubbingMs == nil)
        #expect(audio.elapsed == 10)
        #expect(audio.isPlaying)
    }

    @Test func aTapSelectsTheLoopUnderItAndOutsideDeselects() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 12_000, 18_000, label: "B part")])
        audio.elapsed = 10
        let calls = audio.calls.count
        model.tap(atX: try x(model, 14_000))
        #expect(model.selectedID == "a")
        #expect(spoken.said == [PracticeText.loopSelected("B part")])
        #expect(audio.elapsed == 12)
        // A tap never holds or resumes playback.
        #expect(audio.calls[calls...].contains("pause") == false)
        #expect(audio.isPlaying)

        model.tap(atX: try x(model, 25_000))
        #expect(model.selectedID == nil)
        #expect(audio.isPlaying)
    }

    @Test func theSeamBelongsToTheLoopThatStartsThere() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 10_000), loop("b", 10_000, 15_000)])
        audio.elapsed = 0
        model.tap(atX: try x(model, 10_000))
        #expect(model.selectedID == "b")
    }

    @Test func aPlainTapOnTheSelectedLoopKeepsIt() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.tap(atX: try x(model, 6000))
        #expect(model.selectedID == "a")
        #expect(spoken.said.isEmpty)
    }

    // MARK: Zoom

    @Test func everyZoomKeepsThePlayheadAtTheCenter() async throws {
        try await load()
        let model = practice()
        audio.elapsed = 20
        #expect(model.scale == 10)
        model.zoom(by: 2)
        #expect(model.scale == 20)
        #expect(try x(model, 20_000) == 150)
        model.pinch(2)
        model.endPinch()
        #expect(model.scale == 40)
        #expect(try x(model, 20_000) == 150)

        // Turning the phone keeps the scale.
        model.setWidth(600)
        #expect(model.scale == 40)
    }

    @Test func fitMovesAnOutsidePlayheadToTheLoopStart() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 20_000, 30_000)])
        model.select("a")
        audio.elapsed = 5
        model.fit()
        #expect(audio.elapsed == 20)
        // Centered on the loop's start, the far end shows with its margin: 11 s each side.
        #expect(abs(try #require(model.scale) - 150.0 / 11) < 0.001)

        audio.elapsed = 25
        model.fit()
        #expect(audio.elapsed == 25)
        #expect(model.scale == 25)

        model.select(nil)
        model.fit()
        #expect(model.scale == 5)
    }

    @Test func theViewOpensOnTheSelectedLoop() async throws {
        try await load()
        store.put([loop("a", 20_000, 30_000)])
        player.loops.select("a")
        let model = practice()
        #expect(abs(try #require(model.scale) - 150.0 / 11) < 0.001)
    }

    /// A row the trim pipeline has not reached knows only its playback file's length, which
    /// covers the source from `playbackStartMs`.
    @Test func aRecordingTheTrimPipelineHasNotReachedTakesItsPlaybackLength() {
        var row = recording(sourceDurationMs: nil)
        row.durationMs = 184_000
        let model = practice(row)
        #expect(model.lengthMs == 184_000)
        #expect(model.zoomedWaveformView != nil)

        row.trimStartMs = 4_000
        model.follow(row, file: nil)
        #expect(model.lengthMs == 180_000)

        row.playbackStartMs = 4_000
        model.follow(row, file: nil)
        #expect(model.lengthMs == 184_000)
    }

    @Test func aRecordingStillCapturingHasNoViewUntilItsLengthIsKnown() {
        let capturing = RecordingFile(id: "r1", localState: .capturing)
        let model = practice(recording(sourceDurationMs: nil), file: capturing)
        #expect(model.lengthMs == 0)
        #expect(model.zoomedWaveformView == nil)
        #expect(model.newLoopState == .noRoom)

        model.follow(recording(sourceDurationMs: 30_000), file: RecordingFile(id: "r1", localState: .downloaded))
        #expect(model.zoomedWaveformView != nil)
    }

    // MARK: Selection and repeat

    @Test func selectingALoopRepeatsItAndMovesAnOutsidePlayheadToItsStart() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000), loop("b", 20_000, 25_000)])
        model.select("a")
        #expect(audio.isRepeating && model.isRepeating)
        #expect(audio.loop == window(5000, 15_000))

        audio.elapsed = 13
        model.select("b")
        #expect(audio.loop == window(20_000, 25_000))
        #expect(audio.elapsed == 20)
        #expect(model.isRepeating)
    }

    @Test func aSyncedSpanChangeAndATrimMoveTheRepeatingLoop() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000, label: "B part")])
        model.select("a")
        store.put([loop("a", 6000, 14_000, label: "B part")])
        #expect(audio.loop == window(6000, 14_000))
        #expect(player.loops.selectedName == "B part")

        player.recordingChanged(
            id: "r1", to: recording(trimStartMs: 2000),
            audioFile: RecordingAudioFile(
                url: audioURL, file: RecordingFile(id: "r1", localState: .downloaded)), tuneTitle: nil)
        #expect(audio.loop == window(6000, 14_000, trimStartMs: 2000))
    }

    @Test func aTombstonedLoopTurnsRepeatOffAndClearsTheSelection() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        store.rows["a"]?.deletedAt = noon
        store.feed()
        #expect(model.selectedID == nil)
        #expect(model.isRepeating == false)
        #expect(audio.isRepeating == false)
        #expect(audio.loop == nil)
        #expect(audio.isPlaying)
    }

    @Test func aLoopSelectedBeforeItsRowArrivesIsSelectedOnceItDoes() async throws {
        try await load()
        let model = practice()
        model.select("late")
        #expect(model.selectedID == nil)
        store.put([loop("late", 5000, 15_000)])
        #expect(model.selectedID == "late")
        #expect(audio.loop == window(5000, 15_000))
    }

    @Test func theSelectionOutlivesTheScreenWhileTheRecordingStaysLoaded() async throws {
        try await load()
        store.put([loop("a", 5000, 15_000)])
        practice().select("a")
        #expect(practice().selectedID == "a")
        #expect(practice().isRepeating)

        player.close()
        #expect(player.loops.selectedID == nil)
        #expect(player.loops.isRepeating == false)
    }

    @Test func aFailedRecordingDeleteKeepsRepeatOn() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        await player.deleteLoadedRecording { throw CommandError.recordingNotFound }
        try await eventually { player.recordingAudio == .loaded }
        #expect(model.isRepeating)
        #expect(audio.isRepeating)
        #expect(audio.loop == window(5000, 15_000))
    }

    // MARK: Loop marks and the Repeating line

    @Test func tappingAMarkRepeatsItsLoop() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000, label: "B part"), loop("b", 20_000, 25_000)])
        model.toggleRepeat(loopID: "a")
        #expect(model.selectedID == "a")
        #expect(audio.isRepeating && model.isRepeating)
        #expect(audio.loop == window(5000, 15_000))
        #expect(model.repeatingLineLoop?.id == "a")

        model.toggleRepeat(loopID: "b")
        #expect(model.selectedID == "b")
        #expect(audio.loop == window(20_000, 25_000))
    }

    @Test func theRepeatingLineIsHiddenWhileAListPlaysTheRecording() async throws {
        try await load()
        let model = practice()
        let queue = IdleQueue()
        store.put([loop("a", 5000, 15_000, label: "B part")])
        model.toggleRepeat(loopID: "a")
        #expect(model.repeatingLineLoop?.id == "a")
        player.queue = queue
        #expect(model.repeatingLineLoop == nil)
        player.queue = nil
        #expect(model.repeatingLineLoop?.id == "a")
    }

    @Test func tappingTheRepeatingMarkStopsIt() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000, label: "B part")])
        model.toggleRepeat(loopID: "a")
        model.toggleRepeat(loopID: "a")
        #expect(spoken.said == [PracticeText.loopSelected("B part"), PracticeText.stoppedRepeating("B part")])
        #expect(model.selectedID == nil)
        #expect(model.isRepeating == false)
        #expect(audio.isRepeating == false)
        #expect(model.repeatingLineLoop == nil)
    }

    @Test func closePlaysTheWholeRecording() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000, label: "B part")])
        model.toggleRepeat(loopID: "a")
        model.stopRepeating()
        #expect(spoken.said.last == PracticeText.stoppedRepeating("B part"))
        #expect(model.selectedID == nil)
        #expect(audio.isRepeating == false)
        #expect(audio.loop == nil)
        #expect(audio.isPlaying)
        #expect(model.repeatingLineLoop == nil)
    }

    /// Marks sit on the trimmed timeline the scrubber shows, named as the loops are named.
    @Test func marksSitOnTheTrimmedTimeline() async throws {
        try await load(recording(trimStartMs: 2000))
        let model = practice(recording(trimStartMs: 2000))
        store.put([loop("a", 5000, 15_000, label: "B part"), loop("b", 20_000, 25_000)])
        #expect(
            model.markedLoops == [
                LoopMarksView.Loop(id: "a", startMs: 3000, endMs: 13_000, color: 0, name: "B part"),
                LoopMarksView.Loop(id: "b", startMs: 18_000, endMs: 23_000, color: 0, name: "Loop 0:18"),
            ])
    }

    // MARK: Loop commands

    @Test func newLoopPadsFourSecondsAroundThePlayheadWithinTheTrim() async throws {
        try await load()
        let model = practice()
        audio.elapsed = 20
        model.newLoop()
        await model.settle()
        audio.elapsed = 59.8
        model.newLoop()
        await model.settle()
        #expect(store.calls == ["add(16000-24000)", "add(55800-60000)"])
        #expect(model.selectedID == "n2")
        #expect(model.isRepeating)
        #expect(spoken.said == [PracticeText.loopCreated, PracticeText.loopCreated])
    }

    @Test func aNewLoopOpensFromThePlayheadUntilTheSelectionMovesOn() async throws {
        try await load()
        let model = practice()
        audio.elapsed = 20
        model.newLoop()
        await model.settle()
        #expect(model.insertedID == "n1")
        model.select("n1")
        #expect(model.insertedID == "n1")
        model.select(nil)
        #expect(model.insertedID == nil)
    }

    @Test func newLoopIsDisabledWithEachReason() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 0, 10_000, label: "B part"), loop("b", 10_499, 20_000)])
        audio.elapsed = 5
        #expect(model.newLoopState == .inside(id: "a"))
        #expect(model.newLoopReason == "The playhead is in B part.")

        audio.elapsed = 10.2
        #expect(model.newLoopState == .noRoom)
        #expect(model.newLoopReason == PracticeText.noRoom)

        store.put([loop("b", 10_500, 20_000)])
        #expect(model.newLoopState == .span(LoopSpan(startMs: 10_000, endMs: 10_500)))
        #expect(model.newLoopReason == nil)

        store.put((0..<100).map { loop("l\($0)", 20_000 + Int64($0) * 500, 20_500 + Int64($0) * 500) })
        #expect(model.newLoopState == .atCap)
        #expect(model.newLoopReason == PracticeText.loopLimit)
    }

    @Test func aRefusedNewLoopWritesNothingAndSaysWhy() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 0, 10_000, label: "B part")])
        audio.elapsed = 5
        model.newLoop()
        await model.settle()
        #expect(store.calls.isEmpty)
        #expect(spoken.said == ["The playhead is in B part."])
    }

    @Test(arguments: [
        (CommandError.noRoom, PracticeText.noRoom), (CommandError.loopLimit, PracticeText.loopLimit),
    ])
    func aNewLoopTheWriterRefusesSaysWhyInItsOwnWords(_ refusal: CommandError, _ text: String) async throws {
        try await load()
        let model = practice()
        store.refusal = refusal
        audio.elapsed = 20
        model.newLoop()
        await model.settle()
        #expect(model.failure == text)
    }

    @Test func aRecordingShorterThanTheShortestLoopHasNoRoom() async throws {
        audio.duration = 0.4
        try await load(recording(sourceDurationMs: 400))
        let model = practice(recording(sourceDurationMs: 400))
        #expect(model.newLoopState == .noRoom)
        model.newLoop()
        await model.settle()
        #expect(store.calls.isEmpty)
    }

    /// Previous and Next walk the loops in timeline order and No loop, each loop's start coming
    /// under the playhead and VoiceOver hearing where the step landed.
    @Test func theSwitcherStepsThroughEveryLoopAndNoLoop() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 10_000), loop("b", 20_000, 25_000, label: "B part")])
        audio.elapsed = 30
        model.step(.next)
        #expect(model.selectedID == "a")
        #expect(audio.elapsed == 5)
        model.step(.next)
        #expect(model.selectedID == "b")
        #expect(audio.elapsed == 20)
        model.step(.next)
        #expect(model.selectedID == nil)
        #expect(audio.isRepeating == false)
        model.step(.previous)
        #expect(model.selectedID == "b")
        #expect(
            spoken.said == [
                PracticeText.loopSelected(PracticeText.loopName("0:05")), PracticeText.loopSelected("B part"),
                PracticeText.noLoop, PracticeText.loopSelected("B part"),
            ])
    }

    /// With no loops the switcher says so; with loops and none chosen it reads No loop.
    @Test func theSwitcherNamesTheSelectedLoopOrNoLoopOrNoLoopsYet() async throws {
        try await load()
        let model = practice()
        #expect(model.switcherLabel == PracticeText.noLoopsYet)
        store.put([loop("a", 5000, 10_000, label: "B part"), loop("b", 20_000, 25_000)])
        #expect(model.switcherLabel == PracticeText.noLoop)
        model.select("a")
        #expect(model.switcherLabel == "B part")
        model.select("b")
        #expect(model.switcherLabel == PracticeText.loopName("0:20"))
    }

    /// With no loops the arrows are left out; with loops they show, and go off with no audio.
    @Test func theSwitchersArrowsShowOnlyWithLoopsAndGoOffWithNoAudio() async throws {
        try await load()
        let model = practice()
        #expect(model.hasLoops == false)
        #expect(model.canStepLoops == false)
        store.put([loop("a", 5000, 10_000)])
        #expect(model.hasLoops)
        #expect(model.canStepLoops)
        audio.hasFailed = true
        #expect(model.hasLoops)
        #expect(model.canStepLoops == false)
    }

    // MARK: Loop editing

    /// New Loop is off inside the selected loop and where no loop fits. Its reason is only its
    /// VoiceOver hint and its Mac tooltip, never a line on the page, so the page keeps its
    /// height as the playhead moves.
    @Test func newLoopGivesItsReasonAsAHintAndATooltip() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 0, 10_000, label: "B part"), loop("b", 10_499, 20_000)])
        model.select("a")
        audio.elapsed = 5
        #expect(model.newLoopButton == NewLoopButtonState(canPress: false, reason: PracticeText.insideLoop("B part")))
        #expect(model.newLoopButton.tooltip == PracticeText.insideLoop("B part"))

        audio.elapsed = 10.2
        #expect(model.newLoopButton == NewLoopButtonState(canPress: false, reason: PracticeText.noRoom))
        #expect(model.newLoopButton.tooltip == PracticeText.noRoom)

        audio.elapsed = 30
        #expect(model.newLoopButton == NewLoopButtonState(canPress: true, reason: nil))
        #expect(model.newLoopButton.tooltip == PracticeText.newLoop)

        store.put((0..<100).map { loop("l\($0)", 20_000 + Int64($0) * 300, 20_200 + Int64($0) * 300) })
        audio.elapsed = 55
        #expect(model.newLoopButton == NewLoopButtonState(canPress: false, reason: PracticeText.loopLimit))

        // With no audio the player's own status says why.
        audio.hasFailed = true
        #expect(model.newLoopButton == NewLoopButtonState(canPress: false, reason: nil))
    }

    /// Inside a loop that is not selected, New Loop selects that loop and makes none. Inside
    /// the selected loop it is then off.
    @Test func newLoopInsideAnUnselectedLoopSelectsIt() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 0, 10_000, label: "B part")])
        audio.elapsed = 5
        #expect(model.newLoopButton == NewLoopButtonState(canPress: true, reason: nil))
        model.pressNewLoop()
        await model.settle()
        #expect(model.selectedID == "a")
        #expect(store.calls.isEmpty)
        #expect(model.newLoopButton == NewLoopButtonState(canPress: false, reason: PracticeText.insideLoop("B part")))
    }

    /// Leaving loop mode in the middle of a handle move ends it, and Loops is no longer open. A
    /// drag's loop goes back unwritten, and a late end of the gesture writes nothing. Arrow-key
    /// steps are written where they left the loop, as if the key were let go.
    @Test(arguments: [false, true])
    func leavingLoopModeDuringAHandleDragEndsTheDrag(byKeyStep: Bool) async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.toggleLoopEditing()
        model.select("a")
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 12_000), byKeyStep: byKeyStep)
        model.leaveLoopEditing()
        #expect(model.isEditingLoops == false)
        #expect(model.handleDrag == nil)
        if byKeyStep {
            await model.settle()
            #expect(store.calls == ["update(a, 5000-12000)"])
            #expect(model.shownSpan("a") == LoopSpan(startMs: 5000, endMs: 12_000))
            return
        }
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5000, endMs: 15_000))
        // The gesture runs on through loop mode's exit.
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 11_000))
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5000, endMs: 15_000))
        model.commitHandles(LoopSpan(startMs: 5000, endMs: 11_000))
        await model.settle()
        #expect(store.calls.isEmpty)
    }

    /// The player going unavailable closes the open panel and loop editing, back to Listen.
    @Test func goingUnavailableClosesThePanelAndLoopEditing() async throws {
        try await load()
        let model = practice()
        model.openTool = .speed
        model.toggleLoopEditing()
        model.becameUnavailable()
        #expect(model.openTool == nil)
        #expect(model.isEditingLoops == false)
    }

    /// Done, or a second press of Loops, goes back to Listen with the selection kept, so the loop
    /// repeats on; an open name field saves what it holds.
    @Test func leavingLoopEditingKeepsTheLoopRepeating() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 10_000)])
        model.toggleLoopEditing()
        #expect(model.isEditingLoops)
        model.select("a")
        model.beginRename("a")
        model.renameTyped("B part")
        model.leaveLoopEditing()
        await model.settle()
        #expect(model.isEditingLoops == false)
        #expect(model.renaming == nil)
        #expect(store.calls == ["label(a, B part)"])
        #expect(model.selectedID == "a")
        #expect(audio.isRepeating)

        model.toggleLoopEditing()
        model.toggleLoopEditing()
        #expect(model.isEditingLoops == false)
        #expect(audio.isRepeating)
    }

    /// A loop's menu deletes that loop, whichever is selected, and renames it after saving the
    /// field already open.
    @Test func aLoopsMenuDeletesOrRenamesThatLoop() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 10_000), loop("b", 20_000, 25_000)])
        model.select("a")
        model.deleteLoop("b")
        await model.settle()
        #expect(store.calls == ["remove(b)"])
        #expect(model.selectedID == "a")

        let sleep = ManualSleep()
        model.sleep = sleep.sleep
        model.beginRename("a")
        model.renameTyped("A part")
        model.renameFromMenu("a")
        // The open field saves at once; the menu's field opens once the menu's dismissal is over.
        await model.settle()
        #expect(store.calls.last == "label(a, A part)")
        try await eventually { sleep.pending == [PracticeModel.menuDismissDelay] }
        #expect(model.renaming == nil)
        sleep.wake()
        try await eventually { model.renaming == "a" }
        model.cancelRename()

        model.deleteLoop("a")
        await model.settle()
        #expect(model.renaming == nil)
        #expect(model.selectedID == nil)
    }

    /// A menu's Rename still waiting is dropped when loop editing closes or another name field
    /// opens first.
    @Test(arguments: [true, false])
    func aWaitingMenuRenameIsDropped(byLeaving: Bool) async throws {
        try await load()
        let model = practice()
        let sleep = ManualSleep()
        model.sleep = sleep.sleep
        store.put([loop("a", 5000, 10_000), loop("b", 20_000, 25_000)])
        model.isEditingLoops = true
        model.renameFromMenu("a")
        try await eventually { sleep.pending.count == 1 }
        if byLeaving {
            model.leaveLoopEditing()
        } else {
            model.beginRename("b")
        }
        try await eventually { sleep.cancelled == 1 }
        #expect(model.renaming == (byLeaving ? nil : "b"))
    }

    /// While a loop is selected the others fade, but for one being renamed; with none selected
    /// none does.
    @Test func otherLoopsFadeWhileOneIsSelected() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 10_000), loop("b", 20_000, 25_000)])
        #expect(model.fades("a") == false)
        #expect(model.fades("b") == false)
        model.select("a")
        #expect(model.fades("a") == false)
        #expect(model.fades("b"))
        model.beginRename("b")
        #expect(model.fades("b") == false)
    }

    @Test func deleteRemovesTheSelectedLoopAtOnceAndPlaysOn() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        #expect(model.deleteSelected() == false)
        model.select("a")
        #expect(model.deleteSelected())
        await model.settle()
        #expect(store.calls == ["remove(a)"])
        #expect(model.selectedID == nil)
        #expect(audio.isRepeating == false)
        #expect(audio.isPlaying)
    }

    @Test func bracketsMoveTheSelectedLoopsEdgesUpToItsNeighbors() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 9000), loop("b", 12_000, 15_000)])
        model.select("a")
        audio.elapsed = 6
        model.setEdge(.start)
        await model.settle()
        #expect(store.calls == ["update(a, 6000-9000)"])

        audio.elapsed = 13
        model.setEdge(.end)
        await model.settle()
        #expect(store.calls.last == "update(a, 6000-12000)")

        model.select(nil)
        model.setEdge(.start)
        await model.settle()
        #expect(store.calls.count == 2)
    }

    // MARK: Shortcuts open loop editing

    /// In Listen each loop or zoom shortcut opens loop editing first, then acts.
    @Test(arguments: PracticeModel.LoopShortcut.allCases)
    func aLoopShortcutInListenOpensLoopEditingThenActs(shortcut: PracticeModel.LoopShortcut) async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 9000)])
        model.select("a")
        audio.elapsed = shortcut == .newLoop ? 30 : 6
        let scaleBefore = try #require(model.scale)
        #expect(model.isEditingLoops == false)
        #expect(model.perform(shortcut))
        await model.settle()
        #expect(model.isEditingLoops)
        switch shortcut {
        case .newLoop: #expect(store.calls.count == 1 && store.calls[0].hasPrefix("add("))
        case .setStart: #expect(store.calls == ["update(a, 6000-9000)"])
        case .setEnd: #expect(store.calls == ["update(a, 5000-6000)"])
        case .delete: #expect(store.calls == ["remove(a)"])
        case .rename: #expect(model.renaming == "a")
        case .zoomIn: #expect(try #require(model.scale) > scaleBefore)
        case .zoomOut: #expect(try #require(model.scale) < scaleBefore)
        case .fit: #expect(model.scale != nil)
        }
    }

    /// A shortcut with nothing to act on leaves Listen as it is.
    @Test(arguments: [
        PracticeModel.LoopShortcut.setStart, .setEnd, .delete, .rename,
    ])
    func aShortcutWithNoSelectedLoopStaysInListen(shortcut: PracticeModel.LoopShortcut) async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 9000)])
        #expect(model.perform(shortcut) == false)
        #expect(model.isEditingLoops == false)
    }

    /// Inside loop editing a shortcut only acts.
    @Test func aShortcutInLoopEditingActsWithoutLeaving() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 9000)])
        model.select("a")
        model.isEditingLoops = true
        #expect(model.perform(.rename))
        #expect(model.isEditingLoops)
        #expect(model.renaming == "a")
        #expect(model.perform(.rename) == false)
    }

    // MARK: Escape in order

    /// Escape undoes one layer at a time: a rename, loop editing (the selection stays), a repeating
    /// loop, then the screen.
    @Test func escapeUndoesOneLayerAtATimeThenCloses() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.isEditingLoops = true
        model.beginRename("a")
        var closed = 0
        model.escape { closed += 1 }
        #expect(model.renaming == nil)
        #expect(model.isEditingLoops)
        #expect(audio.isRepeating)
        model.escape { closed += 1 }
        #expect(model.isEditingLoops == false)
        #expect(model.selectedID == "a")
        #expect(audio.isRepeating)
        model.escape { closed += 1 }
        #expect(model.selectedID == nil)
        #expect(audio.isRepeating == false)
        #expect(closed == 0)
        model.escape { closed += 1 }
        #expect(closed == 1)
        await model.settle()
        #expect(store.calls.isEmpty)
    }

    /// Escape closes an open tool popover and nothing else; a rename open beside it goes first.
    @Test func escapeWithAToolPopoverOpenClosesOnlyThePopover() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.isEditingLoops = true
        model.openTool = .speed
        #expect(model.escape())
        #expect(model.openTool == nil)
        #expect(model.isEditingLoops)
        #expect(audio.isRepeating)

        model.openTool = .speed
        model.beginRename("a")
        #expect(model.escape())
        #expect(model.renaming == nil)
        #expect(model.openTool == .speed)
    }

    /// Escape in a name field inside loop editing, with a loop repeating, cancels only the rename.
    @Test func escapeWithARenameOpenWhileALoopRepeatsCancelsOnlyTheRename() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.isEditingLoops = true
        model.beginRename("a")
        model.renameTyped("Typed")
        var closed = 0
        model.escape { closed += 1 }
        #expect(model.renaming == nil)
        #expect(model.isEditingLoops)
        #expect(model.selectedID == "a")
        #expect(audio.isRepeating)
        #expect(closed == 0)
        await model.settle()
        #expect(store.calls.isEmpty)
    }

    // MARK: A menu's Rename

    /// A second menu Rename replaces the first, so only the later loop's field opens.
    @Test func aSecondMenuRenameReplacesTheFirst() async throws {
        try await load()
        let model = practice()
        let sleep = ManualSleep()
        model.sleep = sleep.sleep
        store.put([loop("a", 5000, 10_000), loop("b", 20_000, 25_000)])
        model.renameFromMenu("a")
        try await eventually { sleep.pending.count == 1 }
        model.renameFromMenu("b")
        try await eventually { sleep.cancelled == 1 }
        try await eventually { sleep.pending.count == 1 }
        sleep.wake()
        try await eventually { model.renaming == "b" }
    }

    /// A loop deleted while the menu's Rename waits opens no field.
    @Test func aLoopDeletedDuringTheMenuRenameWaitOpensNoField() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        let sleep = ManualSleep()
        model.sleep = sleep.sleep
        store.put([loop("a", 5000, 10_000)])
        model.renameFromMenu("a")
        try await eventually { sleep.pending.count == 1 }
        model.deleteLoop("a")
        await model.settle()
        sleep.wake()
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.renaming == nil)
    }

    // MARK: Handles

    /// One move of the handles to `startMs`-`endMs`, committed where it ends.
    private func moveHandles(_ model: PracticeModel, _ startMs: Int64, _ endMs: Int64) {
        model.moveHandles(to: LoopSpan(startMs: startMs, endMs: endMs))
        model.commitHandles(LoopSpan(startMs: startMs, endMs: endMs))
    }

    @Test func aHandleStopsFlushAtTheNeighbor() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        store.put([loop("a", 5000, 10_000), loop("b", 12_000, 15_000)])
        model.select("a")
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 14_000))
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5000, endMs: 12_000))
        #expect(store.calls.isEmpty)
        model.commitHandles(LoopSpan(startMs: 5000, endMs: 14_000))
        await model.settle()
        #expect(store.calls == ["update(a, 5000-12000)"])
    }

    @Test func theHandlesSnapToTheRoomAroundTheSelectedLoop() async throws {
        try await load()
        let model = practice()
        store.put([loop("c", 1000, 3000), loop("a", 5000, 10_000), loop("b", 12_000, 15_000)])
        #expect(model.handleSnapPointsMs.isEmpty)
        model.select("a")
        #expect(model.handleSnapPointsMs == [3000, 12_000])
    }

    @Test func aMoveCommittedWhereItBeganWritesNothing() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 12_000))
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 15_000))
        model.commitHandles(LoopSpan(startMs: 5000, endMs: 15_000))
        await model.settle()
        #expect(store.calls.isEmpty)
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5000, endMs: 15_000))
    }

    @Test func aRepeatingLoopFollowsItsHandleWhileThePlayheadIsInside() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        audio.elapsed = 6
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 12_000))
        #expect(audio.loop == window(5000, 12_000))
        model.commitHandles(LoopSpan(startMs: 5000, endMs: 12_000))
        await model.settle()
        #expect(audio.loop == window(5000, 12_000))
    }

    @Test func aPinchPutsAHandleDragBackAndWritesNothing() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 12_000))
        model.pinch(1.5)
        model.endPinch()
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5000, endMs: 15_000))
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 11_000))
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5000, endMs: 15_000))
        model.commitHandles(LoopSpan(startMs: 5000, endMs: 11_000))
        await model.settle()
        #expect(store.calls.isEmpty)
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5000, endMs: 15_000))
    }

    @Test func aSecondDragShowsItsOwnSpanUntilItsWriteLands() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        moveHandles(model, 5000, 14_000)
        await model.settle()
        #expect(model.shownSpan("a")?.endMs == 14_000)

        store.paused = true
        moveHandles(model, 5000, 13_000)
        await model.settle()
        #expect(model.shownSpan("a")?.endMs == 13_000)
        store.resume()
        #expect(model.shownSpan("a")?.endMs == 13_000)
    }

    @Test func heldKeyStepsWriteOnceWhenTheKeyIsLetGo() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.moveHandles(to: LoopSpan(startMs: 5100, endMs: 15_000), byKeyStep: true)
        model.moveHandles(to: LoopSpan(startMs: 5200, endMs: 15_000), byKeyStep: true)
        #expect(store.calls.isEmpty)
        model.commitHandles(LoopSpan(startMs: 5200, endMs: 15_000))
        await model.settle()
        #expect(store.calls == ["update(a, 5200-15000)"])
        #expect(model.handleValue(.start) == "Loop 0:05 start, 0:05.2")
    }

    @Test func leavingDuringARunOfKeyStepsWritesWhereItLeftTheLoop() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 14_900), byKeyStep: true)
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 14_800), byKeyStep: true)
        model.leave()
        // The handles' own commit on their way out comes after and finds nothing to write.
        model.commitHandles(LoopSpan(startMs: 5000, endMs: 14_800))
        await model.settle()
        #expect(store.calls == ["update(a, 5000-14800)"])
    }

    @Test func leavingDuringAHandleDragWritesNothing() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.moveHandles(to: LoopSpan(startMs: 5000, endMs: 12_000))
        model.leave()
        model.commitHandles(LoopSpan(startMs: 5000, endMs: 12_000))
        await model.settle()
        #expect(store.calls.isEmpty)
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5000, endMs: 15_000))
    }

    @Test func aSecondStepShowsItsOwnSpanUntilItsWriteLands() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        moveHandles(model, 5100, 15_000)
        await model.settle()
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5100, endMs: 15_000))

        store.paused = true
        moveHandles(model, 5200, 15_000)
        await model.settle()
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5200, endMs: 15_000))
        store.resume()
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5200, endMs: 15_000))
        #expect(store.calls == ["update(a, 5100-15000)", "update(a, 5200-15000)"])
    }

    @Test func handleSecondsAreOnTheTrimmedTimeline() async throws {
        try await load()
        let model = practice()
        #expect(model.sourceMs(handleSeconds: model.handleSeconds(5300)) == 5300)
        #expect(model.handleSeconds(model.trimStartMs + 2500) == 2.5)
    }

    @Test func placedLoopsShowDraftsAndANewLoopAheadOfTheirRowsByStart() async throws {
        try await load()
        let model = practice()
        store.put([loop("b", 30_000, 40_000), loop("a", 5000, 10_000)])
        store.paused = true
        audio.elapsed = 20
        model.newLoop()
        await model.settle()
        model.write("a", LoopSpan(startMs: 2000, endMs: 12_000))
        await model.settle()
        #expect(
            model.placedLoops == [
                PlacedLoop(id: "a", span: LoopSpan(startMs: 2000, endMs: 12_000), color: 0),
                PlacedLoop(id: "n1", span: LoopSpan(startMs: 16_000, endMs: 24_000), color: 0),
                PlacedLoop(id: "b", span: LoopSpan(startMs: 30_000, endMs: 40_000), color: 0),
            ])
        #expect(Set(model.rowsByID.keys) == ["a", "b", "n1"])
        #expect(model.shownSpan("n1") == LoopSpan(startMs: 16_000, endMs: 24_000))

        store.resume()
        #expect(model.placedLoops.map(\.id) == ["a", "n1", "b"])
        #expect(model.placedLoops.first?.span == LoopSpan(startMs: 2000, endMs: 12_000))
    }

    @Test func anEarlierWriteLandingNeverShowsOverALaterOneStillPending() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        store.paused = true
        moveHandles(model, 5100, 15_000)
        await model.settle()
        moveHandles(model, 5200, 15_000)
        await model.settle()
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5200, endMs: 15_000))

        // The first write reaches the observation before the second does.
        player.loopsChanged(id: "r1", to: [loop("a", 5100, 15_000)])
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5200, endMs: 15_000))
        store.resume()
        #expect(model.shownSpan("a") == LoopSpan(startMs: 5200, endMs: 15_000))
    }

    // MARK: Rename and Escape

    @Test func renamingWritesTheLabelOnceAndAnEmptyNameClearsIt() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        #expect(model.renameSelected())
        #expect(model.renaming == "a")
        model.commitRename("B part")
        await model.settle()
        #expect(store.calls == ["label(a, B part)"])

        model.beginRename("a")
        model.commitRename("B part")
        model.beginRename("a")
        model.commitRename("  ")
        await model.settle()
        #expect(store.calls == ["label(a, B part)", "label(a, nil)"])

        model.beginRename("a")
        #expect(model.cancelRename())
        #expect(model.cancelRename() == false)
    }

    @Test func theNameFieldOpensOnTheStoredLabelAndLeavesAnUnnamedLoopUnnamed() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000), loop("b", 20_000, 25_000, label: "B part")])
        #expect(model.renameText("a") == "")
        #expect(model.renameText("b") == "B part")
        model.beginRename("a")
        model.commitRename("")
        await model.settle()
        #expect(store.calls.isEmpty)
    }

    /// A name field that opens again for the same loop, as when turning the phone moves it,
    /// keeps what was typed; a new rename starts over from the stored label.
    @Test func aReopenedNameFieldKeepsWhatWasTyped() async throws {
        try await load()
        let model = practice()
        store.put([loop("b", 20_000, 25_000, label: "B part")])
        model.beginRename("b")
        model.renameTyped("Reel")
        #expect(model.renameText("b") == "Reel")
        model.cancelRename()
        model.beginRename("b")
        #expect(model.renameText("b") == "B part")
    }

    /// Opening the field again for the loop already being renamed keeps what was typed.
    @Test func openingTheOpenNameFieldAgainKeepsWhatWasTyped() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.beginRename("a")
        model.renameTyped("Reel")
        model.beginRename("a")
        model.saveOpenRename()
        await model.settle()
        #expect(store.calls == ["label(a, Reel)"])
    }

    /// A field that loses focus and a field for the same loop that takes it, as when the phone
    /// turns, leave the field open with nothing written.
    @Test func aNameFieldThatTakesFocusBackStaysOpen() async throws {
        try await load()
        let model = practice()
        let sleep = ManualSleep()
        model.sleep = sleep.sleep
        store.put([loop("a", 5000, 15_000)])
        model.beginRename("a")
        model.renameLostFocus("Reel")
        try await eventually { sleep.pending == [model.blurDelay] }
        model.renameRegainedFocus()
        try await eventually { sleep.cancelled == 1 }
        await model.settle()
        #expect(store.calls.isEmpty)
        #expect(model.renaming == "a")
    }

    @Test func aChipPressedAsTheFieldLosesFocusWritesTheChipOnce() async throws {
        try await load()
        let model = practice()
        let sleep = ManualSleep()
        model.sleep = sleep.sleep
        store.put([loop("a", 5000, 15_000)])
        model.beginRename("a")
        model.renameLostFocus("Typed")
        model.commitRename("B part")
        try await eventually { sleep.cancelled == 1 }
        await model.settle()
        #expect(store.calls == ["label(a, B part)"])

        model.beginRename("a")
        model.renameLostFocus("Typed")
        try await eventually { sleep.pending == [model.blurDelay] }
        sleep.wake()
        try await eventually { store.calls.count == 2 }
        await model.settle()
        #expect(store.calls.last == "label(a, Typed)")
    }

    @Test func aTapOrScrubElsewhereSavesTheNameBeingTyped() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 12_000, 18_000)])
        model.tap(atX: try x(model, 14_000))
        model.beginRename("a")
        model.renameTyped("Reel")
        model.tap(atX: try x(model, 14_000))
        await model.settle()
        #expect(model.renaming == nil)
        #expect(store.calls == ["label(a, Reel)"])

        model.beginRename("a")
        model.renameTyped("Roll")
        model.beginScrub()
        model.cancelScrub()
        await model.settle()
        #expect(model.renaming == nil)
        #expect(store.calls.last == "label(a, Roll)")
    }

    @Test func aNameLeftByOpeningAnotherLoopsFieldGoesToItsOwnLoop() async throws {
        try await load()
        let model = practice()
        let sleep = ManualSleep()
        model.sleep = sleep.sleep
        store.put([loop("a", 5000, 15_000), loop("b", 20_000, 25_000)])
        model.beginRename("a")
        model.renameLostFocus("A part")
        model.beginRename("b")
        #expect(model.renaming == "b")
        try await eventually { sleep.cancelled == 1 }
        await model.settle()
        #expect(store.calls == ["label(a, A part)"])
        #expect(model.renaming == "b")
    }

    @Test func escapeCancelsARenameThenDeselects() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.beginRename("a")
        #expect(model.escape())
        #expect(model.renaming == nil)
        #expect(model.selectedID == "a")
        #expect(model.escape())
        #expect(model.selectedID == nil)
        #expect(model.escape() == false)
        await model.settle()
        #expect(store.calls.isEmpty)
    }

    @Test func theScreensEscapeRunsTheChainAndClosesOnlyWhenNothingIsLeft() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.beginRename("a")
        var closed = 0
        model.escape { closed += 1 }
        #expect(model.renaming == nil)
        #expect(model.selectedID == "a")
        #expect(closed == 0)
        model.escape { closed += 1 }
        #expect(model.selectedID == nil)
        #expect(closed == 0)
        model.escape { closed += 1 }
        #expect(closed == 1)
    }

    @Test func theScreensEscapeClosesAnOpenToolPopoverBeforeTheScreen() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.select("a")
        model.openTool = .speed
        var closed = 0
        model.escape { closed += 1 }
        #expect(model.openTool == nil)
        #expect(model.selectedID == "a")
        #expect(closed == 0)
        model.escape { closed += 1 }
        #expect(model.selectedID == nil)
        model.escape { closed += 1 }
        #expect(closed == 1)
    }

    @Test func theScreensEscapeClosesANameFieldBeforeTheToolPopover() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000)])
        model.openTool = .speed
        model.beginRename("a")
        #expect(model.escape())
        #expect(model.renaming == nil)
        #expect(model.openTool == .speed)
        #expect(model.escape())
        #expect(model.openTool == nil)
    }

    // MARK: The Isolate panel

    private var isolateCalls: [String] { audio.calls.filter { $0.hasPrefix("setIsolateOutlineWanted") } }

    @Test func openingIsolateEngagesTheUnitAndClosingReleasesIt() async throws {
        try await load()
        let model = practice()
        model.openVisit()
        model.showPanel()
        #expect(isolateCalls.isEmpty)

        model.openTool = .isolate
        #expect(isolateCalls == ["setIsolateOutlineWanted(true)"])

        model.openTool = .speed
        #expect(isolateCalls == ["setIsolateOutlineWanted(true)", "setIsolateOutlineWanted(false)"])

        model.openTool = .isolate
        model.openTool = nil
        #expect(isolateCalls.suffix(2) == ["setIsolateOutlineWanted(true)", "setIsolateOutlineWanted(false)"])

        model.openTool = .isolate
        model.leave()
        #expect(isolateCalls.suffix(2) == ["setIsolateOutlineWanted(true)", "setIsolateOutlineWanted(false)"])
    }

    /// With no panel open, the screen holds nothing.
    @Test func noOpenPanelHoldsNoUnit() async throws {
        try await load()
        let model = practice()
        model.openVisit()
        model.showPanel()
        #expect(isolateCalls.isEmpty)
        model.leave()
        #expect(isolateCalls.isEmpty)
    }

    /// A change of width hands the practice to the new shell's views. The Isolate panel stays
    /// engaged when they show it, and lets go once a turn passes with no practice view, as on
    /// the Details tab.
    @Test(arguments: [true, false])
    func aHandedOverPanelStaysOnlyWhileNewViewsShowIt(newViewsShow: Bool) async throws {
        try await load()
        let model = practice()
        model.openVisit()
        let old = UUID()
        model.showPanel(in: old)
        model.openTool = .isolate
        player.setIsolate(IsolateSetting(effect: .mute, panStart: -100, panEnd: 100, lowHz: 200, highHz: 4000))

        model.handOver()
        model.leave(from: old)
        if newViewsShow { model.showPanel(in: UUID()) }
        await Task.yield()
        await Task.yield()
        // The page itself goes after its panel already closed.
        if !newViewsShow { model.leave() }

        let released = ["setIsolateOutlineWanted(true)", "setIsolateOutlineWanted(false)"]
        #expect(isolateCalls == (newViewsShow ? ["setIsolateOutlineWanted(true)"] : released))
        #expect(sink.captures.filter { $0.name == "isolate_changed" }.count == (newViewsShow ? 0 : 1))
        #expect(model.openTool == .isolate)
    }

    @Test func arrivingWithIsolateOpenEngagesTheUnit() async throws {
        try await load()
        let model = PracticeModel(
            player: player, recording: recording(), file: nil, writer: store.writer, openTool: .isolate,
            announce: { _ in })
        model.openVisit()
        model.showPanel()
        #expect(isolateCalls == ["setIsolateOutlineWanted(true)"])
    }

    @Test func theNextScreenKeepsTheUnitEngagedWhenTheLastOneGoesAfterIt() async throws {
        try await load()
        let first = practice()
        first.openVisit()
        first.showPanel()
        first.openTool = .isolate

        let second = recording(id: "r2")
        player.audioSource = { _ in
            RecordingAudioFile(url: audioURL, file: RecordingFile(id: "r2", localState: .downloaded))
        }
        player.play(.recording(second, tuneTitle: nil))
        try await eventually { player.recordingAudio == .loaded && player.holds(.recording, id: "r2") }
        let next = PracticeModel(
            player: player, recording: second, file: nil, writer: store.writer, openTool: .isolate,
            announce: { _ in })
        next.openVisit()
        next.showPanel()
        first.leave()
        #expect(isolateCalls == ["setIsolateOutlineWanted(true)"])

        next.leave()
        #expect(isolateCalls == ["setIsolateOutlineWanted(true)", "setIsolateOutlineWanted(false)"])
    }

    @Test func aScreenThatGoesWithoutLeavingLetsGoOfTheUnit() async throws {
        try await load()
        weak var gone: PracticeModel?
        do {
            let model = practice()
            model.openVisit()
            model.showPanel()
            model.openTool = .isolate
            gone = model
        }
        #expect(gone == nil)
        #expect(isolateCalls == ["setIsolateOutlineWanted(true)", "setIsolateOutlineWanted(false)"])
    }

    private struct Shown: Equatable {
        let caption: String
        let state: ToolCaptionResult.State
    }

    /// The Isolate button reads its effect once off its default, and Loops reads the repeating
    /// loop's name in that loop's state.
    @Test func theToolButtonsReadTheirSettings() async throws {
        func shown(_ result: ToolCaptionResult) -> Shown { Shown(caption: result.caption, state: result.state) }
        try await load()
        let model = practice()
        #expect(shown(model.toolCaption(.isolate)) == Shown(caption: "Isolate", state: .default))
        player.setIsolate(IsolateSetting(effect: .mute, panStart: -100, panEnd: 100, lowHz: 40, highHz: 16000))
        #expect(shown(model.toolCaption(.isolate)) == Shown(caption: "Mute", state: .changed))
        player.setIsolate(IsolateSetting(effect: .solo, panStart: -40, panEnd: 0, lowHz: 40, highHz: 16000))
        #expect(shown(model.toolCaption(.isolate)) == Shown(caption: "Solo", state: .changed))

        #expect(shown(model.loopsCaption) == Shown(caption: "Loops", state: .default))
        store.put([loop("a", 5000, 15_000, label: "B part")])
        model.select("a")
        #expect(shown(model.loopsCaption) == Shown(caption: "B part", state: .loop(color: 0)))
    }

    /// A pitch changed with no tool row on screen, as from Details or the lock screen, splits
    /// afresh, so the Pitch panel never shifts from an old split; a split the panel set on the
    /// same pitch stays.
    @Test func thePitchSplitFollowsAPitchChangedAnywhere() async throws {
        try await load()
        let model = practice()
        model.setPitch(250)
        #expect(model.pitchSplit.value == model.pitchCents)
        #expect(model.pitchSplit == PitchSplit(cents: 250))

        let raised = PitchSplit(cents: 250).with(semitones: 3).with(cents: -50)
        model.pitchSplit = raised
        model.setPitch(raised.value)
        #expect(model.pitchSplit.semitones == 3)

        model.setPitch(-150)
        #expect(model.pitchSplit.value == -150)
    }

    /// The Pitch panel and the tool row are built afresh on each opening and each switch between
    /// Listen and loop editing, and the split they were given stays.
    @Test func thePitchSplitOutlivesTheRebuiltPitchPanel() async throws {
        try await load()
        let model = practice()
        let raised = PitchSplit(cents: 250).with(semitones: 3).with(cents: -50)
        model.openTool = .pitch
        model.pitchSplit = raised
        model.setPitch(raised.value)

        model.openTool = nil
        model.isEditingLoops = true
        model.leave()
        model.showPanel()
        model.isEditingLoops = false
        model.openTool = .pitch

        #expect(model.pitchSplit == raised)
    }

    @Test func aTabSwitchOrAFoldKeepsLoopEditing() async throws {
        try await load()
        let model = practice()
        model.isEditingLoops = true
        model.showPanel()
        model.leave()
        model.showPanel()
        #expect(model.isEditingLoops)
    }

    // MARK: The shown playhead

    @Test func newLoopDuringAScrubActsWhereThePlayheadShows() async throws {
        try await load()
        let model = practice()
        audio.elapsed = 10
        model.beginScrub()
        model.scrub(dx: -50)
        model.newLoop()
        await model.settle()
        #expect(store.calls == ["add(11000-19000)"])
    }

    @Test func newLoopDuringAMomentumScrollStopsItWhereItShows() async throws {
        try await load()
        let now = Now()
        let model = PracticeModel(
            player: player, recording: recording(), file: nil, writer: store.writer, clock: { now.instant })
        model.setWidth(300)
        model.momentumScrollRun = .seconds(10)
        audio.elapsed = 10
        model.beginScrub()
        model.scrub(dx: -50)
        model.endScrub(predictedDx: -400)
        now.instant += .milliseconds(2500)
        let shown = try #require(model.scrubbingMs)
        #expect(shown == PracticeZoom.momentumScrollPosition(from: 15_000, to: 50_000, elapsedMs: 2500, runMs: 10_000))
        model.newLoop()
        #expect(model.scrubbingMs == nil)
        #expect(model.momentumTask == nil)
        #expect(audio.elapsed == Double(shown) / 1000)
        await model.settle()
        #expect(store.calls == ["add(\(shown - 4000)-\(shown + 4000))"])
    }

    @Test func aMomentumScrollShowsWhereTheClockSaysItHasGot() async throws {
        try await load()
        let now = Now()
        let model = PracticeModel(
            player: player, recording: recording(), file: nil, writer: store.writer, clock: { now.instant })
        model.setWidth(300)
        model.momentumScrollRun = .seconds(10)
        audio.elapsed = 10
        model.beginScrub()
        model.scrub(dx: -50)
        model.endScrub(predictedDx: -400)
        #expect(model.momentumScroll != nil)
        #expect(model.scrubbingMs == 15_000)

        now.instant += .milliseconds(2500)
        let expected = PracticeZoom.momentumScrollPosition(from: 15_000, to: 50_000, elapsedMs: 2500, runMs: 10_000)
        #expect(expected > 15_000 && expected < 50_000)
        #expect(model.scrubbingMs == expected)
        #expect(model.centerMs == expected)
        #expect(model.shownCenterMs(at: now.instant) == Double(expected))
        #expect(model.zoomedWaveformView?.startMs == Double(expected) - 15_000)

        now.instant += .seconds(10)
        #expect(model.scrubbingMs == 50_000)
        model.settleMomentumScroll()
        #expect(model.momentumScroll == nil)
        #expect(model.scrubbingMs == nil)
        #expect(audio.elapsed == 50)
    }

    @Test func aDragThatCatchesAMomentumScrollTakesOverWhereItHasGot() async throws {
        try await load()
        let now = Now()
        let model = PracticeModel(
            player: player, recording: recording(), file: nil, writer: store.writer, clock: { now.instant })
        model.setWidth(300)
        model.momentumScrollRun = .seconds(10)
        audio.elapsed = 10
        model.beginScrub()
        model.scrub(dx: -50)
        model.endScrub(predictedDx: -400)
        now.instant += .milliseconds(1000)
        let caught = try #require(model.scrubbingMs)
        model.beginScrub()
        #expect(model.momentumScroll == nil)
        #expect(model.momentumTask == nil)
        now.instant += .seconds(5)
        #expect(model.scrubbingMs == caught)
        model.scrub(dx: 10)
        #expect(model.scrubbingMs == caught - 1000)
        model.endScrub(predictedDx: 10)
        #expect(audio.elapsed == Double(caught - 1000) / 1000)
        #expect(audio.isPlaying)
    }

    @Test func aSeekFromTheOverviewStopsAMomentumScroll() async throws {
        try await load()
        let model = practice()
        let sleep = ManualSleep()
        model.sleep = sleep.sleep
        model.momentumScrollRun = .seconds(10)
        audio.elapsed = 10
        model.beginScrub()
        model.scrub(dx: -50)
        model.endScrub(predictedDx: -400)
        #expect(model.momentumTask != nil)
        model.seek(toMs: 30_000)
        #expect(model.momentumTask == nil)
        #expect(model.scrubbingMs == nil)
        #expect(audio.elapsed == 30)
        #expect(audio.isPlaying)
        try await eventually { sleep.cancelled == 1 }
        #expect(audio.elapsed == 30)
    }

    @Test func aTapOnAHandleOutsideItsLoopIsATapOnTheWaveform() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 20_000, 30_000)])
        model.select("a")
        // Inside the end handle's 44 point target, just past the loop's end.
        model.tap(atX: try x(model, 30_000) + 10)
        #expect(model.selectedID == nil)

        model.select("a")
        model.tap(atX: try x(model, 30_000) - 10)
        #expect(model.selectedID == "a")
    }

    @Test func withNoAudioToPlayTheLoopCommandsDoNothing() async throws {
        try await load()
        let model = practice()
        store.put([loop("a", 5000, 15_000), loop("b", 40_000, 45_000)])
        model.select("a")
        audio.hasFailed = true
        #expect(model.isLoaded == false)
        model.newLoop()
        model.setEdge(.end)
        model.step(.next)
        #expect(model.deleteSelected() == false)
        model.deleteLoop("b")
        await model.settle()
        #expect(store.calls.isEmpty)
        #expect(model.selectedID == "a")
        #expect(spoken.said.isEmpty)
    }

    @Test func suggestsTheTunesPartsWithLabelsInUseLast() async throws {
        try await load()
        let model = practice()
        model.partStructure = "AABBCC"
        store.put([loop("a", 5000, 15_000, label: "A part"), loop("b", 20_000, 25_000)])
        #expect(model.suggestions(for: "b") == ["B part", "C part", "A part"])
        #expect(model.suggestions(for: "a") == ["A part", "B part", "C part"])
    }

    @Test func eachLoopColorHasALightAndADarkVariantMatchingTheWeb() {
        #expect(Palette.loopHex(0, dark: false) == "#1f5fd6")
        #expect(Palette.loopHex(5, dark: false) == "#6b3fc4")
        #expect(Palette.loopHex(0, dark: true) == "#3570dc")
        #expect(Palette.loopHex(4, dark: true) == "#0f808a")
        #expect(Palette.loopHex(9, dark: false) == Palette.loopHex(3, dark: false))
    }
}
