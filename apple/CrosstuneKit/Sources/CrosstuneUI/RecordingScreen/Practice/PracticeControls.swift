import CrosstuneAudio
import CrosstuneDesign
import SwiftUI

/// What the play button shows: Pause while playing, else Play. Paused with a loop selected, its
/// name is Repeat and the loop's name, and the glyph stays Play: one play glyph everywhere.
struct PlayButtonLabel: Equatable {
    let label: String
    let systemImage: String

    init(label: String, systemImage: String) {
        self.label = label
        self.systemImage = systemImage
    }

    init(isPlaying: Bool, repeating name: String?) {
        if isPlaying {
            self.init(label: RecordingPlayerText.pause, systemImage: Transport.symbols.pause)
        } else if let name {
            self.init(label: PlayerToolText.repeatLoop(name), systemImage: Transport.symbols.play)
        } else {
            self.init(label: RecordingPlayerText.play, systemImage: Transport.symbols.play)
        }
    }
}

/// The transport: skip back, play, and skip forward, centered.
struct PracticeControls: View {
    let model: PracticeModel
    /// Why the waveform, transport, and tools cannot be used yet.
    let disabledReason: String?

    var body: some View {
        let ready = model.isLoaded && disabledReason == nil
        let playLabel = PlayButtonLabel(isPlaying: model.isPlaying, repeating: model.selected.map(model.name))
        Transport(
            isPlaying: model.isPlaying, size: .feature, playName: playLabel.label,
            playGlyph: playLabel.systemImage, canPlay: ready, canGoBack: ready, canGoForward: ready,
            onPlayPause: model.togglePlay,
            onBack: { model.skip(by: -AudioPlayer.skipInterval) },
            onForward: { model.skip(by: AudioPlayer.skipInterval) }
        )
        .frame(maxWidth: .infinity)
    }
}
