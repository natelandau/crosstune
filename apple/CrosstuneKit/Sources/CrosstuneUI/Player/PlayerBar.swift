import CrosstuneAnalytics
import CrosstuneAuth
import CrosstuneDesign
import SwiftUI

/// The loaded item and its playback controls, as the player's bar on iPhone and iPad. The phone's
/// bar has the item leading, then previous, play, and next, and Close Player in its long-press
/// menu. A regular-width window adds a close button, a recording's scrubber line, and a list's
/// shuffle and repeat, with its controls leading.
/// Where the Now Playing panel fits, a tap on the item opens and closes it, beside the panel's own button;
/// elsewhere the tap shows the full player. Either way, playback the recording page started opens
/// that page. A sideways swipe skips through a playing list or tune. A recording leads with its
/// play and pause control on a regular-width window. The Mac docks its own bar, ``PlayerDockBar``.
public struct PlayerBar: View {
    public nonisolated static let close = "Close Player"
    /// The bar's name for the tap that shows the player in full.
    public static let show = "Show player"
    /// The identity the bar's item and the full player share for the zoom between them.
    static let zoomSourceID = "player"
    /// The least width the item's title keeps on a regular-width bar or the Mac dock, at the
    /// default text size.
    nonisolated static let titleMinWidth: CGFloat = 100
    /// The least width a recording's scrubber, its times included, keeps on a regular-width bar
    /// or the Mac dock, at the default text size.
    nonisolated static let scrubberMinWidth: CGFloat = 160

    /// The link out to the provider's own page: "Open in YouTube".
    public static func openIn(_ providerName: String) -> String {
        "Open in \(providerName)"
    }

    private let player: PlayerModel

    @Environment(\.windowIsRegular) private var windowIsRegular
    @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
    /// How many tunes a swipe has skipped, which each skip's haptic follows.
    @State private var swipeSkips = 0
    public init(player: PlayerModel) {
        self.player = player
    }

    /// The track playing from an Apple Music album link, shown under the link's title; nil for
    /// anything else, whose title already names what plays.
    static func subtitle(_ player: PlayerModel) -> String? {
        guard let music = player.music, music.hasAlbum else { return nil }
        return music.trackTitle
    }

    /// The playing list's or tune's name and the place in it, shown under the title; nil while
    /// no list or tune plays.
    static func playlistSubtitle(_ playback: PlaybackQueue?) -> String? {
        guard let playback, let name = playback.sourceName else { return nil }
        return FullPlayerText.position(sourceName: name, position: playback.position, count: playback.count)
    }

    /// The line under the title: where a playing list is, an album's track, a link's artist, or
    /// the tune a recording belongs to unless the recording already takes the tune's name.
    static func detailLine(_ player: PlayerModel, _ playback: PlaybackQueue?) -> String? {
        playlistSubtitle(playback) ?? subtitle(player) ?? player.music?.artistName
            ?? player.item.flatMap { $0.tuneTitle == $0.title ? nil : $0.tuneTitle }
    }

    /// The bar's title: the tune a playing list is on, otherwise the loaded item's name.
    static func title(_ player: PlayerModel, _ playback: PlaybackQueue?) -> String {
        if let title = playback?.title { return title }
        return player.title ?? ""
    }

    /// Previous in the playing list or tune page, for a bar that shows previous whatever the
    /// place, enabled by ``QueueSkips``; nil while neither plays.
    static func previousItem(_ playback: PlaybackQueue?) -> (() -> Void)? {
        guard let playback, playback.isActive else { return nil }
        return { playback.previous() }
    }

    /// Next in the playing list or tune page, for a bar that shows next whatever the place,
    /// enabled by ``QueueSkips``; nil while neither plays.
    static func nextItem(_ playback: PlaybackQueue?) -> (() -> Void)? {
        guard let playback, playback.isActive else { return nil }
        return { playback.next() }
    }

