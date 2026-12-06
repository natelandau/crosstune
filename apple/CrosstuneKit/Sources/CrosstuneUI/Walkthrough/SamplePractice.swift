import CrosstuneStore
import Foundation

/// The recording the practice page plays: the musician's recording of the followed tune, its
/// loops, and the settings the page changes.
enum SamplePractice {
    static let title = SampleNewRecording.title
    static let lengthMilliseconds = WalkthroughSample.recording.milliseconds

    static let loops = [
        SampleLoop(name: "A part", startMilliseconds: 4000, endMilliseconds: 30000),
        SampleLoop(name: "B part", startMilliseconds: 58000, endMilliseconds: 91000),
    ]

    /// The loop the page turns on.
    static var repeatedLoop: SampleLoop { loops[1] }

    /// The repeated loop's color slot: the one the app gives it, made after the loop before it.
    static let repeatedLoopColor: Int = {
        var placed: [PlacedLoop] = []
        for loop in loops.prefix(through: loops.firstIndex(of: repeatedLoop) ?? 0) {
            let span = LoopSpan(startMs: loop.startMilliseconds, endMs: loop.endMilliseconds)
            placed.append(PlacedLoop(id: loop.name, span: span, color: LoopModel.pickColor(for: span, among: placed)))
        }
        return placed.last?.color ?? LoopModel.colorOrder[0]
    }()

    /// Where the repeated loop sits, as shares of the recording's length from 0 to 1.
    static var repeatedSpan: ClosedRange<Double> {
        let length = Double(lengthMilliseconds)
        return Double(repeatedLoop.startMilliseconds) / length...Double(repeatedLoop.endMilliseconds) / length
    }

    static let slowedSpeedPercent = 75
    static let raisedSemitones = 2

    /// The waveform's bars, left to right, as shares of its height.
    static let levels: [Float] = [
        0.19, 0.36, 0.62, 0.48, 0.83, 0.69, 0.31, 0.55, 1.00, 0.76, 0.40, 0.67, 0.86, 0.52, 0.26, 0.48,
        0.74, 0.95, 0.60, 0.36, 0.79, 1.00, 0.67, 0.48, 0.86, 0.60, 0.31, 0.71, 0.93, 0.55, 0.40, 0.79,
        0.60, 0.86, 0.48, 0.31, 0.67, 0.55, 0.36, 0.26, 0.57, 0.43, 0.24, 0.14, 0.33, 0.48, 0.29, 0.17,
    ]
}
