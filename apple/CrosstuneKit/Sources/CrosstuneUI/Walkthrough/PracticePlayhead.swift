import Foundation

/// The drawn playhead's place over time, as a share of the waveform from 0 to 1. It moves at a
/// steady rate from where it was last placed, wrapping at the end of the waveform, or inside
/// `loop` while one repeats. Pure, so a view reads its place from the frame's date.
struct PracticePlayhead: Equatable, Sendable {
    let anchorDate: Date
    let anchorShare: Double
    /// How much of the waveform the playhead crosses each second.
    let sharePerSecond: Double
    let loop: ClosedRange<Double>?

    /// A playhead standing at `share`, which `moving(at:...)` sets going.
    static func still(at share: Double) -> PracticePlayhead {
        PracticePlayhead(anchorDate: .distantPast, anchorShare: share, sharePerSecond: 0, loop: nil)
    }

    func share(at date: Date) -> Double {
        let traveled = anchorShare + sharePerSecond * max(0, date.timeIntervalSince(anchorDate))
        guard let loop, loop.upperBound > loop.lowerBound else {
            return traveled.truncatingRemainder(dividingBy: 1)
        }
        let width = loop.upperBound - loop.lowerBound
        return loop.lowerBound + (traveled - loop.lowerBound).truncatingRemainder(dividingBy: width)
    }

    /// The playhead from `date` on: it keeps its place, moving at `speedPercent` of a pass every
    /// `sweep`. A loop that does not hold its place moves it to the loop's start.
    func moving(at date: Date, speedPercent: Int, sweep: Duration, loop: ClosedRange<Double>?) -> PracticePlayhead {
        let current = share(at: date)
        let start = loop.map { $0.contains(current) ? current : $0.lowerBound } ?? current
        return PracticePlayhead(
            anchorDate: date, anchorShare: start,
            sharePerSecond: Double(speedPercent) / 100 / sweep.seconds, loop: loop)
    }
}