    /// Whether the bar and the recording page offer shuffle and repeat: only while a list plays,
    /// since a tune page's sources play once, in page order.
    static func offersShuffleAndRepeat(_ playback: PlaybackQueue?) -> Bool {
        playback?.source?.hasShuffleAndRepeat == true
    }

    /// The tap on the bar's item: opens or closes `panel` where it fits, otherwise shows the full
    /// player in `window`. Playback the recording page started opens that page instead, since
    /// only the page shows its saved settings.
    static func openItem(
        _ player: PlayerModel, panel: NowPlayingPanelToggle?, window: UUID?, recordingPage: RecordingPageOpener?
    ) {
        guard let panel else {
            player.showPlayer(in: window, recordingPage: recordingPage)
            return
        }
        if togglesPanel(player, panel: panel) {
            panel.toggle()
        } else if let item = player.item {
            recordingPage?(item.id, tab: .listen, source: .player)
        }
    }

    /// Whether the player shows at all in `window`: while an item is loaded, and while a
    /// playlist that stopped with nothing loaded still has its message to show. Never while a
    /// recording page is the player, or shows its trim or split screen; see
    /// ``PlayerModel/pagePlays(in:)`` and ``PlayerModel/editsRecording(in:)``.
    static func isShown(_ player: PlayerModel, _ playback: PlaybackQueue?, in window: UUID?) -> Bool {
        guard !player.pagePlays(in: window), !player.editsRecording(in: window) else { return false }
        return player.isLoaded || playback?.endMessage != nil
    }

    /// Whether a tap on the item shows its player in full. A link still deciding how to play
    /// has no player to show yet.
    static func canExpand(_ player: PlayerModel) -> Bool {
        player.linkAudio != .deciding
    }

    /// Whether a tap on the item opens anything: `panel` where it fits, otherwise the full
    /// player, or the recording page for playback that page started. The Mac has no full
    /// player, so where its panel does not fit only the recording page opens.
    static func canOpen(_ player: PlayerModel, panel: NowPlayingPanelToggle?) -> Bool {
        guard canExpand(player) else { return false }
        #if os(macOS)
            return panel != nil || player.playsFromRecordingPage
        #else
            return true
        #endif
    }

    /// Show player and the item's name, an album's track, then a recording's speed and pitch
    /// when either is away from its default, and a failure the bar shows, since the button's
    /// name replaces the label's. `opens` false, for a tap that opens and closes the Now Playing
    /// panel, leaves out Show player, which the panel's state, read after it, replaces.
    static func showLabel(_ player: PlayerModel, playback: PlaybackQueue? = nil, opens: Bool = true) -> String {
        let badge =
            player.item?.kind == .recording
            ? RecordingScreenText.badgeLabel(speedPercent: player.speedPercent, pitchCents: player.pitchCents) : nil
        return [opens ? show : nil, title(player, playback), detailLine(player, playback), badge, player.failure]
            .compactMap(\.self)
            .joined(separator: ", ")
    }

    /// Whether a tap on the item opens or closes `panel` rather than opening a page or the full
    /// player.
    static func togglesPanel(_ player: PlayerModel, panel: NowPlayingPanelToggle?) -> Bool {
        panel != nil && !player.playsFromRecordingPage
    }

    public var body: some View {
        if player.isLoaded {
            loadedBar
                .modifier(AccessoryRise())
        } else if let message = playback?.endMessage {
            messageBar(message)
        }
    }

