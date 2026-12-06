import CrosstuneRecordingActivity
import Foundation

/// A loop on the practice page's recording: its name and the stretch it repeats.
struct SampleLoop: Equatable, Sendable {
    let name: String
    let startMilliseconds: Int64
    let endMilliseconds: Int64

    /// The loop's chip: its name and where it starts, as `B part · 0:58`.
    var chipLabel: String {
        [name, RecordingActivityText.duration(of: startMilliseconds)].joined(separator: " · ")
    }
}
