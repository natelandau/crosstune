import CrosstuneDesign
import SwiftUI

/// Loop mode's stage, in Listen's place while the Loops tool has it open: the whole recording
/// over the zoomed waveform, which says how to make a loop while the recording has none. The
/// zoom control sits over the waveform's corner unless the window is short.
struct LoopEditingStage: View {
    let model: PracticeModel
    let peaks: ShownPeaks?
    let disabledReason: String?
    var waveformFocus: AccessibilityFocusState<Bool>.Binding
    /// Whether the loops tip has the screen. It sits over the stage's top, so it changes no
    /// height on the page and the transport and tools hold still as it comes and goes.
    let showsLoopsTip: Bool

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // The same gap as between Listen's scrubber and its loop marks, so loop mode takes as
        // little more height than Listen as it can.
        VStack(spacing: ListenStage.marksGap) {
            OverviewStrip(source: model, peaks: peaks)
                .dimmedWhenDisabled(disabledReason != nil)
                .loopModeStep(.waveform)
            PracticeWaveform(model: model, peaks: peaks, accessibilityFocus: waveformFocus)
                .dimmedWhenDisabled(disabledReason != nil)
                .fillsPlayerStage()
                .modifier(GrowsIntoZoomedView(model: model))
                // The stage's parts read the arrival from the environment, which reaches them
                // here. The readout below the stage does not get it, so its transition applies
                // the controls step itself: see `LoopModeMotion.controlsTransition`.
                .overlay(alignment: .top) {
                    if !model.hasLoops, disabledReason == nil {
                        LoopsTipLine()
                            .loopModeStep(.controls)
                    }
                }
        }
        // One stack over the stage, so the loops tip ends above the zoom control in the
        // waveform's corner. Outside the dimming, so the zoom keeps its strength beside a blocked
        // wave.
        .overlay {
            VStack(spacing: 0) {
                #if os(iOS)
                    if showsLoopsTip {
                        loopsTip
                            // Offered the stage's height first, less the zoom control's.
                            .layoutPriority(1)
                            .transition(.opacity)
                    }
                #endif
                Spacer(minLength: 0)
                if !LoopEditingReadout.zoomBesideTimes(verticalSizeClass) {
                    WaveformOverlay(model: model, disabledReason: disabledReason)
                        .loopModeStep(.controls)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    #if os(iOS)
        /// A stage too short for the card, as in a short window or at a large text size, scrolls
        /// the card inside it rather than letting it run over the controls below.
        private var loopsTip: some View {
            ViewThatFits(in: .vertical) {
                AppTipView(tip: LoopsTip())
                ScrollView {
                    AppTipView(tip: LoopsTip())
                }
                .scrollBounceBehavior(.basedOnSize)
                .clipShape(.rect(cornerRadius: ControlMetrics.containerRadius))
            }
        }
    #endif
}

/// How to make a loop, over the top of an empty waveform. Presses pass through to the waveform,
/// which the line asks the person to scroll.
private struct LoopsTipLine: View {
    var body: some View {
        Text(LoopsTip.line)
            #if os(macOS)
                .font(MacStyle.secondary)
            #else
                .font(.platform(.footnote))
            #endif
            .foregroundStyle(.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .waveformBacking()
            .padding(8)
            .allowsHitTesting(false)
    }
}

/// Loop mode's controls under the stage: the loop's times, then the row that switches, makes,
/// and deletes loops, with Done to go back to Listen. Where the width allows, both sit in one
/// row. Under them, on the Mac, the tune's parts as names while a name field is open.
struct LoopEditingReadout: View {
    let model: PracticeModel
    let disabledReason: String?
    /// Counts the loops tip's showings, each of which pulses New Loop.
    let newLoopPulses: Int
    /// Delete Loop removed the selected loop and turned off under the focus.
    let onDeleted: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.spacing) private var spacing

    /// A short window leaves the zoomed waveform at its floor, so the zoom control moves beside
    /// the times, as in Trim and Split, rather than covering the bars.
    static func zoomBesideTimes(_ verticalSizeClass: UserInterfaceSizeClass?) -> Bool {
        verticalSizeClass == .compact
    }

    var body: some View {
        VStack(spacing: spacing.stackGap) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: spacing(12)) {
                    LoopSwitcher(model: model, disabledReason: disabledReason)
                    times(spread: false)
                        .fixedSize()
                    buttons
                }
                VStack(spacing: spacing.stackGap) {
                    times(spread: true)
                    // In one line while it fits, the switcher over the buttons when the words
                    // outgrow the width.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: spacing(8)) {
                            LoopSwitcher(model: model, disabledReason: disabledReason)
                            buttons
                        }
                        VStack(spacing: spacing(8)) {
                            LoopSwitcher(model: model, disabledReason: disabledReason)
                            HStack(spacing: spacing(8)) { buttons }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            #if os(macOS)
                LoopSuggestions(model: model, id: model.renaming)
            #endif
        }
    }

    @ViewBuilder private func times(spread: Bool) -> some View {
        if Self.zoomBesideTimes(verticalSizeClass) {
            ZoomControl(
                model, aroundReadouts: { LoopTimesRow(model: model, disabledReason: disabledReason, spread: spread) }
            )
            .disabled(disabledReason != nil)
        } else {
            LoopTimesRow(model: model, disabledReason: disabledReason, spread: spread)
        }
    }

    @ViewBuilder private var buttons: some View {
        NewLoopButton(model: model, disabledReason: disabledReason)
            .attentionPulse(trigger: newLoopPulses, repeats: LoopsTip.pulseRepeats)
        if model.hasLoops {
            DeleteLoopButton(model: model, disabledReason: disabledReason, onDeleted: onDeleted)
        }
        Button(PracticeText.done, action: model.leaveLoopEditing)
            .buttonStyle(.tinted)
            .controlSize(.small)
            .fixedSize()
    }
}

/// The selected loop's start, length, and end, or the playhead's time with none selected, or why
/// the screen cannot be used yet. `spread` sets the three times at the row's ends and middle.
private struct LoopTimesRow: View {
    let model: PracticeModel
    let disabledReason: String?
    let spread: Bool

    @Environment(\.spacing) private var spacing

    var body: some View {
        if let disabledReason {
            Text(disabledReason)
                .font(.platform(.subheadline).weight(.semibold))
                .foregroundStyle(.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity)
        } else if let times = model.selectedLoopTimes {
            HStack(spacing: spacing(12)) {
                time(times.startMs)
                if spread { Spacer(minLength: 0) }
                time(times.lengthMs)
                if spread { Spacer(minLength: 0) }
                time(times.endMs)
            }
            .modifier(TimesStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                PracticeText.loopTimes(
                    start: RecordingScreenText.preciseTime(milliseconds: times.startMs),
                    length: RecordingScreenText.preciseTime(milliseconds: times.lengthMs),
                    end: RecordingScreenText.preciseTime(milliseconds: times.endMs)))
        } else {
            // The waveform reads the playhead's time to VoiceOver.
            TimelineView(
                .animation(minimumInterval: 0.1, paused: !model.isPlaying && model.momentumScroll == nil)
            ) { _ in
                time(Int64(model.shownCenterMs(at: model.clock())))
            }
            .modifier(TimesStyle())
            .accessibilityHidden(true)
        }
    }

    private func time(_ milliseconds: Int64) -> Text {
        Text(RecordingScreenText.preciseTime(milliseconds: milliseconds))
    }
}

/// Listen's times' look, so the times row reads as the same row in both.
private struct TimesStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            #if os(macOS)
                .font(MacStyle.secondary)
            #else
                .font(.caption.weight(.semibold))
            #endif
            .monospacedDigit()
            .foregroundStyle(.textSecondary)
    }
}

