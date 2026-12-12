import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import Foundation
import SwiftUI

public enum ListRowText {
    /// The second line of a row whose tune has nothing to play.
    public static let notPlayable = "Nothing to play"

    /// The row's note, shown and spoken: ``notPlayable`` for a tune with nothing to play, never
    /// for the tune its list is playing, whose source the playlist chose. It stays while
    /// selecting, so a row keeps its height when selection starts.
    public static func note(hasAction: Bool, isCurrent: Bool) -> String? {
        hasAction || isCurrent ? nil : notPlayable
    }

    /// The play button's name: "Play Soldier's Joy", or "Close player for Soldier's Joy" while
    /// the button shows stop; see ``ListRowPlay/showsStop(_:embedStopped:holds:)``.
    public static func playLabel(tuneTitle: String, showsStop: Bool) -> String {
        showsStop ? "\(PlayerBar.close) for \(tuneTitle)" : "\(MediaText.play) \(tuneTitle)"
    }

    /// The play button's name on the tune a playing list is on: "Pause Soldier's Joy" while it
    /// plays, "Play Soldier's Joy" once paused.
    public static func nowPlayingLabel(tuneTitle: String, isPlaying: Bool) -> String {
        isPlaying ? "\(MediaText.pause) \(tuneTitle)" : "\(MediaText.play) \(tuneTitle)"
    }

    /// The control's name for an action: the play label, "Open <link>" as the tune screen names
    /// a link with no player, or "Downloading Soldier's Joy". Nil for an inert slot.
    public static func label(for action: ListRowPlay.Action, tuneTitle: String, showsStop: Bool) -> String? {
        switch action {
        case .play: playLabel(tuneTitle: tuneTitle, showsStop: showsStop)
        case .open(_, let linkTitle): "\(LinkText.open) \(linkTitle)"
        case .downloading: "\(RecordingText.downloading) \(tuneTitle)"
        case .inert: nil
        }
    }
}

/// What a list row's play button does for a tune.
public enum ListRowPlay {
    public enum Action: Hashable, Sendable {
        /// Loads the item in the player: a recording or an Apple Music track plays from the bar,
        /// and an embed opens in full. A recording only the server holds is fetched as it plays.
        case play(PlayerItem)
        /// A link with no player goes to its provider's own site.
        case open(URL, linkTitle: String)
        /// The chosen recording is being fetched to this device.
        case downloading
        /// Something is chosen but cannot play or open now: a recording with no audio anywhere
        /// yet, or a link with neither a player nor a safe address.
        case inert
    }

    /// What the button does for the entry, or nil when the tune has no recording or link to use.
    /// `loaded` says whether the player holds a recording, which keeps its stop control through
    /// the fetch the player starts; `downloading` says whether a fetch of a recording is under way.
    /// A recording `playing` does not play is passed over, and a tune with only such recordings is
    /// inert.
    /// A pin or the play-first order passes over what cannot play now; while `online` is false that
    /// includes a recording only the server holds, which is inert when the tune has nothing else.
    public static func action(
        for entry: ListEntry, playFirst: String, loaded: (String) -> Bool = { _ in false },
        downloading: (String) -> Bool = { _ in false }, playing: PlayingRecordings = .unknown,
        online: Bool = true, playsFullSongs: Bool = false
    ) -> Action? {
        action(
            tuneTitle: entry.tune.title, userTune: entry.userTune, recordings: entry.recordings, files: entry.files,
            links: entry.links, playFirst: playFirst, loaded: loaded, downloading: downloading,
            playing: playing, online: online, playsFullSongs: playsFullSongs)
    }

    /// The same for a tune's parts given loose, which the tune page has in hand rather than a list entry.
    static func action(
        tuneTitle: String, userTune: UserTune, recordings: [Recording], files: [String: RecordingFile],
        links: [RecordingLink], playFirst: String, loaded: (String) -> Bool = { _ in false },
        downloading: (String) -> Bool = { _ in false }, playing: PlayingRecordings = .unknown,
        online: Bool = true, playsFullSongs: Bool = false
    ) -> Action? {
        let usable = playable(recordings: recordings, files: files, links: links, online: online, loaded: loaded)
        let fullSongs = fullSongLinks(links, playsFullSongs: playsFullSongs, online: online)
        // A tune with nothing playable falls back to all it has, so its row keeps an inert slot
        // rather than reading as a tune with nothing.
        guard
            let source = rowSource(
                userTune: userTune, recordings: usable.recordings, links: usable.links, fullSongs: fullSongs,
                playFirst: playFirst, playing: playing)
                ?? rowSource(
                    userTune: userTune, recordings: recordings, links: links, fullSongs: fullSongs,
                    playFirst: playFirst, playing: playing)
        else {
            // Inert rather than nil, which would read as a tune with nothing at all.
            return hasLiveRecording(userTune: userTune, recordings: recordings) ? .inert : nil
        }
        switch source {
        case .recording(let recording):
            let control = RecordingText.control(
                recording, file: files[recording.id], loaded: loaded(recording.id),
                downloading: downloading(recording.id))
            switch control {
            case .play, .close: return .play(.recording(recording, tuneTitle: tuneTitle))
            case .download: return online ? .play(.recording(recording, tuneTitle: tuneTitle)) : .inert
            case .downloading: return .downloading
            case .none: return .inert
            }
        case .link(let link):
            return linkAction(link) ?? .inert
        }
    }

