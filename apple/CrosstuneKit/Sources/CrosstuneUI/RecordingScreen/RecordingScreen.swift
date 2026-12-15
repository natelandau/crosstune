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

/// The recording page's player: Listen, or loop mode in its place while the Loops tool has it
/// open. Only the stage, the readout, and the Repeating line change between them, so the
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

    @Environment(\.spacing) private var spacing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether the recording has played since the page opened, which the loops tip waits for.
    @State private var hasPlayed = false
    @State private var loopsTip = TipPresence.hidden
    /// Counts the loops tip's showings, each of which pulses New Loop.
    @State private var newLoopPulses = 0
    #if os(iOS)
        /// Where a tool panel's sheet zooms out of its tool's button.
        @Namespace private var toolZoom
    #endif

    /// Whether loop mode keeps the tool row where Listen has it. On touch, people find the tools
    /// by where they sit. On the Mac the tools may move down, so the zoomed waveform keeps its
    /// own height.
    #if os(iOS)
        static let holdsToolsInLoopMode = true
    #else
        static let holdsToolsInLoopMode = false
    #endif

    var body: some View {
        let layout = PlayerLayout(replacesMainStage: Self.holdsToolsInLoopMode && model.isEditingLoops) {
            PlayerNotices(model: model, notice: notice, disabledReason: disabledReason)
        } stage: {
            PlayerModeLayers(showsLoopMode: model.isEditingLoops) {
                if model.isEditingLoops {
                    LoopEditingStage(
                        model: model, peaks: peaks, disabledReason: disabledReason, waveformFocus: waveformFocus,
                        showsLoopsTip: loopsTip.isShown
                    )
                    // As on the web, the tip waits until the recording has played on the page, so
                    // the person knows the player, and has a loop. With no loop, the empty
                    // waveform's line already says the same.
                    .claimsTip(LoopsTip(), presence: $loopsTip, when: hasPlayed && model.hasLoops)
                    .onChange(of: loopsTip) { if loopsTip.isShown { newLoopPulses += 1 } }
                    .loopModeLayer()
                    .modeLayerTransition(LoopModeMotion.transition)
                } else {
                    // The times sit in the stage, outside the controls column, so they line up with
                    // the waveform's ends at every width.
                    VStack(spacing: spacing.stackGap) {
                        ListenStage(model: model, peaks: peaks, disabledReason: disabledReason)
                        ListenTimes(model: model, disabledReason: disabledReason)
                    }
                    .modeLayerTransition(.opacity)
                }
            }
        } readout: {
            // Loop mode's controls take the Repeating line's place, in one slot so they share it
            // while one fades out and the other in.
            PlayerModeLayers(showsLoopMode: model.isEditingLoops) {
                if model.isEditingLoops {
                    LoopEditingReadout(
                        model: model, disabledReason: disabledReason, newLoopPulses: newLoopPulses,
                        onDeleted: onDeleted
                    )
                    .loopModeLayer()
                    // Moved by the transition itself: a step that reads the arrival from the
                    // environment here stays at rest through the change.
                    .modeLayerTransition(LoopModeMotion.controlsTransition)
                } else {
                    ListenRepeating(model: model, disabledReason: disabledReason)
                        .modeLayerTransition(.opacity)
                }
            }
        } transport: {
            PracticeControls(model: model, disabledReason: disabledReason)
                // The first layout after a switch between Listen and loop mode places the
                // transport by the old mode's stale measured heights. Animated, that brief
                // misplacement shows as a bounce or a slide, so the transport jumps instead,
                // which also keeps Reduce Motion to a cross-fade.
                .animation(nil, value: model.isEditingLoops)
        } tools: {
            Group {
                #if os(iOS)
                    PracticeToolRow(
                        model: model, isAvailable: disabledReason == nil, zoom: toolZoom, focusOutside: focusScreen)
                #else
                    PracticeToolRow(model: model, isAvailable: disabledReason == nil, focusOutside: focusScreen)
                #endif
            }
            // Loops shows it is open the moment it is pressed, ahead of the change it starts.
            .animation(nil, value: model.isEditingLoops)
        }
        .animation(
            LoopModeMotion.animation(arriving: model.isEditingLoops, reduceMotion: reduceMotion),
            value: model.isEditingLoops
        )
        .modifier(FirstPlayWatch(model: model, hasPlayed: $hasPlayed))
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

/// Sets `hasPlayed` once the recording plays. A modifier of its own, so a play or a pause redraws
/// it and not the whole player.
private struct FirstPlayWatch: ViewModifier {
    let model: PracticeModel
    @Binding var hasPlayed: Bool

    func body(content: Content) -> some View {
        content.onChange(of: model.isPlaying, initial: true) { if model.isPlaying { hasPlayed = true } }
    }
}

/// Listen's and loop mode's versions of one part of the player, laid over each other and sized
/// by the one showing. The one leaving takes no room while it fades, so the page below holds
/// still through the change and its measured height is always the showing mode's.
private struct PlayerModeLayers: Layout {
    let showsLoopMode: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.filter(isShowing).reduce(CGSize.zero) { size, subview in
            let fit = subview.sizeThatFits(proposal)
            return CGSize(width: max(size.width, fit.width), height: max(size.height, fit.height))
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            let height =
                isShowing(subview)
                ? bounds.height : subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            subview.place(
                at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: height))
        }
    }

    private func isShowing(_ subview: LayoutSubview) -> Bool {
        subview[IsLoopModeLayer.self] == showsLoopMode
    }
}

private struct IsLoopModeLayer: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// Marks this as loop mode's version in ``PlayerModeLayers``.
    fileprivate func loopModeLayer() -> some View {
        layoutValue(key: IsLoopModeLayer.self, value: true)
    }

    /// Comes and goes with `transition` as one of ``PlayerModeLayers``' versions. The one
    /// leaving takes no taps and leaves VoiceOver while it fades, so a press on it cannot act
    /// on the mode just closed.
    fileprivate func modeLayerTransition(_ transition: AnyTransition) -> some View {
        self.transition(
            transition.combined(
                with: .modifier(
                    active: ModeLayerInteraction(isShowing: false), identity: ModeLayerInteraction(isShowing: true))))
    }
}

/// Lets a ``PlayerModeLayers`` version take taps and VoiceOver focus only while it shows.
private struct ModeLayerInteraction: ViewModifier {
    let isShowing: Bool

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(isShowing)
            .accessibilityHidden(!isShowing)
    }
}

extension EnvironmentValues {
    /// The copy of the practice views a control sits in, nil outside them.
    @Entry var practiceViews: UUID?
}

/// What sits above the player's waveform: why the last write failed or the audio cannot play.
struct PlayerNotices: View {
    let model: PracticeModel
    let notice: String?
    let disabledReason: String?

    @Environment(\.spacing) private var spacing
    @Environment(AccountSession.self) private var session: AccountSession?

    var body: some View {
        let player = model.player
        let failure = (model.isCurrent ? player.failure : nil) ?? notice ?? model.failure
        let status =
            disabledReason == nil && model.isCurrent
            ? RecordingPlayerText.status(
                player.recordingAudio, hasFailed: player.audio.hasFailed, offline: session?.isOffline == true)
            : nil
        // Nothing at all while there is nothing to say, so the page keeps no gap for it.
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
            .controlsColumn()
        }
    }
}