    /// What shows where the tune was: why the playlist stopped, and Close player to dismiss it.
    private func messageBar(_ message: String) -> some View {
        HStack(spacing: 4) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: minimumTapTarget, alignment: .leading)
            closeButton
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
    }

    private var closeButton: some View {
        Self.closeButton(player)
    }

    /// Close player as the bar draws it.
    fileprivate static func closeButton(_ player: PlayerModel) -> some View {
        PlayerCloseButton(player: player)
            .labelStyle(.iconOnly)
            .buttonStyle(.icon)
    }

    @ViewBuilder private var loadedBar: some View {
        if windowIsRegular {
            RegularBarRow(player: player)
                .padding(.leading, leadsWithTransport ? 6 : 16)
                .padding(.trailing, 4)
                .contentShape(.rect)
        } else {
            PhoneBarRow(player: player)
                .padding(.leading, 16)
                .padding(.trailing, 4)
                .contentShape(.rect)
                // Ahead of the title's button, so a swipe skips without also opening the player;
                // the drag's least distance leaves taps to the buttons. Only the phone's bar skips
                // by swipe: a regular-width bar's scrubber takes sideways drags.
                .highPriorityGesture(swipeToSkip)
                .sensoryFeedback(.impact(weight: .light), trigger: swipeSkips)
                .modifier(PhoneCloseMenu(close: { PlayerBar.closePlayer(player, playback) }))
        }
    }

    /// Whether play, previous, or next lead the regular-width bar.
    private var leadsWithTransport: Bool {
        player.playsInBar || player.playsInEmbed || Self.previousItem(playback) != nil
    }

    /// A sideways swipe on the accessory skips through the playing list or tune page. A mostly
    /// vertical drag is left alone.
    private var swipeToSkip: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { value in
                let moved = value.translation
                guard abs(moved.width) > abs(moved.height), let playback, playback.endMessage == nil,
                    let skip = AccessorySwipe.skip(translation: moved.width, allowed: QueueSkips(playback))
                else { return }
                switch skip {
                case .next: playback.next()
                case .previous: playback.previous()
                }
                swipeSkips += 1
            }
    }
}

/// Close Player in the phone bar's long-press menu and as a VoiceOver action, in place of a
/// visible button.
private struct PhoneCloseMenu: ViewModifier {
    let close: () -> Void

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button(PlayerBar.close, systemImage: "xmark", action: close)
            }
            .accessibilityActions {
                Button(PlayerBar.close, action: close)
            }
    }
}

/// The phone bar's row: the item leading, then play with previous and next while a list or tune
/// page plays. Close Player is in the bar's menu.
private struct PhoneBarRow: View {
    let player: PlayerModel

    @Environment(\.nowPlayingPanel) private var panel

    var body: some View {
        HStack(spacing: 4) {
            PlayerBarItem(player: player, fills: true)
                .layoutPriority(1)
            if player.item?.kind == .recording, player.loops.isRepeating, let name = player.loops.selectedName {
                RepeatBadge(player: player, name: name)
            }
            if let panel {
                NowPlayingPanelButton(panel: panel)
            }
            BarPlayGroup(player: player)
        }
    }
}

/// The regular-width bar's row: its controls leading, then the item, a recording's scrubber line,
/// a list's shuffle and repeat, and Close Player. Shuffle and repeat leave first when the bar runs
/// out of room, then the scrubber, so every button stays on screen at any width and text size.
/// The full player, its Up Next, and the Now Playing panel keep all three.
private struct RegularBarRow: View {
    let player: PlayerModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            RegularBarLayout(player: player, fit: .full)
            RegularBarLayout(player: player, fit: .withoutShuffleAndRepeat)
            RegularBarLayout(player: player, fit: .withoutScrubber)
        }
    }
}

/// One layout of the regular-width bar's row, by what `fit` leaves out. The title and scrubber
/// report their least widths as their ideal, so a fit check counts only what they need.
private struct RegularBarLayout: View {
    /// What the row leaves out to fit, from the most it shows to the least.
    enum Fit {
        case full
        case withoutShuffleAndRepeat
        case withoutScrubber
    }

    let player: PlayerModel
    let fit: Fit

    @Environment(\.nowPlayingPanel) private var panel
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
    @Environment(\.spacing) private var spacing
    /// The least width a recording's scrubber, its times included, keeps on the bar.
    @ScaledMetric(relativeTo: .caption) private var scrubberMinWidth = PlayerBar.scrubberMinWidth

