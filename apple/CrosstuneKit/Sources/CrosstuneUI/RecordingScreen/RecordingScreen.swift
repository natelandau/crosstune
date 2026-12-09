import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneAuth
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// Where the recording page goes: the trim and split editors, its only screens of their own.
enum RecordingRoute: Hashable, Identifiable {
    case trim
    case split

    var id: Self { self }
}

/// A recording's player on its page: Listen, or loop editing in its place. It shows the
/// recording it is given, whatever the player holds: live playback while the player holds it,
/// and otherwise the row's timeline with the model's own playhead, where Play loads it.
struct RecordingScreen: View {
    let practice: PracticeModel
    let rows: ScreenRows
    let peaks: ShownPeaks?
    /// Why the page's last write did not land, or why the trim editor gave way.
    let notice: String?
    /// Why the player cannot be used now, as for a recording the plan holds back.
    let blockedReason: String?
    /// Escape with no name field open and no loop selected.
    let onClose: () -> Void

    @Environment(RecordingTransferActions.self) private var transfers: RecordingTransferActions?
    /// Whether the screen itself holds the keyboard, as it does when no control does.
    @FocusState private var screenFocused: Bool
    @AccessibilityFocusState private var waveformFocused: Bool
    /// This copy of the practice views, which a shell built for a new width replaces.
    @State private var views = UUID()

    /// The narrowest the player lays out its waveform and controls.
    nonisolated static let minimumWidth: CGFloat = 480

    init(
        practice: PracticeModel, rows: ScreenRows, peaks: ShownPeaks?, notice: String? = nil,
        blockedReason: String? = nil, onClose: @escaping () -> Void = {}
    ) {
        self.practice = practice
        self.rows = rows
        self.peaks = peaks
        self.notice = notice
        self.blockedReason = blockedReason
        self.onClose = onClose
    }

    var body: some View {
        let disabledReason = blockedReason ?? screenUnavailableReason
        PracticePlayer(
            model: practice, peaks: peaks, notice: notice, disabledReason: disabledReason,
            waveformFocus: $waveformFocused, focusScreen: { screenFocused = true }, onDeleted: focusWaveform
        )
        .keySurface($screenFocused)
        .modifier(
            PracticeKeys(
                model: practice, isBlocked: disabledReason != nil, onDeleted: focusWaveform, onClose: onClose)
        )
        .environment(\.practiceViews, views)
        // The page owns the visit; the player only shows and hides its panel.
        .onAppear { practice.showPanel(in: views) }
        .onDisappear { practice.leave(from: views) }
    }

    /// The loop a delete removed is gone from under the focus, so focus goes to the waveform rather
    /// than to nothing.
    private func focusWaveform() {
        screenFocused = true
        waveformFocused = true
    }

    private var screenUnavailableReason: String? {
        RecordingScreenText.screenUnavailableReason(
            file: rows.file, downloading: transfers?.isDownloading(rows.recording.id) == true)
    }
}

/// The recording page's player: Listen, or loop editing in its place while the Loops tool has
/// it open. Only the stage, the readout, and the Repeating line change between them, so the
/// transport and the tool row stay as they are.
struct PracticePlayer: View {
    let model: PracticeModel
    let peaks: ShownPeaks?
    /// Why the page's last write did not land, or why the trim editor gave way.
    let notice: String?
    /// Why the player cannot be used now, as for a recording the plan holds back.
    let disabledReason: String?
    var waveformFocus: AccessibilityFocusState<Bool>.Binding
    /// Moves focus to the screen, for when the player goes unavailable under a focused tool.
    let focusScreen: () -> Void
    /// The main button deleted the selected loop and turned into New Loop under the focus.
    let onDeleted: () -> Void

    #if os(iOS)
        /// Where a tool panel's sheet zooms out of its tool's button.
        @Namespace private var toolZoom
    #endif

    var body: some View {
        let layout = PlayerLayout {
            PlayerNotices(model: model, notice: notice, disabledReason: disabledReason)
        } stage: {
            if model.isEditingLoops {
                LoopEditingStage(
                    model: model, peaks: peaks, disabledReason: disabledReason, waveformFocus: waveformFocus)
            } else {
                ListenStage(model: model, peaks: peaks, disabledReason: disabledReason)
            }
        } readout: {
            if model.isEditingLoops {
                LoopEditingReadout(model: model, disabledReason: disabledReason, onDeleted: onDeleted)
            } else {
                ListenTimes(model: model, disabledReason: disabledReason)
            }
        } repeating: {
            if !model.isEditingLoops {
                ListenRepeating(model: model, disabledReason: disabledReason)
            }
        } transport: {
            PracticeControls(model: model, disabledReason: disabledReason)
        } tools: {
            #if os(iOS)
                PracticeToolRow(
                    model: model, isAvailable: disabledReason == nil, zoom: toolZoom, focusOutside: focusScreen)
            #else
                PracticeToolRow(model: model, isAvailable: disabledReason == nil, focusOutside: focusScreen)
            #endif
        }
        #if os(iOS)
            layout
                .modifier(LoopNameBarInset(model: model))
                // Above the layout, which moves the tool row as the page's room changes.
                .toolPanelSheet(model: model, zoom: toolZoom)
        #else
            layout
        #endif
    }
}

extension EnvironmentValues {
    /// The copy of the practice views a control sits in, nil outside them.
    @Entry var practiceViews: UUID?
}

/// What sits above the player's waveform: why the last write failed or the audio cannot play,
/// and while the recording is the loaded one, the list's controls.
struct PlayerNotices: View {
    let model: PracticeModel
    let notice: String?
    let disabledReason: String?

    @Environment(\.spacing) private var spacing
    @Environment(AccountSession.self) private var session: AccountSession?
    @Environment(ListPlayback.self) private var listPlayback: ListPlayback?

    /// Whether the list's own controls show: while a list plays and the page shows the
    /// recording the player holds.
    static func showsListControls(_ model: PracticeModel, listPlayback: ListPlayback?) -> Bool {
        model.isCurrent && listPlayback?.isActive == true
    }

    var body: some View {
        let player = model.player
        let showsListControls = Self.showsListControls(model, listPlayback: listPlayback)
        let failure = (model.isCurrent ? player.failure : nil) ?? notice ?? model.failure
        let status =
            disabledReason == nil && model.isCurrent
            ? RecordingPlayerText.status(
                player.recordingAudio, hasFailed: player.audio.hasFailed, offline: session?.isOffline == true)
            : nil
        // Nothing at all while there is nothing to say, so the page keeps no gap for it.
        if failure != nil || status != nil || showsListControls {
            VStack(spacing: spacing.stackGap) {
                if failure != nil || status != nil {
                    VStack(spacing: spacing.stackGap) {
                        if let failure {
                            PlayerFailureText(failure)
                        }
                        if let status {
                            RecordingPlayerStatus(player: player, message: status)
                        }
                    }
                    .playerNotice()
                }
                if showsListControls, let listPlayback {
                    PlaylistControls(playback: listPlayback)
                }
            }
            .controlsColumn()
        }
    }
}