/// New Loop: an icon button beside Delete Loop, or a filled button with its name while the
/// recording has no loops. Its own view, so the playback tick redraws it and not the row.
private struct NewLoopButton: View {
    let model: PracticeModel
    let disabledReason: String?

    @Environment(\.spacing) private var spacing

    var body: some View {
        let state = model.newLoopButton
        // While the screen is blocked, its own status says why.
        let tooltip = disabledReason == nil ? state.tooltip : PracticeText.newLoop
        let hasLoops = model.hasLoops
        let button = Button(action: model.pressNewLoop) {
            // An explicit row, because a Label stacks its icon over its title at accessibility
            // sizes.
            HStack(spacing: spacing(6)) {
                Image(systemName: "plus")
                if !hasLoops {
                    Text(PracticeText.newLoop)
                }
            }
        }
        .disabled(!state.canPress || disabledReason != nil)
        .accessibilityLabel(PracticeText.newLoop)
        .accessibilityHint(state.reason ?? "", isEnabled: state.reason != nil)
        Group {
            if hasLoops {
                button.buttonStyle(.icon(.circled))
            } else {
                button
                    .buttonStyle(.filled)
                    .fixedSize()
            }
        }
        .controlSize(.small)
        .help(tooltip)
    }
}

/// Delete Loop: removes the selected loop, off while none is selected.
private struct DeleteLoopButton: View {
    let model: PracticeModel
    let disabledReason: String?
    let onDeleted: () -> Void