    /// What a tune can play or open now, so a pin or the play-first order passes over the rest:
    /// a recording with audio here or, online, a ready copy the player fetches, and a link with a
    /// player or an address. A recording `loaded` names always counts, so its Stop stays.
    static func playable(
        recordings: [Recording], files: [String: RecordingFile], links: [RecordingLink], online: Bool,
        loaded: (String) -> Bool
    ) -> (recordings: [Recording], links: [RecordingLink]) {
        let capable = Set(RecordingText.playlistCapable(recordings, files: files, online: online).map(\.id))
        return (
            recordings.filter { capable.contains($0.id) || loaded($0.id) },
            links.filter { linkAction($0) != nil }
        )
    }

    /// What a link does: play in the app's player, else open on its provider's own site, else
    /// nil for a link with neither a player nor a safe address.
    static func linkAction(_ link: RecordingLink) -> Action? {
        if let item = PlayerItem.link(link) { return .play(item) }
        return LinkText.outboundURL(link.url).map { .open($0, linkTitle: LinkText.title(link)) }
    }

    /// What a tap on a row other than the playing tune does, while its list plays as a playlist or not.
    public enum Tap: Equatable, Sendable {
        /// Another tune of the playing list: move the playlist there.
        case jump
        /// The row's source plays on its own.
        case single
    }

    public static func tap(listPlaying: Bool) -> Tap {
        listPlaying ? .jump : .single
    }

    /// Plays a row's `item` of list `listID` by itself, in place of any playlist and whatever
    /// else `player` holds, or closes it when it is the item `loaded`. The loaded link stopped in
    /// its embed plays again in place instead, as the bar's Play does, so a playlist keeps its
    /// place.
    @MainActor static func playAlone(
        _ item: PlayerItem, loaded: Bool, listID: String, player: PlayerModel?, playbackQueue: PlaybackQueue?
    ) {
        if loaded {
            if player?.isEmbedStopped == true {
                player?.playStoppedEmbed()
            } else {
                player?.close()
            }
            return
        }
        if playbackQueue?.isActive == true {
            player?.close(endingQueue: .replaced)
        }
        player?.play(item, origin: .list(id: listID), source: .list)
    }

    /// Whether the row is the tune its list is playing now. That row shows the now-playing
    /// button whatever its own play action is, since the playlist chooses its source separately.
    static func isNowPlaying(listID: String, playingListID: String?, currentTuneID: String?, tuneID: String) -> Bool {
        playingListID == listID && currentTuneID == tuneID
    }

    /// Whether the action's item is the one the player holds.
    static func isLoaded(_ action: Action, holds: (PlayerItem.Kind, String) -> Bool) -> Bool {
        guard case .play(let item) = action else { return false }
        return holds(item.kind, item.id)
    }

    /// Whether the button shows stop: for the item the player holds, unless `embedStopped` says
    /// the player's embed is stopped, when the loaded link shows play to play it again.
    static func showsStop(_ action: Action, embedStopped: Bool, holds: (PlayerItem.Kind, String) -> Bool) -> Bool {
        isLoaded(action, holds: holds) && !embedStopped
    }

    /// Whether a recording being recorded holds the control back. Only playing waits; a link out
    /// does not touch the audio session.
    static func isBlocked(_ action: Action, capturing: Bool) -> Bool {
        guard case .play = action else { return false }
        return capturing
    }

    /// The button's symbol, or nil for an action that shows no button.
    static func symbol(for action: Action, showsStop: Bool) -> String? {
        switch action {
        case .play: showsStop ? RowGlyph.stop : RowGlyph.play
        case .open: RowGlyph.linkOut
        case .downloading, .inert: nil
        }
    }
}

