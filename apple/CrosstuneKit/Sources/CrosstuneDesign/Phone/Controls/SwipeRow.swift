#if os(iOS)
    import SwiftUI
    import UIKit

    extension EnvironmentValues {
        /// The swipe rows' shared state for the list around them; nil outside a `swipeGroup()`.
        @Entry var swipeGroup: SwipeGroupState?
        /// Whether a closed swipe row shows its trailing actions, as a tip that demonstrates the
        /// swipe does. Animate the change to slide the row.
        @Entry package var showsTrailingSwipeActions = false
        @Entry var swipeRowPlacement = SwipeRowPlacement.listItem
    }

    extension View {
        /// A list row that a swipe slides aside to show its actions as full-height blocks:
        /// `leading` on a swipe right, `trailing` on a swipe left, the first action of each at
        /// the outer edge. A long swipe only opens the row. Every action is also one of the row's
        /// accessibility actions. In a list, the row takes the list item insets, and its blocks fill
        /// them.
        package func swipeRow(id: some Hashable, leading: [SwipeAction] = [], trailing: [SwipeAction]) -> some View {
            modifier(SwipeRowModifier(id: AnyHashable(id), leading: leading, trailing: trailing))
        }

        /// Keeps at most one of the swipe rows inside open. A scroll or a tap outside the rows
        /// closes the open row; a tap on any row only closes it. Put it on the list, or on the
        /// scroll view around the stack, that holds the rows, with where the rows sit.
        package func swipeGroup(_ placement: SwipeRowPlacement = .listItem) -> some View {
            modifier(SwipeGroupModifier(placement: placement))
        }
    }

    private struct SwipeGroupModifier: ViewModifier {
        let placement: SwipeRowPlacement
        @State private var group = SwipeGroupState()
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func body(content: Content) -> some View {
            content
                .environment(\.swipeGroup, group)
                .environment(\.swipeRowPlacement, placement)
                // A finger that lands on a row only tracks; the row closes once the list moves.
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting || phase == .decelerating { group.close() }
                }
                .background {
                    OutsideTapCatcher(
                        group: group, settle: Motion.stateChange(phone: Motion.spring, reduceMotion: reduceMotion)
                    )
                    .frame(width: 0, height: 0)
                }
        }
    }

    private struct SwipeRowModifier: ViewModifier {
        let id: AnyHashable
        let leading: [SwipeAction]
        let trailing: [SwipeAction]

        @Environment(\.swipeGroup) private var sharedGroup
        @Environment(\.showsTrailingSwipeActions) private var showsTrailing
        @Environment(\.swipeRowPlacement) private var placement
        @Environment(\.spacing) private var spacing
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var ownGroup = SwipeGroupState()
        /// The finger's offset while a swipe is under way, counted from where the row rested.
        @State private var dragOffset: CGFloat?

        private var group: SwipeGroupState { sharedGroup ?? ownGroup }
        private var leadingWidth: CGFloat { CGFloat(leading.count) * SwipeSettle.blockWidth }
        private var trailingWidth: CGFloat { CGFloat(trailing.count) * SwipeSettle.blockWidth }
        private var hasActions: Bool { !leading.isEmpty || !trailing.isEmpty }
        private var isOpen: Bool { group.edge(of: id) != nil }
        /// Whether the side the row is open on has lost its actions, as when selecting starts.
        private var openSideIsEmpty: Bool {
            switch group.edge(of: id) {
            case .leading: leading.isEmpty
            case .trailing: trailing.isEmpty
            case nil: false
            }
        }

        private var restingOffset: CGFloat {
            switch group.edge(of: id) {
            case .leading: leadingWidth
            case .trailing: -trailingWidth
            case nil: showsTrailing ? -trailingWidth : 0
            }
        }

        private var offset: CGFloat {
            guard let dragOffset else { return restingOffset }
            return SwipeSettle.shown(offset: dragOffset, leadingWidth: leadingWidth, trailingWidth: trailingWidth)
        }

        /// How far past the row's own frame its blocks reach.
        private var insets: (vertical: CGFloat, horizontal: CGFloat) {
            switch placement {
            case .listItem: (spacing.rowInset, Spacing.rowSideInset)
            case .stack: (0, 0)
            }
        }

        private var settle: Animation? { Motion.stateChange(phone: Motion.spring, reduceMotion: reduceMotion) }

        func body(content: Content) -> some View {
            // The row draws over the list's insets, so the blocks reach the row's edges, and lays
            // out inside them. An inset set inside the row wins over one set outside, so the row
            // cannot clear the list item insets that its content already set.
            content
                .padding(.vertical, insets.vertical)
                .padding(.horizontal, insets.horizontal)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay {
                    // While any row of the group is open, a tap on a row only closes it.
                    if group.hasOpenRow {
                        Color.clear
                            .contentShape(.rect)
                            .onTapGesture { withAnimation(settle) { group.close() } }
                            .accessibilityHidden(true)
                    }
                }
                .offset(x: offset)
                .background(alignment: .leading) { blocks(leading, shown: max(offset, 0), alignment: .leading) }
                .background(alignment: .trailing) { blocks(trailing, shown: max(-offset, 0), alignment: .trailing) }
                .clipped()
                .gesture(
                    HorizontalPan(
                        isEnabled: hasActions,
                        // Left shows the trailing actions or closes the leading ones; right the reverse.
                        canMoveLeft: !trailing.isEmpty || restingOffset > 0,
                        canMoveRight: !leading.isEmpty || restingOffset < 0,
                        onBegin: {
                            if !isOpen { withAnimation(settle) { group.close() } }
                        },
                        onChange: { translation in dragOffset = restingOffset + translation },
                        onEnd: release)
                )
                .accessibilityActions {
                    ForEach(leading + trailing) { action in
                        if action.disabledReason == nil {
                            Button(action.title) { run(action) }
                        }
                    }
                }
                .sensoryFeedback(.impact(weight: .light), trigger: isOpen) { wasOpen, isOpen in !wasOpen && isOpen }
                .padding(.vertical, -insets.vertical)
                .padding(.horizontal, -insets.horizontal)
                .scaledRowInsets()
                .onChange(of: openSideIsEmpty) { if openSideIsEmpty { group.rowLeft(id) } }
                .onDisappear { group.rowLeft(id) }
        }

        /// The blocks of one edge, uncovered `shown` points from that edge, the rest hidden under
        /// the row's content.
        private func blocks(_ actions: [SwipeAction], shown: CGFloat, alignment: Alignment) -> some View {
            HStack(spacing: 0) {
                // The first action sits at the outer edge.
                ForEach(alignment == .trailing ? actions.reversed() : actions) { action in
                    SwipeBlock(action: action) { run(action) }
                }
            }
            .frame(width: shown, alignment: alignment)
            .clipped()
            .accessibilityHidden(true)
        }

        private func run(_ action: SwipeAction) {
            withAnimation(settle) { group.rowLeft(id) }
            action.perform()
        }

        private func release(translation: CGFloat, velocity: CGFloat) {
            let resting = SwipeSettle.resting(
                offset: restingOffset + translation, velocity: velocity, open: group.edge(of: id),
                leadingWidth: leadingWidth,
                trailingWidth: trailingWidth)
            withAnimation(settle) {
                if let resting { group.opened(id, edge: resting) } else { group.rowLeft(id) }
                dragOffset = nil
            }
        }
    }

    /// A pan that begins only on a mostly sideways drag, so a scroll, a reorder drag, or a
    /// press and hold keeps the touch. A two-finger trackpad swipe on iPad drives it too.
    private struct HorizontalPan: UIGestureRecognizerRepresentable {
        let isEnabled: Bool
        let canMoveLeft: Bool
        let canMoveRight: Bool
        let onBegin: @MainActor () -> Void
        let onChange: @MainActor (CGFloat) -> Void
        let onEnd: @MainActor (_ translation: CGFloat, _ velocity: CGFloat) -> Void

        func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
            let pan = UIPanGestureRecognizer()
            pan.allowedScrollTypesMask = .continuous
            pan.delegate = context.coordinator
            return pan
        }

        func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
            recognizer.isEnabled = isEnabled
            context.coordinator.canMoveLeft = canMoveLeft
            context.coordinator.canMoveRight = canMoveRight
        }

        func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

        func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
            let translation = recognizer.translation(in: recognizer.view).x
            switch recognizer.state {
            case .began: onBegin()
            case .changed: onChange(translation)
            case .ended: onEnd(translation, recognizer.velocity(in: recognizer.view).x)
            case .cancelled, .failed: onEnd(0, 0)
            default: break
            }
        }

        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            var canMoveLeft = false
            var canMoveRight = false

            func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
                guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
                let translation = pan.translation(in: pan.view)
                return SwipeSettle.begins(
                    translation: CGSize(width: translation.x, height: translation.y), canMoveLeft: canMoveLeft,
                    canMoveRight: canMoveRight)
            }

            /// A drag from the screen's edge goes back, even on a row with leading actions.
            func gestureRecognizer(
                _ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer
            ) -> Bool { other is UIScreenEdgePanGestureRecognizer }
        }
    }

    /// Closes the group's open row on a tap anywhere in the window outside the group's rows,
    /// such as on a toolbar or tab bar button, and lets the tap go on to act.
    private struct OutsideTapCatcher: UIViewRepresentable {
        let group: SwipeGroupState
        let settle: Animation?

        func makeUIView(context: Context) -> CatcherView { CatcherView(group: group, settle: settle) }

        func updateUIView(_ view: CatcherView, context: Context) {
            view.group = group
            view.settle = settle
        }

        final class CatcherView: UIView, UIGestureRecognizerDelegate {
            var group: SwipeGroupState
            var settle: Animation?
            private lazy var tap: UITapGestureRecognizer = {
                let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
                tap.cancelsTouchesInView = false
                tap.delegate = self
                return tap
            }()

            init(group: SwipeGroupState, settle: Animation?) {
                self.group = group
                self.settle = settle
                super.init(frame: .zero)
                isUserInteractionEnabled = false
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) {
                fatalError("init(coder:) is not supported; CatcherView is made in code only")
            }

            override func willMove(toWindow newWindow: UIWindow?) {
                window?.removeGestureRecognizer(tap)
                newWindow?.addGestureRecognizer(tap)
                super.willMove(toWindow: newWindow)
            }

            @objc private func tapped() {
                // A tap on a row closes the row itself; one on its blocks runs and closes.
                guard group.hasOpenRow else { return }
                withAnimation(settle) { group.close() }
            }

            func gestureRecognizer(
                _ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
            ) -> Bool { true }
        }
    }
#endif
