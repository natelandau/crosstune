import CrosstuneCommands
import CrosstuneStore
import os

extension PlaybackQueue {
    /// The playing queue's log, for its resolving and its following alike.
    static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "playback-queue")

    /// Resolves an item of a queue from `store` within what this device can play now and the
    /// plan lets play. A list's tune plays its pin, else the play-first choice. A tune page's
    /// source plays as it is. Nil for an item that is gone, no longer in its source, or has
    /// nothing to play.
    public static func resolver(
        store: CrosstuneStore, online: @escaping @MainActor () -> Bool,
        playFirst: @escaping @MainActor () -> String,
        playsFullSongs: @escaping @MainActor () -> Bool,
        playing: @escaping @MainActor () -> PlayingRecordings = { .unknown }
    ) -> @MainActor (_ source: QueueSource, _ key: QueueKey) async -> Turn? {
        { source, key in
            switch source {
            case .list(let listID):
                await resolveListTune(
                    store: store, listID: listID, tuneID: key, online: online(), playFirst: playFirst(),
                    playsFullSongs: playsFullSongs(), playing: playing())
            case .tune(let tuneID):
                await resolveTuneSource(store: store, tuneID: tuneID, key: key, online: online(), playing: playing())
            }
        }
    }

    private static func resolveListTune(
        store: CrosstuneStore, listID: String, tuneID: String, online: Bool, playFirst: String,
        playsFullSongs: Bool, playing: PlayingRecordings
    ) async -> Turn? {
        let entry: ListEntry?
        do {
            entry = try await store.read { db in
                try ListContents.fetch(db, listID: listID)?.entries.first { $0.tune.id == tuneID }
            }
        } catch {
            logger.error("A playing list's tune could not be read: \(error, privacy: .public)")
            return nil
        }
        guard let entry else { return nil }
        let sources = entry.playlistEntry(online: online, playsFullSongs: playsFullSongs)
        let source = playlistSource(
            userTune: sources.userTune, recordings: sources.recordings, playable: sources.playable,
            links: sources.links, playableLinks: sources.playableLinks, fullSongs: sources.fullSongs,
            playFirst: playFirst, playing: playing)
        let title = entry.tune.title
        switch source {
        case .recording(let recording)?:
            return Turn(title: title, item: .recording(recording, tuneTitle: title))
        case .link(let link)?: return PlayerItem.link(link).map { Turn(title: title, item: $0) }
        case nil: return nil
        }
    }

    /// A tune page's recording or link by its key, under its own name. A recording needs audio
    /// this device can play now, and a link needs the network; whether a link plays through
    /// MusicKit or its embed is the player's call when it loads.
    private static func resolveTuneSource(
        store: CrosstuneStore, tuneID: String, key: QueueKey, online: Bool, playing: PlayingRecordings
    ) async -> Turn? {
        guard let sourceKey = TuneSourceKey(key) else {
            logger.error("A tune queue key names neither a recording nor a link: \(key, privacy: .public)")
            return nil
        }
        do {
            return try await store.read { db -> Turn? in
                guard let tune = try Tune.fetchOne(db, key: tuneID), tune.deletedAt == nil else { return nil }
                switch sourceKey {
                case .recording(let id):
                    guard let recording = try Recording.fetchOne(db, key: id), recording.deletedAt == nil,
                        recording.tuneID == tuneID,
                        TunePageSources.plays(
                            recording, file: try RecordingFile.fetchOne(db, key: id), online: online, playing: playing)
                    else { return nil }
                    let item = PlayerItem.recording(recording, tuneTitle: tune.title)
                    return Turn(title: item.title, item: item)
                case .link(let id):
                    guard let link = try RecordingLink.fetchOne(db, key: id), link.tuneID == tuneID,
                        let item = TunePageSources.playerItem(link, online: online)
                    else { return nil }
                    return Turn(title: item.title, item: item)
                }
            }
        } catch {
            logger.error("A playing tune's source could not be read: \(error, privacy: .public)")
            return nil
        }
    }
}

/// A tune page's sources as a tune queue plays them, in the order the page shows them: the
/// recordings, the musician's own first, then the links.
struct TunePageSources: Equatable {
    /// Every source on the page.
    let keys: [QueueKey]
    /// The sources that can play now: a recording with audio this device can play now that the
    /// plan plays, and, online, a link the player can play.
    let playable: [QueueKey]

    init(_ detail: TuneDetail, online: Bool, playing: PlayingRecordings) {
        let recordingKeys = detail.recordings.map {
            (
                key: TuneSourceKey.recording(id: $0.id).key,
                plays: Self.plays($0.recording, file: $0.file, online: online, playing: playing)
            )
        }
        let linkKeys = detail.links.map {
            (key: TuneSourceKey.link(id: $0.id).key, plays: Self.playerItem($0, online: online) != nil)
        }
        let sources = recordingKeys + linkKeys
        keys = sources.map(\.key)
        playable = sources.filter(\.plays).map(\.key)
    }

    /// Whether a tune queue plays `recording` now: `file`, its audio on this device, or the
    /// network can play it, and the plan plays it.
    static func plays(_ recording: Recording, file: RecordingFile?, online: Bool, playing: PlayingRecordings) -> Bool {
        let files = file.map { [recording.id: $0] } ?? [:]
        return playing.plays(recording.id)
            && !RecordingText.playlistCapable([recording], files: files, online: online).isEmpty
    }

    /// What a tune queue plays for `link` now, or nil when it cannot play it: a link needs the
    /// network, and one the player can play.
    static func playerItem(_ link: RecordingLink, online: Bool) -> PlayerItem? {
        online ? PlayerItem.link(link) : nil
    }

    /// Every source on tune `detail`'s page, in page order.
    static func keys(_ detail: TuneDetail) -> [QueueKey] {
        detail.recordings.map { TuneSourceKey.recording(id: $0.id).key }
            + detail.links.map { TuneSourceKey.link(id: $0.id).key }
    }
}

extension ListEntry {
    /// The entry as a playlist reads it, with the recordings and links this device can play now:
    /// a link plays as a tune page's does. An Apple Music song plays in full online when this
    /// device `playsFullSongs`.
    func playlistEntry(online: Bool, playsFullSongs: Bool) -> PlaylistEntry {
        PlaylistEntry(
            userTune: userTune, recordings: recordings,
            playable: Set(RecordingText.playlistCapable(recordings, files: files, online: online).map(\.id)),
            links: links,
            playableLinks: Set(links.filter { TunePageSources.playerItem($0, online: online) != nil }.map(\.id)),
            fullSongs: fullSongLinks(links, playsFullSongs: playsFullSongs, online: online))
    }
}
