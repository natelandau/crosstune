import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// Words the tune page's action button row adds to the ones the player and recordings already name.
public enum TuneActionText {
    public static let practice = "Practice"
    public static let stop = "Stop"
}

/// What a tune page's action button does, which names it.
enum TuneAction: Hashable {
    case play
    /// In Play's place while the audio it started plays and can pause.
    case pause
    /// In Play's place while the audio it started plays and cannot pause, such as some embeds.
    case stop
    /// In Play's place for a link that opens outside the app.
    case open
    case practice
}

/// The tune page's main actions under its title: play what the tune plays, and practice it. A
/// button shows only when it can act on this device now, and a tune with no such button has no
/// row.
struct TuneActionButtons: View {
    let detail: TuneDetail
    let playFirst: String

    @Environment(PlayerModel.self) private var player: PlayerModel?
    @Environment(PlaybackQueue.self) private var playbackQueue: PlaybackQueue?
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(\.plan) private var plan
    @Environment(\.openRecordingPage) private var openRecordingPage
    @Environment(\.analytics) private var analytics
    @Environment(\.openURL) private var openURL
    @Environment(RecorderHost.self) private var recorders: RecorderHost?

    /// The item the player holds, and whether its audio plays now and can pause.
    struct LoadedItem: Equatable {
        let kind: PlayerItem.Kind
        let id: String
        let isPlaying: Bool
        /// False for audio that can only stop, such as a link in its embed.
        let pauses: Bool
    }

    /// Everything the buttons depend on. `playsFullSongs` says whether Apple Music songs play in
    /// full here.
    struct ButtonInputs {
        let detail: TuneDetail
        let playFirst: String
        let playing: PlayingRecordings
        var planRead = true
        var capturing = false
        var online = true
        var playsFullSongs = false
        var loaded: LoadedItem?
    }

    /// What the main button shows.
    enum PrimaryKind: Hashable {
        case play, pause, stop, open

        var action: TuneAction {
            switch self {
            case .play: .play
            case .pause: .pause
            case .stop: .stop
            case .open: .open
            }
        }
    }

    /// The main button: what it shows, and what a press acts on.
    struct Primary: Hashable {
        let kind: PrimaryKind
        let action: ListRowPlay.Action
        /// Whether the player holds the button's item, so a press acts on it in place.
        let isLoaded: Bool
    }

    enum Item: Hashable, Identifiable {
        case primary(Primary)
        case practice(PlayerItem)

        /// The button's place in the row, which stays the same while its face changes, so a
        /// change from Play to Pause animates the symbol in place instead of replacing the button.
        var id: String {
            switch self {
            case .primary: "primary"
            case .practice: "practice"
            }
        }
    }

    enum Layout: Equatable {
        /// The plan is unread, which would flash a button a free plan then drops, on a tune with
        /// something a button could act on.
        case holding
        case buttons([Item])
    }

    /// What a press of the main button does.
    enum Press: Equatable {
        /// Pauses the loaded item's audio.
        case pause
        /// Plays the loaded item again in place: a paused recording, or a link stopped in its embed.
        case resume(PlayerItem)
        /// Closes the loaded item, whose audio cannot pause.
        case stop
        case play(PlayerItem)
        /// Goes out to `url`, reporting `link` opened when the tune holds it.
        case open(URL, link: RecordingLink?)
        case nothing
    }

    /// The actions the tune offers now, in order.
    static func actions(for inputs: ButtonInputs) -> [TuneAction] {
        actions(for: layout(for: inputs))
    }

    /// The actions a layout shows, in order; none while it holds the row's place.
    static func actions(for layout: Layout) -> [TuneAction] {
        guard case .buttons(let items) = layout else { return [] }
        return items.map { item in
            switch item {
            case .primary(let primary): primary.kind.action
            case .practice: .practice
            }
        }
    }

    /// The buttons the tune offers now.
    static func layout(for inputs: ButtonInputs) -> Layout {
        let detail = inputs.detail
        guard inputs.planRead else {
            // A tune with nothing a button could act on lays out no row, so it never holds one.
            let mayOffer = !detail.recordings.isEmpty || !detail.links.isEmpty
            return mayOffer ? .holding : .buttons([])
        }
        var items: [Item] = []
        let fullSongs = fullSongLinks(detail.links, playsFullSongs: inputs.playsFullSongs, online: inputs.online)
        if let primary = primary(inputs: inputs, fullSongs: fullSongs),
            // Playing waits on a recording being recorded; a link out does not touch the audio session.
            !ListRowPlay.isBlocked(primary.action, capturing: inputs.capturing)
        {
            items.append(.primary(primary))
        }
        if !inputs.capturing,
            let item = practiceItem(
                detail: detail, playFirst: inputs.playFirst, fullSongs: fullSongs, playing: inputs.playing)
        {
            items.append(.practice(item))
        }
        return .buttons(items)
    }

