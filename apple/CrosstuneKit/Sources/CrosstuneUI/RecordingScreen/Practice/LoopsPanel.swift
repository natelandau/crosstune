import CrosstuneDesign
import SwiftUI

/// The Loops mode: make a loop around the playhead, or delete the selected one. Why New loop is
/// off is its accessibility hint; on iOS it simply goes disabled, and the Mac also captions it.
/// While a name field is open, the tune's parts show as suggestions: in the panel on the Mac,
/// above the keyboard on iOS. The panel is the same height whatever it shows. With no audio to
/// play, whose status the screen shows, the controls are off, since the playhead has no place yet.
struct LoopsPanel: View {
    let model: PracticeModel
    /// Delete loop removed the selected loop, whose button goes disabled with it.
    let onDeleted: () -> Void

    @Environment(\.spacing) private var spacing
    @State private var loopsTip = TipPresence.hidden
    /// Whether the recording has played while the panel shows, which is when the tip applies.
    @State private var hasPlayed = false
    /// Counts the tip's showings, each of which pulses New loop.
    @State private var newLoopPulses = 0

    var body: some View {
        VStack(spacing: spacing.stackGap) {
            // Side by side while both fit, stacked when the labels outgrow the width.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: spacing(8)) { actions }
                VStack(spacing: spacing(8)) { actions }
            }
            .frame(maxWidth: .infinity)
            #if os(iOS)
                if loopsTip.isShown {
                    AppTipView(tip: LoopsTip())
                        .transition(.topEdgeCollapse)
                }
            #endif
            #if os(macOS)
                // With no audio yet the screen's own status says why, so no reason repeats it.
                let caption = Self.macCaption(
                    reason: model.isLoaded ? model.newLoopReason : nil, hasLoops: !model.loops.isEmpty)
                // A space holds the line's height while it is empty, so the panel keeps its size.
                Text(caption ?? " ")
                    .contentMask()
                    .font(MacStyle.secondary)
                    .foregroundStyle(.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .reserved(shown: caption != nil)
            #else
                Text(PracticeText.loopsEmptyHint)
                    .font(.platform(.footnote))
                    .foregroundStyle(.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .reserved(shown: model.loops.isEmpty)
            #endif
            #if os(macOS)
                LoopSuggestions(model: model, id: model.renaming)
            #endif
        }
        .onChange(of: model.isPlaying, initial: true) { if model.isPlaying { hasPlayed = true } }
        .claimsTip(LoopsTip(), presence: $loopsTip, when: hasPlayed)
        .onChange(of: loopsTip) { if loopsTip.isShown { newLoopPulses += 1 } }
    }

    #if os(macOS)
        /// The Mac's caption under the buttons: why New loop is off, which a pointer cannot learn
        /// from a disabled button, or the empty hint until there is a loop.
        nonisolated static func macCaption(reason: String?, hasLoops: Bool) -> String? {
            reason ?? (hasLoops ? nil : PracticeText.loopsEmptyHint)
        }
    #endif

    @ViewBuilder private var actions: some View {
        let reason = model.newLoopReason
        let canDelete = model.canDeleteSelected
        Button(action: model.newLoop) { label(PracticeText.newLoop, systemImage: "plus") }
            .buttonStyle(.tinted)
            .controlSize(.small)
            .disabled(reason != nil || !model.isLoaded)
            .accessibilityHint(reason ?? "", isEnabled: reason != nil)
            .attentionPulse(trigger: newLoopPulses, repeats: Motion.newLoopPulseRepeats)
        Button(role: .destructive) {
            if model.deleteSelected() { onDeleted() }
        } label: {
            label(PracticeText.deleteLoop, systemImage: "trash")
        }
        .buttonStyle(.tinted)
        .controlSize(.small)
        .disabled(!canDelete)
    }

    /// An explicit row, because a Label stacks its icon over its title at accessibility sizes.
    private func label(_ title: String, systemImage: String) -> some View {
        HStack(spacing: spacing(6)) {
            Image(systemName: systemImage).accessibilityHidden(true)
            Text(title)
        }
        .fixedSize()
    }
}
