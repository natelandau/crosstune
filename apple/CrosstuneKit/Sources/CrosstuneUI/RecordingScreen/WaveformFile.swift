import CrosstuneAudio
import CrosstuneStore
import CrosstuneSync
import Foundation
import os

/// Reads a recording's waveform file for every view that draws it. A file that cannot be parsed
/// is logged, since the plain timeline bar that stands in for it shows no error.
enum WaveformFile {
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "WaveformFile")

    /// The peaks of recording `recordingID` that this device holds in `file`, or nil when it
    /// holds none or they cannot be parsed.
    static func localPeaks(_ file: RecordingFile?, recordingID: String, store: CrosstuneStore) -> Peaks? {
        store.localPeaks(file).flatMap { parse($0, recordingID: recordingID) }
    }

    /// The peaks in `data`, a waveform file of recording `recordingID`, or nil when they cannot
    /// be parsed.
    static func parse(_ data: Data, recordingID: String) -> Peaks? {
        do {
            return try Peaks(file: data)
        } catch {
            logger.error(
                "Peaks of recording \(recordingID, privacy: .public) could not be read: \(error, privacy: .public)")
            return nil
        }
    }
}