    var body: some View {
        Button(role: .destructive, action: delete) {
            Label(PracticeText.deleteLoop, systemImage: "trash")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.icon(.circled))
        .controlSize(.small)
        .disabled(model.selectedID == nil || !model.isLoaded || disabledReason != nil)
        .help(PracticeText.deleteLoop)
    }

    private func delete() {
        if model.deleteSelected() { onDeleted() }
    }
}

#if os(iOS)
    /// The bar that holds an open loop name field in a short window, on the keyboard.
    struct LoopNameBarInset: ViewModifier {
        let model: PracticeModel

        @Environment(\.verticalSizeClass) private var verticalSizeClass
        @Environment(\.colorScheme) private var colorScheme

        func body(content: Content) -> some View {
            // Outside the page, which lets the keyboard cover it, so the bar sits on the keyboard.
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                if model.isEditingLoops, LoopNameField.opensInBar(verticalSizeClass: verticalSizeClass),
                    let id = model.renaming, let row = model.rowsByID[id]
                {
                    LoopNameBar(model: model, id: id, color: Palette.loop(row.color, scheme: colorScheme))
                }
            }
        }
    }
#endif

/// A loop's menu, from a long press or a right-click on the loop: Rename and Delete Loop.
struct LoopMenu: View {
    let model: PracticeModel
    let id: String

    var body: some View {
        Button(PracticeText.rename, systemImage: "pencil") {
            model.renameFromMenu(id)
        }
        Button(PracticeText.deleteLoop, systemImage: "trash", role: .destructive) {
            model.deleteLoop(id)
        }
    }
}

// MARK: Motion

/// Loop mode's arrival and departure. Loop mode's stage and controls take ``transition``, and
/// their parts read how far it has run, so they move in order: the waveform grows into the
/// zoomed view and the whole-recording strip fades in, then the times and the loop row rise into
/// place. Leaving runs the same steps backward. Under Reduce Motion every part only fades.
enum LoopModeMotion {
    /// A part of loop mode, in the order it arrives.
    enum Step {
        case waveform, controls
    }

    /// The change between Listen and loop mode, `arriving` in loop mode or leaving it.
    static func animation(arriving: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion { return Motion.reducedFade }
        return arriving ? Motion.entrance : Motion.exit
    }

    /// The transition loop mode's stage takes as it comes and goes with it.
    @MainActor static var transition: AnyTransition {
        .modifier(active: LoopModeArrival(progress: 0), identity: LoopModeArrival(progress: 1))
    }

    /// The transition loop mode's controls under the stage take: the controls step's fade and
    /// rise, applied by the transition itself.
    @MainActor static var controlsTransition: AnyTransition {
        .modifier(
            active: LoopModeArrival(progress: 0, step: .controls),
            identity: LoopModeArrival(progress: 1, step: .controls))
    }

    /// How far each step's start trails the one before it, as a share of the whole change.
    static let stepOffset = Motion.stagger / Motion.entranceDuration

