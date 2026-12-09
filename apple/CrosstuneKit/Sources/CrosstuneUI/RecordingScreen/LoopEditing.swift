import CrosstuneDesign
import SwiftUI

/// Loop editing's stage, in Listen's place while the Loops tool has it open: the whole
/// recording over the zoomed waveform, with the zoom control over the waveform's corner unless
/// the window is short.
struct LoopEditingStage: View {
    let model: PracticeModel
    let peaks: ShownPeaks?
    let disabledReason: String?
    var waveformFocus: AccessibilityFocusState<Bool>.Binding

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        VStack(spacing: 12) {
            OverviewStrip(source: model, peaks: peaks)
                .dimmedWhenDisabled(disabledReason != nil)
            PracticeWaveform(model: model, peaks: peaks, accessibilityFocus: waveformFocus)
                .dimmedWhenDisabled(disabledReason != nil)
                .fillsPlayerStage()
                // Outside the dimming, so the zoom keeps its strength beside a blocked wave.
                .overlay(alignment: .bottomTrailing) {
                    if !LoopEditingReadout.zoomBesideReadout(verticalSizeClass) {
                        WaveformOverlay(model: model, disabledReason: disabledReason, showsReadout: false)
                    }
                }
        }
    }
}

/// Loop editing's readout: the playhead's time, the zoom control beside it in a short window,
/// and the row that makes, deletes, and switches loops, with Done to go back to Listen.
struct LoopEditingReadout: View {
    let model: PracticeModel
    let disabledReason: String?
    /// The main button deleted the selected loop and turned into New Loop under the focus.
    let onDeleted: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// A short window leaves the detail waveform at its floor, so the zoom control moves beside
    /// the readout, as in Trim and Split, rather than covering the bars.
    static func zoomBesideReadout(_ verticalSizeClass: UserInterfaceSizeClass?) -> Bool {
        verticalSizeClass == .compact
    }

    var body: some View {
        VStack(spacing: 12) {
            if Self.zoomBesideReadout(verticalSizeClass) {
                ZoomControl(
                    model,
                    aroundReadouts: {
                        PracticeReadout(model: model, disabledReason: disabledReason)
                            .frame(maxWidth: .infinity)
                    }
                )
                .disabled(disabledReason != nil)
            } else {
                PracticeReadout(model: model, disabledReason: disabledReason)
            }
            LoopEditingRow(model: model, disabledReason: disabledReason, onDeleted: onDeleted)
        }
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

/// Loop editing's row: the main button, the loop switcher, and Done. Under it, why the main
/// button cannot act, the loops tip on iOS, and the tune's parts as names while a name field is
/// open on the Mac.
struct LoopEditingRow: View {
    let model: PracticeModel
    let disabledReason: String?
    let onDeleted: () -> Void

    @Environment(\.spacing) private var spacing
    @State private var loopsTip = TipPresence.hidden
    /// Whether the recording has played while loop editing shows, which is when the tip applies.
    @State private var hasPlayed = false
    /// Counts the tip's showings, each of which pulses the main button.
    @State private var mainButtonPulses = 0

    var body: some View {
        VStack(spacing: spacing.stackGap) {
            // In one line while it fits, stacked when the labels outgrow the width.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: spacing(8)) { controls }
                VStack(spacing: spacing(8)) { controls }
            }
            .frame(maxWidth: .infinity)
            #if os(iOS)
                if loopsTip.isShown {
                    AppTipView(tip: LoopsTip())
                        .transition(.topEdgeCollapse)
                }
            #endif
            MainButtonReason(model: model, isBlocked: disabledReason != nil)
            #if os(macOS)
                LoopSuggestions(model: model, id: model.renaming)
            #endif
        }
        .onChange(of: model.isPlaying, initial: true) { if model.isPlaying { hasPlayed = true } }
        .claimsTip(LoopsTip(), presence: $loopsTip, when: hasPlayed)
        .onChange(of: loopsTip) { if loopsTip.isShown { mainButtonPulses += 1 } }
    }

    @ViewBuilder private var controls: some View {
        LoopMainButton(model: model, disabledReason: disabledReason, onDeleted: onDeleted)
            .attentionPulse(trigger: mainButtonPulses, repeats: Motion.newLoopPulseRepeats)
        LoopSwitcher(model: model, disabledReason: disabledReason)
        Button(PracticeText.done, action: model.leaveLoopEditing)
            .buttonStyle(.tinted)
            .controlSize(.small)
            .fixedSize()
    }
}

/// New Loop, or Delete Loop while the playhead is inside the selected loop. Its own view, so the
/// playback tick redraws it and not the row around it.
struct LoopMainButton: View {
    let model: PracticeModel
    let disabledReason: String?
    let onDeleted: () -> Void

    @Environment(\.spacing) private var spacing

    var body: some View {
        let state = model.mainButton
        let deletes = state.deletes
        let reason = state.reason
        Button(role: deletes ? .destructive : nil) {
            if model.pressMainButton() { onDeleted() }
        } label: {
            // An explicit row, because a Label stacks its icon over its title at accessibility sizes.
            // Both labels lay out, the other hidden, so the button keeps the wider one's width and
            // the row never restacks as the playhead crosses into the selected loop.
            ZStack {
                label(PracticeText.newLoop, systemImage: "plus")
                    .opacity(deletes ? 0 : 1)
                label(PracticeText.deleteLoop, systemImage: "trash")
                    .opacity(deletes ? 1 : 0)
            }
            .fixedSize()
        }
        .buttonStyle(.tinted)
        .controlSize(.small)
        .disabled(!state.canPress || disabledReason != nil)
        .accessibilityLabel(deletes ? PracticeText.deleteLoop : PracticeText.newLoop)
        .accessibilityHint(reason ?? "", isEnabled: reason != nil)
    }

    /// An explicit row, because a Label stacks its icon over its title at accessibility sizes.
    private func label(_ title: String, systemImage: String) -> some View {
        HStack(spacing: spacing(6)) {
            Image(systemName: systemImage)
            Text(title)
        }
    }
}

/// Why the main button cannot act, under the row, which a pointer or a glance cannot learn from
/// a disabled button. Its own view, so the playback tick redraws it and not the row. A space
/// holds the line's height while it is empty, so the row keeps its size.
struct MainButtonReason: View {
    let model: PracticeModel
    let isBlocked: Bool

    var body: some View {
        // Without audio, or while the screen is blocked, their own status says why.
        let reason = model.isLoaded && !isBlocked ? model.mainButton.reason : nil
        Text(reason ?? " ")
            .contentMask()
            #if os(macOS)
                .font(MacStyle.secondary)
            #else
                .font(.platform(.footnote))
            #endif
            .foregroundStyle(.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .reserved(shown: reason != nil)
    }
}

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
