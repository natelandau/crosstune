import CrosstuneAnalytics
import CrosstuneAudio

/// Drives the player one track at a time, as a list playing through.
@MainActor
public protocol PlayerQueue: AnyObject {
    /// The track ended on its own or MusicKit moved off it.
    func playerTrackEnded(_ end: TrackEnd)
    /// The queued track cannot play here, and nothing is loaded. `wasPaused` says whether it had
    /// loaded and was paused, so the next one loads paused too.
    func playerCouldNotPlay(wasPaused: Bool)
    /// Something other than the queue took over the player, which has let go of the queue:
    /// a close, or another play, as `reason` says.
    func playerLeftQueue(_ reason: QueueEnd)
}