    /// How far `step` has run, 0 to 1, when the change as a whole has run `progress`.
    static func progress(of step: Step, at progress: Double) -> Double {
        let (start, end) = step == .waveform ? (0, 1 - stepOffset) : (stepOffset, 1)
        return min(max((progress - start) / (end - start), 0), 1)
    }

    /// Where the zoomed waveform grows from: the stretch of the whole recording it shows.
    struct Growth: Equatable {
        /// The zoomed view's width at the start, as a share of its full width.
        let startScale: Double
        /// The point that holds still as it grows, as a share of its width.
        let anchor: Double

        /// No growth, for a waveform with no zoomed view yet.
        static let none = Growth(startScale: 1, anchor: 0.5)

        /// The growth of a zoomed view from `startMs` to `endMs` of a recording `lengthMs` long,
        /// so it starts over the stretch it shows on the whole recording.
        init(startMs: Double, endMs: Double, lengthMs: Double) {
            guard lengthMs > 0, endMs > startMs else {
                self = .none
                return
            }
            let scale = min(1, (endMs - startMs) / lengthMs)
            // A scale about `anchor` takes a point x to anchor + scale * (x - anchor); the view's
            // left edge lands on the stretch's start when anchor * (1 - scale) is that start.
            let start = min(max(startMs / lengthMs, 0), 1 - scale)
            self.init(startScale: scale, anchor: scale < 1 ? start / (1 - scale) : 0.5)
        }

        init(startScale: Double, anchor: Double) {
            self.startScale = startScale
            self.anchor = anchor
        }
    }
}

extension EnvironmentValues {
    /// How far loop mode has arrived, 0 to 1; 1 while it is not coming or going.
    @Entry var loopModeArrival: Double = 1
}

/// Hands how far loop mode has arrived to its parts, a frame at a time, and moves the whole
/// part in `step` when one is given.
@Animatable
private struct LoopModeArrival: ViewModifier {
    var progress: Double
    @AnimatableIgnored var step: LoopModeMotion.Step?

    @AnimatableIgnored @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let step {
            content
                .modifier(LoopModeStepMotion(step: step, arrival: progress, reduceMotion: reduceMotion))
                .environment(\.loopModeArrival, progress)
        } else {
            content.environment(\.loopModeArrival, progress)
        }
    }
}

extension View {
    /// Moves this part of loop mode in its `step`: it fades in, and the controls also rise into
    /// place.
    fileprivate func loopModeStep(_ step: LoopModeMotion.Step) -> some View {
        modifier(LoopModeStepEffect(step: step))
    }
}

private struct LoopModeStepEffect: ViewModifier {
    let step: LoopModeMotion.Step

    @Environment(\.loopModeArrival) private var arrival
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.modifier(LoopModeStepMotion(step: step, arrival: arrival, reduceMotion: reduceMotion))
    }
}

/// A part's fade, and for the controls their rise, when loop mode has arrived `arrival`.
private struct LoopModeStepMotion: ViewModifier {
    let step: LoopModeMotion.Step
    let arrival: Double
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let shown = reduceMotion ? arrival : LoopModeMotion.progress(of: step, at: arrival)
        content
            .opacity(shown)
            .offset(y: step == .controls && !reduceMotion ? (1 - shown) * Motion.controlRise : 0)
    }
}

/// Grows the zoomed waveform out of the stretch it shows on the whole recording as loop mode
/// arrives, and back into it as loop mode leaves.
private struct GrowsIntoZoomedView: ViewModifier {
    let model: PracticeModel

    @Environment(\.loopModeArrival) private var arrival
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shown = reduceMotion ? arrival : LoopModeMotion.progress(of: .waveform, at: arrival)
        // Reads the growth only while loop mode comes or goes, so a later change of it never
        // redraws this at rest.
        let from: LoopModeMotion.Growth = reduceMotion || arrival >= 1 ? .none : model.loopModeGrowth
        content
            .scaleEffect(
                x: from.startScale + (1 - from.startScale) * shown, y: 1, anchor: UnitPoint(x: from.anchor, y: 0.5)
            )
            .opacity(shown)
    }

}
