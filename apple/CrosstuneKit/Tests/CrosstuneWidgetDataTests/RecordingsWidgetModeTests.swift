import CrosstuneRecordingActivity
import Testing

@testable import CrosstuneWidgetData

struct RecordingsWidgetModeTests {
    enum Expected: Sendable {
        case ready, live
    }

    @Test(
        arguments: [
            (nil, Expected.ready),
            (RecordingActivityState.Status.notRecording, .ready),
            (.recording, .live),
            (.interrupted, .live),
            (.saving, .live),
            (.saved, .live),
            (.failed, .live),
        ] as [(RecordingActivityState.Status?, Expected)])
    func theModeFollowsTheRecording(status: RecordingActivityState.Status?, expected: Expected) {
        let recording = status.map { RecordingActivityState(status: $0, timerStart: nil, elapsed: 5, canResume: false) }
        let summary = WidgetSummary(
            recordings: [], lists: [], tunerReferenceLabel: nil, recording: recording,
            recordingFreshUntil: nil, listPlayback: nil)
        let mode = RecordingsWidgetMode(summary)
        switch expected {
        case .ready: #expect(mode == .ready)
        case .live: #expect(mode == recording.map(RecordingsWidgetMode.live))
        }
    }
}
