import CrosstuneDesign
import SwiftUI

/// The saved row's small waveform: every level once, lifted as the live waveform lifts them,
/// across the row in the unplayed waveform's color.
struct SampleSavedWaveform: View {
    private static let levels = SampleNewRecording.levels.map { min(1, $0 * Float(WaveformView.liveGain)) }

    var body: some View {
        WaveformView(
            size: .strip, levels: Self.levels, position: .zero, duration: .zero, played: Palette.textTertiary,
            unplayed: Palette.textTertiary
        )
        .frame(height: WalkthroughLayout.savedWaveformHeight)
        .accessibilityHidden(true)
    }
}
