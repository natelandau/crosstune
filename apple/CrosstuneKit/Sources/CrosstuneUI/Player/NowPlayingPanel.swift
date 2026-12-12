import CrosstuneDesign
import SwiftUI

/// The wide layouts' Now Playing panel as the player's bar sees it: whether the person left it
/// open, and the press that opens or closes it. A shell offers one only where the panel fits.
/// Equal by state and player, not by `setOpen`, which a shell makes anew each pass, so a new
/// toggle with the same state redraws nothing that reads it.
struct NowPlayingPanelToggle: Equatable {
    /// Whether the person left the panel open on this device.
    let isOpen: Bool
    /// The player the panel shows, which reports the panel opening.
    let player: PlayerModel
    /// Whether opening the panel shows it now. False while the Mac window has no room, where the
    /// system keeps it folded until the window grows.
    var showsOnOpen = true
    let setOpen: @MainActor (Bool) -> Void

    /// Opens the panel when it is closed, and closes it when it is open.
    @MainActor func toggle() {
        setOpen(!isOpen)
        if !isOpen && showsOnOpen { player.reportOpened(.panel) }
    }

    static func == (lhs: NowPlayingPanelToggle, rhs: NowPlayingPanelToggle) -> Bool {
        lhs.isOpen == rhs.isOpen && lhs.showsOnOpen == rhs.showsOnOpen && lhs.player === rhs.player
    }
}

extension EnvironmentValues {
    /// The Now Playing panel where it fits beside the page; nil where the bar opens the full
    /// player instead.
    @Entry var nowPlayingPanel: NowPlayingPanelToggle?
}

/// Words the Now Playing panel's controls show and say to VoiceOver.
enum NowPlayingPanelText {
    /// The panel's name, and the bar's panel button's: approved copy, shown as the button's tooltip.
    static let name = UpNextText.nowPlaying
    /// The panel button's glyph: a column at the window's trailing side.
    static let symbol = "sidebar.right"
    /// The panel's own control that hides it and leaves playback as it is.
    static let hide = "Hide Now Playing"

    /// What VoiceOver reads after the panel button's name.
    static func value(isOpen: Bool) -> String {
        isOpen ? "panel shown" : "panel hidden"
    }
}

/// A column beside the page on a regular-width iPad and the Mac, as music players have: the
/// playing item's title, what plays, Open Recording and the iPad's AirPlay, where the list or tune
/// is, and Up Next. It stays open across screens, the playing recording's own page included, until
/// the person hides it, and plays as recorded, so it holds no practice tools. Its stage scrolls
/// in a lazy list that can let go of its row, so the shell around it holds the one offscreen host
/// the embed plays on while the row is gone: `PlayerPresentations` on iPad, the inspector on the
/// Mac.
struct NowPlayingPanel: View {
    /// Where this device keeps whether the panel is open.
    static let storageKey = "nowPlayingPanel"

    /// Whether the panel shows in `window`, open as `isOpen` says: while anything is loaded or a
    /// list or tune moves between items, never while a trim or split screen takes the window.
    /// The recording page showing what plays keeps it, so the page never shifts as a list moves
    /// on.
    @MainActor static func isShown(
        isOpen: Bool, _ player: PlayerModel, _ playback: PlaybackQueue?, in window: UUID?
    ) -> Bool {
        guard isOpen, !player.editsRecording(in: window) else { return false }
        return player.isLoaded || playback?.isActive == true
    }

    /// Whether a column the system presents shows the panel: while it `shows` and the system has
    /// not folded it away, as `collapsed` says. Closing it while the window `hasRoom`, as the
    /// person does by dragging it shut or with Hide Inspector, closes it for good through
    /// `isOpen`. Closing it with no room is the system folding it for a narrow window: the
    /// person's choice stays, and the column comes back once the window has room again.
    @MainActor static func presentation(
        shows: Bool, isOpen: Binding<Bool>, collapsed: Binding<Bool>, hasRoom: Bool
    ) -> Binding<Bool> {
        Binding {
            shows && !collapsed.wrappedValue
        } set: { presented in
            if presented {
                collapsed.wrappedValue = false
                isOpen.wrappedValue = true
            } else if hasRoom {
                isOpen.wrappedValue = false
            } else {
                collapsed.wrappedValue = true
            }
        }
    }

    /// Answers a request to show the player in full in `window`, as a link makes as it starts,
    /// by opening `panel`, which shows what plays, so the phone's full player never shows where
    /// the panel fits.
    @MainActor static func answerFullPlayerRequest(
        _ player: PlayerModel, panel: NowPlayingPanelToggle?, in window: UUID?
    ) {
        guard let panel, player.showsExpanded(in: window) else { return }
        if !panel.isOpen { panel.setOpen(true) }
        player.isExpanded = false
    }

    let player: PlayerModel
    let stage: EmbedStage
    let onClose: @MainActor () -> Void

    @Environment(PlaybackQueue.self) private var playback: PlaybackQueue?
    @Environment(\.spacing) private var spacing
    #if os(macOS)
        @Environment(\.appearsActive) private var appearsActive
    #endif

    var body: some View {
        Group {
            // One container whether Up Next shows or not, so `upper` keeps its views, and the
            // embed and waveform their state, as the list's count crosses Up Next's threshold.
            if let playback {
                UpNext(playback: playback, showsItems: playback.offersUpNext) { upper }
                    #if os(iOS)
                        // Shuffle and repeat: the iPad's bar drops them when it runs out of
                        // room, and where the panel shows, the full player that also holds
                        // them never opens. The Mac's dock always holds them.
                        .upNextShuffleAndRepeat(playback)
                    #endif
            } else {
                ScrollView { upper }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .columnCloseBar(NowPlayingPanelText.hide, systemImage: NowPlayingPanelText.symbol, action: onClose) {
            closePlayerButton
        }
        .pageBackground()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(NowPlayingPanelText.name)
    }

    /// Close Player in the panel's top bar, which closes the panel with the player.
    private var closePlayerButton: some View {
        PlayerCloseButton(player: player).labelStyle(.iconOnly)
    }

    /// Everything above Up Next, which scrolls with it.
    private var upper: some View {
        VStack(spacing: spacing.sectionGap) {
            PlayingItemTitle(player: player, playback: playback)
            PlayingItemStage(
                player: player, stage: stage,
                // The shortest waveform the recording page draws, so Up Next keeps the room.
                waveformHeight: PracticeLayout.waveformFloor(isCompactHeight: true), prominence: prominence)
            // As the full player's bottom row.
            PlayingItemOpenRow(player: player) {
                #if os(iOS)
                    AudioRouteButton()
                #endif
            }
            if let playback, let source = playback.source {
                QueuePlaceLink(playback: playback, queueSource: source)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, spacing.sectionGap)
    }

    /// The window in use holds the embed over another window showing it.
    private var prominence: EmbedStage.Prominence {
        #if os(macOS)
            appearsActive ? .focused : .shown
        #else
            .shown
        #endif
    }
}
