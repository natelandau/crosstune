import CrosstuneStore
import Foundation

/// A recording or link a tune can play.
public enum TuneSource: Hashable, Sendable {
    case recording(Recording)
    case link(RecordingLink)
}

/// The recording or link a user tune pins as the one lists play first.
public enum PlaySourcePin: Hashable, Sendable {
    case recording(id: String)
    case link(id: String)
}

/// The live recordings and links that belong to the user tune's tune, so a pin to a deleted row
/// or another tune's row never counts.
private func liveSources(
    of userTune: UserTune, recordings: [Recording], links: [RecordingLink]
) -> (recordings: [Recording], links: [RecordingLink]) {
    (
        recordings.filter { $0.deletedAt == nil && $0.tuneID == userTune.tuneID },
        links.filter { $0.deletedAt == nil && $0.tuneID == userTune.tuneID }
    )
}

/// Whether the user tune's tune holds a live recording, by the rule a pin and a list follow.
public func hasLiveRecording(userTune: UserTune, recordings: [Recording]) -> Bool {
    !liveSources(of: userTune, recordings: recordings, links: []).recordings.isEmpty
}

/// The Apple Music song links of `links` that play their full song now: all of them when this
/// device `playsFullSongs` and is `online`, none otherwise.
public func fullSongLinks(_ links: [RecordingLink], playsFullSongs: Bool, online: Bool) -> Set<String> {
    guard playsFullSongs, online else { return [] }
    return Set(
        links.filter { link in
            guard link.provider == "apple_music", case .song = appleMusicKind(link.url) else { return false }
            return true
        }.map(\.id))
}

/// What a list row plays for a tune: a valid pin, else the user's play-first choice, else
/// whatever exists. Play first Apple Music puts only a link in `fullSongs`, one that plays its
/// full song now, before the recordings; a preview comes after them. A pin counts only when
/// its row is live and belongs to this tune. A recording `playing` does not play never counts,
/// so a pin to one passes over to the next choice.
public func rowSource(
    userTune: UserTune, recordings: [Recording], links: [RecordingLink], fullSongs: Set<String>,
    playFirst: String, playing: PlayingRecordings
) -> TuneSource? {
    let (live, links) = liveSources(of: userTune, recordings: recordings, links: links)
    let recordings = live.filter { playing.plays($0.id) }

    if let pinned = recordings.first(where: { $0.id == userTune.playRecordingID }) { return .recording(pinned) }
    if let pinned = links.first(where: { $0.id == userTune.playLinkID }) { return .link(pinned) }

    let appleMusic = links.first { $0.provider == "apple_music" }
    let fullSong = links.first { $0.provider == "apple_music" && fullSongs.contains($0.id) }
    if playFirst == UserSettings.playFirstAppleMusic, let fullSong { return .link(fullSong) }
    if let first = recordings.first { return .recording(first) }
    if let appleMusic { return .link(appleMusic) }
    return links.first.map(TuneSource.link)
}

/// What a list plays for a tune, or nil when it skips it: what the tune's row plays, in the same
/// order, among the sources that can play now. `playable` names the recordings with audio this
/// device can play now, `playableLinks` the links the player can play now, and `fullSongs` the
/// links that play their full song now; a recording also
/// needs `playing` to play it. A pin that cannot play passes over to the next choice.
public func playlistSource(
    userTune: UserTune, recordings: [Recording], playable: Set<String>, links: [RecordingLink],
    playableLinks: Set<String>, fullSongs: Set<String>, playFirst: String, playing: PlayingRecordings
) -> TuneSource? {
    rowSource(
        userTune: userTune, recordings: recordings.filter { playable.contains($0.id) },
        links: links.filter { playableLinks.contains($0.id) }, fullSongs: fullSongs, playFirst: playFirst,
        playing: playing)
}