    /// Play for what the tune plays, where its tune queue starts, or nil when nothing it has can
    /// play or open now. It passes over what cannot play as a list row does, but with nothing
    /// playable it has no button. A recording only the server holds, or one downloading, plays
    /// too: the player fetches it, and a Download at the top of the page would read as
    /// downloading the tune.
    private static func primary(inputs: ButtonInputs, fullSongs: Set<String>) -> Primary? {
        let detail = inputs.detail
        let loaded = inputs.loaded
        let files = Dictionary(detail.recordings.compactMap { row in row.file.map { (row.id, $0) } }) { first, _ in
            first
        }
        let (recordings, links) = ListRowPlay.playable(
            recordings: detail.recordings.map(\.recording), files: files, links: detail.links, online: inputs.online,
            loaded: { loaded?.kind == .recording && loaded?.id == $0 })
        let chosen: ListRowPlay.Action?
        switch rowSource(
            userTune: detail.userTune, recordings: recordings, links: links, fullSongs: fullSongs,
            playFirst: inputs.playFirst, playing: inputs.playing)
        {
        case .recording(let recording)?: chosen = .play(.recording(recording, tuneTitle: detail.tune.title))
        case .link(let link)?: chosen = ListRowPlay.linkAction(link)
        case nil: chosen = nil
        }
        switch chosen {
        case .play(let item)?:
            guard let loaded, loaded.kind == item.kind, loaded.id == item.id else {
                return Primary(kind: .play, action: .play(item), isLoaded: false)
            }
            let kind: PrimaryKind = loaded.isPlaying ? (loaded.pauses ? .pause : .stop) : .play
            return Primary(kind: kind, action: .play(item), isLoaded: true)
        case .open?:
            return chosen.map { Primary(kind: .open, action: $0, isLoaded: false) }
        case .downloading?, .inert?, nil:
            return nil
        }
    }

    /// The tune's pinned or first recording, when this device holds it, else the first it holds, of
    /// those that `playing` plays.
    private static func practiceItem(
        detail: TuneDetail, playFirst: String, fullSongs: Set<String>, playing: PlayingRecordings
    ) -> PlayerItem? {
        let held = detail.recordings.filter { RecordingText.holdsAudio($0.file) && playing.plays($0.id) }
        var chosen = held.first
        if let source = rowSource(
            userTune: detail.userTune, recordings: detail.recordings.map(\.recording), links: detail.links,
            fullSongs: fullSongs, playFirst: playFirst, playing: playing),
            case .recording(let recording) = source,
            let match = held.first(where: { $0.id == recording.id })
        {
            chosen = match
        }
        return chosen.map { PlayerItem.recording($0.recording, tuneTitle: detail.tune.title) }
    }

    private var layout: Layout {
        Self.layout(
            for: ButtonInputs(
                detail: detail, playFirst: playFirst, playing: plan.playing.keeping(loadedIn: player),
                planRead: plan?.isLoaded ?? true, capturing: recorders?.isCapturing ?? false,
                online: session?.hasNetwork ?? true,
                // A row never waits on the Apple Music read: it may change its choice once, at launch.
                playsFullSongs: player?.playsFullAppleMusicSongs ?? false, loaded: loadedItem))
    }

    private var loadedItem: LoadedItem? {
        guard let player, let item = player.item else { return nil }
        let play = PlayerPlayState(player)
        return LoadedItem(
            kind: item.kind, id: item.id, isPlaying: play.isPlaying, pauses: !play.stopsInsteadOfPausing)
    }

    var body: some View {
        switch layout {
        case .holding:
            // A hidden Play holds the row's height, so nothing shifts when the plan reads.
            ActionButtonRow { button(MediaText.play, Transport.symbols.play, prominent: true) {} }
                .hidden()
                .accessibilityHidden(true)
        case .buttons(let items):
            if !items.isEmpty { row(items) }
        }
    }

    private func row(_ items: [Item]) -> some View {
        ActionButtonRow {
            ForEach(items) { item in
                switch item {
                case .primary(let primary):
                    let (title, symbol) = Self.face(primary.kind)
                    button(title, symbol, prominent: true) { press(primary) }
                case .practice(let item):
                    button(TuneActionText.practice, "gauge.with.needle", prominent: false) {
                        openRecordingPage?(item.id, tab: .listen, source: .tune)
                    }
                }
            }
        }
    }

    private static func face(_ kind: PrimaryKind) -> (String, String) {
        switch kind {
        case .play: (MediaText.play, Transport.symbols.play)
        case .pause: (MediaText.pause, Transport.symbols.pause)
        case .stop: (TuneActionText.stop, Transport.symbols.stop)
        case .open: (MediaText.open, "arrow.up.right")
        }
    }

    private func button(_ title: String, _ symbol: String, prominent: Bool, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(LibraryButtonStyle(prominent ? .filled : .tinted))
    }

    /// What pressing the main button does: acts in place on the item the player holds, else
    /// plays it, or opens a link out.
    static func press(_ primary: Primary, links: [RecordingLink]) -> Press {
        switch primary.action {
        case .play(let item):
            guard primary.isLoaded else { return .play(item) }
            switch primary.kind {
            case .pause: return .pause
            case .stop: return .stop
            case .play, .open: return .resume(item)
            }
        case .open(let url, _):
            return .open(url, link: links.first { LinkText.outboundURL($0.url) == url })
        case .downloading, .inert:
            return .nothing
        }
    }

    private func press(_ primary: Primary) {
        switch Self.press(primary, links: detail.links) {
        case .pause:
            if let player { PlayerPlayState(player).toggle?() }
        case .resume(let item):
            if let player, let toggle = PlayerPlayState(player).toggle {
                toggle()
            } else {
                play(item)
            }
        case .stop:
            player?.closeOrPlayStoppedEmbed()
        case .play(let item):
            play(item)
        case .open(let url, let link):
            if let link {
                analytics.linkOpened(link)
                player?.linkOpenedOutside(link, origin: .tune(id: detail.tune.id))
            }
            openURL(url)
        case .nothing:
            break
        }
    }

    private func play(_ item: PlayerItem) {
        if let playbackQueue {
            playbackQueue.playTunePage(detail, from: item)
        } else {
            player?.play(item, origin: .tune(id: detail.tune.id), source: .tune)
        }
    }
}
