import Foundation
import Testing

/// Loop editing in the player's place: what an empty waveform shows.
struct LoopEditingTests {
    /// An empty loop-editing waveform shows no text: no hint, no placeholder.
    @Test func anEmptyWaveformShowsNoText() throws {
        for file in SourceScan.files() {
            let text = try SourceScan.text(at: file)
            #expect(text.contains("loopsEmptyHint") == false, "\(SourceScan.relative(file)) shows the empty hint")
            #expect(text.contains("No loops yet") == false, "\(SourceScan.relative(file)) shows No loops yet")
        }
    }
}
