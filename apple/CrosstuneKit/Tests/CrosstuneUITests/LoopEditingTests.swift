import CrosstuneAudio
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

/// Loop mode in the player's place: what its waveform shows before the recording has a loop.
@MainActor
struct LoopEditingTests {
    private let player = PlayerModel(audio: FakeAudio())

    private func practice() -> PracticeModel {
        PracticeModel(
            player: player,
            recording: Recording(
                id: "r1", tuneID: nil, source: "microphone", addedAt: noon, label: "Jam", state: "ready",
                sourceDurationMs: 60_000, trimStartMs: 0, speedPercent: 100, pitchCents: 0),
            file: nil,
            writer: LoopWriter(add: { _, _ in throw CancellationError() }, update: { _, _, _ in }, remove: { _ in }),
            announce: { _ in })
    }

    /// The waveform says how to make a loop while the recording has none, and stops once one
    /// exists, since the tip holds no row of its own.
    @Test func theWaveformShowsHowToMakeALoopUntilOneExists() {
        let model = practice()
        #expect(model.hasLoops == false)
        model.followLoops([
            RecordingLoop(
                id: "a", createdAt: noon, updatedAt: noon, recordingID: "r1", label: nil, startMs: 5000,
                endMs: 10_000, color: 0)
        ])
        #expect(model.hasLoops)
    }

    /// The line says the same words as the web's loops tip, for a finger and for a pointer.
    @Test(arguments: [(LoopsTip.touchLine, "touch"), (LoopsTip.pointerLine, "mouse")])
    func theTipLineMatchesTheWeb(line: String, input: String) throws {
        let web = try #require(try webTipLine("loops", input: input), "tipCopy.ts has no \(input) loops line")
        let newLoop = try #require(try webCopy("web/src/features/practice/practiceCopy.ts")["NEW_LOOP"])
        #expect(line == web.replacing("${NEW_LOOP}", with: newLoop))
    }
}
