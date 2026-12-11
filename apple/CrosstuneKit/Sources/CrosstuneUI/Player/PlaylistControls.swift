import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneDesign
import SwiftUI

/// Words the playlist controls show. A tune is never a song here.
public enum PlaylistControlText {
    public static let shuffle = ListPlayText.shuffle
    public static let previous = Transport.previousName
    public static let next = Transport.nextName
    public static let repeatOff = "Repeat Off"
    public static let repeatList = "Repeat List"
    public static let repeatOne = "Repeat Tune"
    /// What Voice Control takes for repeat in any mode, since its name changes with the mode.
    static let repeatInputLabel = "Repeat"

    /// What VoiceOver reads after Shuffle.
    public static func shuffleValue(_ isOn: Bool) -> String {
        isOn ? "On" : "Off"
    }

    public static func repeatLabel(_ mode: RepeatMode) -> String {
        switch mode {
        case .off: repeatOff
        case .list: repeatList
        case .one: repeatOne
        }
    }

    public static func repeatSymbol(_ mode: RepeatMode) -> String {
        mode == .one ? Transport.symbols.repeatOne : Transport.symbols.repeatList
    }
}

/// A list's shuffle, on or off.
struct ShuffleToggle: View {
    let playback: PlaybackQueue
    var scale: Image.Scale = .large

    var body: some View {
        TransportToggle(
            PlaylistControlText.shuffle, symbol: Transport.symbols.shuffle, isOn: playback.isShuffled,
            value: PlaylistControlText.shuffleValue(playback.isShuffled), scale: scale
        ) {
            playback.setShuffled(!playback.isShuffled)
        }
    }
}

/// A list's repeat, which each press moves to its next mode.
struct RepeatToggle: View {
    let playback: PlaybackQueue
    var scale: Image.Scale = .large

    var body: some View {
        TransportToggle(
            PlaylistControlText.repeatLabel(playback.repeatMode),
            symbol: PlaylistControlText.repeatSymbol(playback.repeatMode),
            isOn: playback.repeatMode != .off, scale: scale
        ) {
            playback.cycleRepeat()
        }
        .accessibilityInputLabels([
            PlaylistControlText.repeatInputLabel, PlaylistControlText.repeatLabel(playback.repeatMode),
        ])
    }
}

extension PlayerBar {
    /// Closes the player and ends the playlist driving it, and clears a message left by a
    /// playlist that stopped with nothing loaded.
    static func closePlayer(_ player: PlayerModel, _ playback: PlaybackQueue?) {
        player.close()
        playback?.end(.closed)
    }
}

extension PlaybackQueue {
    /// The app's playlist on this device's remote commands.
    public static func device(player: PlayerModel, analytics: AnalyticsClient = .noop) -> PlaybackQueue {
        PlaybackQueue(player: player, commands: RemoteTrackCommands(), analytics: analytics)
    }
}