    var body: some View {
        let showsScrubber = showsScrubber
        HStack(spacing: 4) {
            BarPlayGroup(player: player)
            PlayerBarItem(player: player, fills: !showsScrubber)
                // Sized ahead of the scrubber, which keeps its least width, so the row never grows
                // past the width the fit check measured.
                .layoutPriority(1)
            if player.item?.kind == .recording, player.loops.isRepeating, let name = player.loops.selectedName {
                RepeatBadge(player: player, name: name)
            }
            if showsScrubber {
                TransportScrubber(audio: player.audio, timesBeside: true)
                    .frame(minWidth: scrubberMinWidth, idealWidth: scrubberMinWidth, maxWidth: .infinity)
                    .padding(.horizontal, spacing.stackGap)
            }
            if fit == .full, let playback, PlayerBar.offersShuffleAndRepeat(playback) {
                // At the size of previous and next, which stop growing at the default text
                // size, so play stays the bar's largest playback control.
                Group {
                    ShuffleToggle(playback: playback, scale: .small)
                    RepeatToggle(playback: playback, scale: .small)
                }
                .dynamicTypeSize(...DynamicTypeSize.large)
            }
            if let panel {
                NowPlayingPanelButton(panel: panel)
            }
            PlayerBar.closeButton(player)
        }
    }

    /// Whether the row draws a recording's scrubber line: when `fit` leaves room for it, while
    /// the recording's audio is there to scrub.
    private var showsScrubber: Bool {
        fit != .withoutScrubber && player.item?.kind == .recording
            && RecordingPlayerText.status(
                player.recordingAudio, hasFailed: player.audio.hasFailed, offline: session?.isOffline == true) == nil
    }
}

/// Play and pause, or Stop and Play for a link in its embed, with previous and next beside it
/// while a list or tune page plays, on every iPhone and iPad bar. Previous and next stay in
/// place, disabled where the queue has nowhere to go, so play never moves.
private struct BarPlayGroup: View {
    let player: PlayerModel

    @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?

    var body: some View {
        let skips = QueueSkips(playback)
        let previous = PlayerBar.previousItem(playback)
        let next = PlayerBar.nextItem(playback)
        Group {
            if player.playsInBar || player.playsInEmbed {
                PlayerPlayButton(
                    player: player, onPrevious: previous, onNext: next, canGoPrevious: skips.previous,
                    canGoNext: skips.next)
            } else if previous != nil {
                Transport(
                    isPlaying: false, size: .inline, sides: .hidden, onPlayPause: nil, onPrevious: previous,
                    onNext: next, canGoPrevious: skips.previous, canGoNext: skips.next)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
    }
}

/// The bar's item, which a tap opens: its glyph, title, and lines. `fills` false keeps the title
/// to its own width, so a scrubber beside it takes the rest.
private struct PlayerBarItem: View {
    let player: PlayerModel
    let fills: Bool

    @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
    /// The least width the title keeps before shuffle and repeat leave the bar.
    @ScaledMetric(relativeTo: .subheadline) private var titleMinWidth = PlayerBar.titleMinWidth

    var body: some View {
        PlayerItemButton(player: player) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(PlayerBar.title(player, playback))
                        .contentMask()
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    if let detail = PlayerBar.detailLine(player, playback) {
                        Text(detail)
                            .contentMask()
                            .font(.caption)
                            .foregroundStyle(.textSecondary)
                            .lineLimit(1)
                    }
                    if let failure = player.failure {
                        PlayerFailureText(failure).lineLimit(1)
                    }
                }
                .frame(maxWidth: fills ? .infinity : nil, minHeight: minimumTapTarget, alignment: .leading)
                if player.item?.kind == .recording {
                    SettingsBadge(speedPercent: player.speedPercent, pitchCents: player.pitchCents)
                }
            }
        }
        .frame(idealWidth: titleMinWidth)
    }
}

/// The player's item, which a tap opens: the Now Playing panel's open or close where it fits,
/// otherwise the full player, or the recording page for playback that page started. An item
/// with nothing to open, see ``PlayerBar/canOpen(_:panel:)``, takes no press and is not read as a
/// button.
struct PlayerItemButton<Label: View>: View {
    let player: PlayerModel
    @ViewBuilder let label: Label

