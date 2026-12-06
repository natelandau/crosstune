import CrosstuneRecordingActivity
import Foundation

/// Where the practice illustration stands at a step of `WalkthroughTimeline.practice`: how many
/// controls have risen in, the speed, the pitch, and whether the loop repeats. Pure, so the
/// beats a step shows need no view to check.
struct PracticeProgress: Equatable, Sendable {
    let controlsShown: Int
    let speedPercent: Int
    let semitones: Int
    let isLooping: Bool

    /// Steps 1 to 3 raise the speed, pitch, and loops controls; step 4 slows the speed, step 5
    /// raises the pitch, and step 6 turns the loop on.
    init(timelineStep: Int) {
        controlsShown = min(max(timelineStep, 0), 3)
        speedPercent = timelineStep >= 4 ? SamplePractice.slowedSpeedPercent : 100
        semitones = timelineStep >= 5 ? SamplePractice.raisedSemitones : 0
        isLooping = timelineStep >= 6
    }

    /// The recording's length at this speed, as the player shows it: slower plays longer.
    var lengthText: String {
        RecordingActivityText.duration(of: SamplePractice.lengthMilliseconds * 100 / Int64(speedPercent))
    }
}
