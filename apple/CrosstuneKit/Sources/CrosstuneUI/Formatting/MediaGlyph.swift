import CrosstuneWidgetData

/// What the leading slot of a recording or link row shows: the item's state.
public enum MediaGlyph: Hashable, Sendable {
    case play
    case stop
    case download
    case downloading
    /// Stuck until the musician retries.
    case attention
    /// Waiting on something outside the musician's hands, such as the server processing.
    case waiting
    case none

    /// The outlined-circle symbol the trailing slot draws, or nil for a glyph drawn another way:
    /// the progress ring, or nothing.
    var systemName: String? {
        switch self {
        case .play: RowGlyph.play
        case .stop: RowGlyph.stop
        case .download: RowGlyph.download
        case .attention: RowGlyph.attention
        case .waiting: RowGlyph.waiting
        case .downloading, .none: nil
        }
    }
}

/// Words recording and link rows share.
public enum MediaText {
    public static let play = PlaybackLabels.play
    public static let pause = PlaybackLabels.pause
    public static let open = "Open"
    public static let retry = "Retry"
    /// Why a play tap does nothing while a recording is being recorded.
    public static let stopRecordingToPlay = "Stop recording to play"
    /// What VoiceOver says of the row the player is on while its audio plays.
    public static let playing = "Playing"
    /// What VoiceOver says of the row the player is on while its audio is paused or stopped.
    public static let paused = "Paused"
}