/// A list row's play button: play, stop for the loaded item, play again for the loaded link
/// stopped in its embed, or the link out; a progress ring while
/// the chosen recording downloads; or an empty slot of the same width for a choice that cannot
/// act or a tune with nothing to play, whose row says so in its second line.
struct ListRowPlayButton: View {
    let entry: ListEntry
    let action: ListRowPlay.Action?
    let listID: String

    @Environment(PlayerModel.self) private var player: PlayerModel?
    @Environment(PlaybackQueue.self) private var playbackQueue: PlaybackQueue?
    @Environment(RecorderHost.self) private var recorders: RecorderHost?
    @Environment(\.openURL) private var openURL
    @Environment(\.analytics) private var analytics

    private var isNowPlaying: Bool {
        ListRowPlay.isNowPlaying(
            listID: listID, playingListID: playbackQueue?.listID, currentTuneID: playbackQueue?.currentKey,
            tuneID: entry.tune.id)
    }

    var body: some View {
        if isNowPlaying {
            RowActionSlot {
                RowNowPlayingButton(
                    pauseLabel: ListRowText.nowPlayingLabel(tuneTitle: entry.tune.title, isPlaying: true),
                    playLabel: ListRowText.nowPlayingLabel(tuneTitle: entry.tune.title, isPlaying: false))
            }
        } else {
            RowDownloadGlyph(
                isDownloading: isDownloading, readySymbol: readySymbol,
                ringLabel: ListRowText.label(for: .downloading, tuneTitle: entry.tune.title, showsStop: false) ?? ""
            ) {
                rowButton
            }
        }
    }

    private var isDownloading: Bool {
        if case .downloading? = action { true } else { false }
    }

    /// The symbol the row's button shows once a download ends.
    private var readySymbol: String? {
        guard let action, case .play = action else { return nil }
        return ListRowPlay.symbol(for: action, showsStop: showsStop(action))
    }

    private func isLoaded(_ action: ListRowPlay.Action) -> Bool {
        ListRowPlay.isLoaded(action) { player?.holds($0, id: $1) ?? false }
    }

    private func showsStop(_ action: ListRowPlay.Action) -> Bool {
        ListRowPlay.showsStop(action, embedStopped: player?.isEmbedStopped ?? false) {
            player?.holds($0, id: $1) ?? false
        }
    }

    @ViewBuilder private var rowButton: some View {
        switch action {
        case nil, .inert?:
            RowActionSlot.empty(holdingGlyphHeight: true)
        case .downloading?:
            RowActionSlot.empty(holdingGlyphHeight: true)
        case let action?:
            let loaded = isLoaded(action)
            let stops = showsStop(action)
            if let symbol = ListRowPlay.symbol(for: action, showsStop: stops) {
                let listPlaying = playbackQueue?.listID == listID
                let blocked = ListRowPlay.isBlocked(action, capturing: recorders?.isCapturing ?? false)
                let label = ListRowText.label(for: action, tuneTitle: entry.tune.title, showsStop: stops) ?? ""
                RowActionSlot {
                    RowSlotButton {
                        tapped(action, loaded: loaded, listPlaying: listPlaying)
                    } label: {
                        RowGlyphImage(systemName: symbol)
                            // The explicit style overrides a disabled button's dimming, so it dims itself.
                            .foregroundStyle(blocked ? Palette.textTertiary : Palette.textPrimary)
                    }
                    .disabled(blocked)
                    .accessibilityLabel(label)
                    #if os(macOS)
                        .help(label)
                    #endif
                }
            }
        }
    }

    private func tapped(_ action: ListRowPlay.Action, loaded: Bool, listPlaying: Bool) {
        switch action {
        case .play(let item):
            switch ListRowPlay.tap(listPlaying: listPlaying) {
            case .jump:
                Task {
                    if let playbackQueue, await playbackQueue.jump(to: entry.tune.id) { return }
                    playAlone(item, loaded: false)
                }
            case .single:
                playAlone(item, loaded: loaded)
            }
        case .open(let url, _):
            if let link = entry.links.first(where: { LinkText.outboundURL($0.url) == url }) {
                analytics.linkOpened(link)
                player?.linkOpenedOutside(link, origin: .list(id: listID))
            }
            openURL(url)
        case .downloading, .inert: break
        }
    }

    private func playAlone(_ item: PlayerItem, loaded: Bool) {
        ListRowPlay.playAlone(item, loaded: loaded, listID: listID, player: player, playbackQueue: playbackQueue)
    }
}