    @Environment(\.openRecordingPage) private var openRecordingPage
    @Environment(\.nowPlayingPanel) private var panel
    @Environment(\.playerWindow) private var window
    @Environment(\.playerZoom) private var zoom
    @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?

    var body: some View {
        // Always a button, so the title keeps its identity while a link decides how to play.
        let canOpen = PlayerBar.canOpen(player, panel: panel)
        let togglesPanel = canOpen && PlayerBar.togglesPanel(player, panel: panel)
        Button {
            guard canOpen else { return }
            PlayerBar.openItem(player, panel: panel, window: window, recordingPage: openRecordingPage)
        } label: {
            label.contentShape(.rect)
        }
        .zoomSource(id: PlayerBar.zoomSourceID, in: zoom)
        .buttonStyle(.labelOnly)
        .foregroundStyle(.textPrimary)
        .allowsHitTesting(canOpen)
        .accessibilityLabel(PlayerBar.showLabel(player, playback: playback, opens: canOpen && !togglesPanel))
        .accessibilityValue(togglesPanel ? NowPlayingPanelText.value(isOpen: panel?.isOpen == true) : "")
        // Voice Control takes the title people see, as well as the spoken name's lead.
        .accessibilityInputLabels([PlayerBar.title(player, playback), PlayerBar.show])
        .accessibilityRemoveTraits(canOpen ? [] : .isButton)
    }
}

/// Opens and closes the Now Playing panel, drawn on while it is open, at the glyph `scale` of
/// the bar it sits in.
struct NowPlayingPanelButton: View {
    let panel: NowPlayingPanelToggle
    var scale: Image.Scale = .large

    var body: some View {
        TransportToggle(
            NowPlayingPanelText.name, symbol: NowPlayingPanelText.symbol, isOn: panel.isOpen,
            value: NowPlayingPanelText.value(isOpen: panel.isOpen), scale: scale, action: panel.toggle)
    }
}

/// Unloads the player: the bar's close control.
struct PlayerCloseButton: View {
    let player: PlayerModel

    @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?

    var body: some View {
        Button(PlayerBar.close, systemImage: "xmark") { PlayerBar.closePlayer(player, playback) }
            .help(PlayerBar.close)
    }
}

/// The iPhone accessory eases in when it first shows: a spring that scales it up, or a fade
/// under Reduce Motion. A scale shows inside the tab bar's accessory, which hosts the content and
/// owns its position. A host that brings the bar in with a motion of its own turns this off with
/// ``EnvironmentValues/playerBarRises``.
private struct AccessoryRise: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playerBarRises) private var rises
    @State private var risen = false

    private var motion: PhoneMotion { .resolve(reduceMotion: reduceMotion) }

    func body(content: Content) -> some View {
        if rises { rising(content) } else { content }
    }

    private func rising(_ content: Content) -> some View {
        content
            .scaleEffect(risen || motion != .full ? 1 : 0.92)
            .opacity(risen || motion == .none ? 1 : 0)
            .onAppear {
                guard let animation = motion.animation(Motion.spring) else { return }
                withAnimation(animation) { risen = true }
            }
    }
}

extension EnvironmentValues {
    /// Whether the player's bar eases in by itself when it first shows. Off where its host
    /// brings it in.
    @Entry var playerBarRises = true
}

/// Which of previous and next move the playing list or tune page. Every control that skips
/// through the queue, a button, a menu command, or a swipe, offers each only when this says so.
struct QueueSkips: Equatable {
    let previous: Bool
    let next: Bool

    init(previous: Bool, next: Bool) {
        self.previous = previous
        self.next = next
    }

    /// What `playback` offers now; neither while nothing plays.
    @MainActor init(_ playback: PlaybackQueue?) {
        previous = playback?.canGoPrevious ?? false
        next = playback?.canGoNext ?? false
    }
}
