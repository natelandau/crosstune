import CrosstuneAnalytics
import CrosstuneDesign
import SwiftUI
import TipKit

/// Where a tip is in showing: off screen, on screen, or leaving, while a list row that held it
/// waits for the tip to collapse before the row itself goes. The Mac shows no tip, so its
/// presence stays hidden.
enum TipPresence {
    case hidden, shown, leaving

    var isShown: Bool { self == .shown }
}

extension EnvironmentValues {
    /// Whether a screen may show a tip. False for screenshot captures over sample data, which
    /// show none.
    @Entry var tipsEnabled = true
}

/// A row's swipe actions as the swipe would show them, drawn for a tip that demonstrates the
/// swipe. Hidden from VoiceOver, which reaches the real actions through the row.
struct SwipeActionsPreview: View {
    let actions: [RowAction]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(actions.indices, id: \.self) { index in
                let action = actions[index]
                Image(systemName: action.systemImage)
                    .font(.platform(.body).weight(.semibold))
                    .foregroundStyle(Palette.onStatusStrong)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.color(action.swipeFill))
            }
        }
    }
}

#if os(iOS)
    /// A tip inline, on the shared tip card. In a stack, show it while its presence `isShown`, with
    /// the `.topEdgeCollapse` transition so the views below move with it. In a list, use
    /// ``AppTipListRow``.
    struct AppTipView: View {
        let tip: any AppTip

        var body: some View {
            let kind = type(of: tip)
            TipCard(systemImage: kind.systemImage, title: kind.title, message: kind.message) {
                tip.invalidate(reason: .tipClosed)
            }
        }
    }

    /// A tip in a list row. Show the row while `presence` is not hidden. A list moves its rows
    /// with an animation of its own, so a tip drawn while its row comes or goes would sit over
    /// the rows that move: the tip draws in only once its row has room, and collapses before its
    /// row leaves.
    struct AppTipListRow: View {
        let tip: any AppTip
        let presence: TipPresence

        @Environment(\.spacing) private var spacing

        var body: some View {
            AppTipView(tip: tip)
                .drawnInListOnceRoomIsMade(isShown: presence.isShown)
                .listRowInsets(EdgeInsets(top: spacing.stackGap, leading: 16, bottom: spacing.stackGap, trailing: 16))
                .plainListRow()
        }
    }

    extension View {
        /// Claims the screen for `tip` once TipKit says it can show and no other tip holds it, and
        /// lets go when it ends or leaves the screen, which ends it for good. Reports the tip shown
        /// and closed.
        /// - Parameter when: False where the tip has nothing to point at, such as an empty list.
        func claimsTip(_ tip: any AppTip, presence: Binding<TipPresence>, when isRelevant: Bool = true) -> some View {
            modifier(TipClaim(tip: tip, presence: presence, isRelevant: isRelevant))
        }

        /// Slides the view to the leading edge and back once each time `trigger` changes, showing
        /// `revealed` in the room it leaves, as a swipe would. Reduce Motion leaves it still.
        func swipeHint(trigger: Int, @ViewBuilder revealed: () -> some View) -> some View {
            modifier(SwipeHint(trigger: trigger, revealed: revealed()))
        }

        /// Spreads and fades a ring around the view `repeats` times each time `trigger` changes, to
        /// draw the eye to a control a tip names. Reduce Motion shows no ring.
        func attentionPulse(trigger: Int, repeats: Int = Motion.pulseRepeats) -> some View {
            modifier(AttentionPulse(trigger: trigger, repeats: repeats))
        }
    }

    private struct TipClaim: ViewModifier {
        let tip: any AppTip
        @Binding var presence: TipPresence
        let isRelevant: Bool

        @Environment(\.analytics) private var analytics
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.tipsEnabled) private var tipsEnabled
        /// Whether the screen has been on screen long enough for any navigation transition that
        /// brought it to finish.
        @State private var hasSettled = false

        private var name: AppTipName { type(of: tip).name }

        func body(content: Content) -> some View {
            content
                // Runs again each time the screen appears, such as on a return from a pushed screen.
                .afterNavigationSettles { hasSettled = true }
                .task(id: isRelevant && hasSettled && tipsEnabled) {
                    guard isRelevant, hasSettled, tipsEnabled else {
                        release()
                        return
                    }
                    for await status in tip.statusUpdates {
                        switch status {
                        case .available: claim()
                        case .invalidated(let reason):
                            if reason == .tipClosed, presence.isShown { analytics.send(.tipClosed(tip: name)) }
                            release(endsTip: false)
                        case .pending: release()
                        @unknown default: release()
                        }
                    }
                }
                .onDisappear {
                    hasSettled = false
                    leaveScreen()
                }
        }

        private func claim() {
            guard presence == .hidden, AppTips.canClaim(name, onScreen: AppTips.tipOnScreen) else { return }
            AppTips.tipOnScreen = name.rawValue
            AppTips.recordShown(name, in: .standard)
            withAnimation(Motion.stateChange(phone: Motion.entrance, reduceMotion: reduceMotion)) { presence = .shown }
            analytics.send(.tipShown(tip: name))
        }

        private func freeScreen() {
            if AppTips.tipOnScreen == name.rawValue { AppTips.tipOnScreen = AppTips.noTip }
        }

        /// Ends a shown tip and frees the screen at once, as no close animation runs on a screen that
        /// has gone.
        private func leaveScreen() {
            if presence.isShown { tip.invalidate(reason: .displayCountExceeded) }
            presence = .hidden
            freeScreen()
        }

        /// - Parameter endsTip: False when TipKit has already ended the tip.
        private func release(endsTip: Bool = true) {
            guard presence.isShown else {
                if presence == .hidden { freeScreen() }
                return
            }
            // A tip shows once: leaving its screen without closing it ends it too. TipKit counts a
            // display only for its own views, so the tip ends here instead.
            if endsTip { tip.invalidate(reason: .displayCountExceeded) }
            guard let exit = Motion.stateChange(phone: Motion.exit, reduceMotion: reduceMotion) else {
                presence = .hidden
                freeScreen()
                return
            }
            // The screen stays held until the tip has gone, so the next tip never arrives beside it.
            withAnimation(exit, completionCriteria: .logicallyComplete) {
                presence = .leaving
            } completion: {
                withAnimation(exit, completionCriteria: .logicallyComplete) {
                    presence = .hidden
                } completion: {
                    freeScreen()
                }
            }
        }
    }

    private struct SwipeHint<Revealed: View>: ViewModifier {
        let trigger: Int
        let revealed: Revealed

        @State private var offset: CGFloat = 0
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func body(content: Content) -> some View {
            content
                .offset(x: offset)
                .background(alignment: .trailing) {
                    if offset < 0 {
                        revealed
                            .frame(width: -offset)
                            .clipped()
                            .accessibilityHidden(true)
                    }
                }
                .task(id: trigger) {
                    // A row that stops being the one demonstrated slides home, from wherever the
                    // slide left it.
                    guard trigger > 0, !reduceMotion else {
                        if offset != 0 {
                            withAnimation(Motion.stateChange(phone: Motion.exit, reduceMotion: reduceMotion)) {
                                offset = 0
                            }
                        }
                        return
                    }
                    // A moment after the tip shows, so the slide reads as the row's own.
                    guard await motionPause(for: Motion.swipeHintDelay) else { return }
                    guard await animateToEnd(Motion.entrance, { offset = -Motion.swipeHintDistance }),
                        await motionPause(for: Motion.swipeHintHold)
                    else { return }
                    withAnimation(Motion.entrance) { offset = 0 }
                }
        }
    }

    private struct AttentionPulse: ViewModifier {
        let trigger: Int
        let repeats: Int

        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        /// Each pulse jumps back to a ring at rest, then spreads it over one pulse.
        private var steps: [(progress: CGFloat, duration: Double)] {
            let pulses = reduceMotion ? 0 : repeats
            let pulse: [(progress: CGFloat, duration: Double)] = [(0, 0), (1, Motion.ringPulseDuration.seconds)]
            return Array(repeating: pulse, count: pulses).flatMap(\.self)
        }

        func body(content: Content) -> some View {
            // 1 is a ring fully spread and faded, so the control rests with none.
            content.keyframeAnimator(initialValue: CGFloat(1), trigger: trigger) { view, progress in
                view.overlay {
                    Capsule()
                        .stroke(Palette.accent, lineWidth: Motion.pulseRingWidth)
                        .padding(-Motion.pulseSpread * progress)
                        .opacity(Motion.attentionRingOpacity * (1 - progress))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            } keyframes: { _ in
                KeyframeTrack {
                    for step in steps {
                        LinearKeyframe(step.progress, duration: step.duration, timingCurve: .easeOut)
                    }
                }
            }
        }
    }
#endif

#if os(macOS)
    /// The Mac shows no tip, so a tip's row draws nothing. Its presence stays hidden, so no screen
    /// puts it in a list.
    struct AppTipListRow: View {
        let tip: any AppTip
        let presence: TipPresence

        var body: some View {
            EmptyView()
        }
    }

    extension View {
        /// The Mac shows no tip, so the presence stays hidden.
        func claimsTip(_: any AppTip, presence _: Binding<TipPresence>, when _: Bool = true) -> some View {
            self
        }

        /// The Mac shows no tip that demonstrates a swipe, so the view stays still.
        func swipeHint(trigger _: Int, @ViewBuilder revealed _: () -> some View) -> some View {
            self
        }

        /// The Mac shows no tip that names a control, so the view shows no ring.
        func attentionPulse(trigger _: Int, repeats _: Int = Motion.pulseRepeats) -> some View {
            self
        }
    }
#endif
