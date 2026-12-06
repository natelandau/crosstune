import CrosstuneDesign
import SwiftUI

/// Where a list row that comes and goes with motion is. A list animates its rows with UIKit,
/// which ignores a row's own transition, so the row's content draws in only once the list has
/// made room, and draws out before the list closes the gap.
enum ListRowPresence: Equatable {
    /// Not in the list.
    case hidden
    /// In the list while the list makes room, its content not drawn yet.
    case arriving
    /// In the list and drawn.
    case shown
    /// Still in the list while its content draws out.
    case leaving

    /// Whether the list holds the row.
    var holdsRow: Bool { self != .hidden }

    /// Whether the list holds a row that `shows`: on iPhone and iPad while this presence holds it,
    /// so it stays as it draws out, and on the Mac, whose rows have no such motion, while it shows.
    func holdsRow(showing shows: Bool) -> Bool {
        #if os(iOS)
            holdsRow
        #else
            shows
        #endif
    }

    /// What a list does with its row when whether the row should show changes.
    enum Step: Equatable {
        /// Nothing: the row is already where it should be.
        case none
        /// Shows the row at once, as on the screen's first load.
        case appear
        /// Makes room for the row, then draws its content in.
        case insert
        /// Draws the content out, then closes the gap.
        case leave
        /// Takes the row out at once.
        case remove

        /// The same change with no motion: the row arrives or leaves at once.
        var withoutMotion: Self {
            switch self {
            case .insert: .appear
            case .leave: .remove
            case .none, .appear, .remove: self
            }
        }
    }

    /// The step from `presence` when the row's showing changes from `old`, the last known value,
    /// to `new`, either nil while unknown. A row that shows on the first known value appears at once, so a screen
    /// opens as it is; only a change seen on screen moves. Call it when `new` changes and each
    /// time the row's screen appears.
    static func step(from old: Bool?, to new: Bool?, presence: Self) -> Step {
        // A screen's data can read nil for a moment as it reloads; the row holds until it is known.
        guard let new else { return .none }
        if new {
            switch presence {
            case .shown: return .none
            // A row caught partway, as when its screen left during the motion, finishes at once.
            case .arriving, .leaving: return .appear
            case .hidden: return old == false ? .insert : .appear
            }
        }
        switch presence {
        case .hidden: return .none
        case .shown: return old == true ? .leave : .remove
        case .arriving, .leaving: return .remove
        }
    }
}

#if os(iOS)
    extension View {
        /// Moves `presence` through its steps as `shows` changes, so a list row arrives and leaves
        /// with motion and never in one frame. Reduce Motion fades the row in and out at once.
        /// - Parameter shows: Whether the row should show, nil while unknown.
        func tracksListRow(shows: Bool?, presence: Binding<ListRowPresence>) -> some View {
            modifier(ListRowPresenceTracker(shows: shows, presence: presence, isEmptyState: false))
        }

        /// Tracks `presence` for an empty state the screen puts in its list as a row while
        /// `presence` holds it, so its words scroll at the accessibility sizes. Put the row under
        /// the list's items: they arrive at once above it while it draws out, and nothing ever
        /// slides over it.
        /// - Parameter isEmpty: Whether the list has no item, nil while unknown.
        func tracksListEmptyState(isEmpty: Bool?, presence: Binding<ListRowPresence>) -> some View {
            modifier(ListRowPresenceTracker(shows: isEmpty, presence: presence, isEmptyState: true))
        }

        /// Draws a list row's content in only once the list has made room for the row, and only
        /// while `isShown`, for a row whose own arrival the list animates, such as a tip.
        func drawnInListOnceRoomIsMade(isShown: Bool) -> some View {
            modifier(ListRoomReveal(isShown: isShown))
        }

        /// Draws a list row's content only while `presence` is shown, collapsed to its top edge
        /// otherwise, so it draws in once the list has made room and out before the list closes up.
        func drawnInList(_ presence: ListRowPresence) -> some View {
            modifier(TopEdgeCollapse.Appearance(isIdentity: presence == .shown))
                .allowsHitTesting(presence == .shown)
                .accessibilityHidden(presence != .shown)
        }

        /// Like ``tracksListEmptyState(isEmpty:presence:)``. The Mac draws `emptyState` over the
        /// list instead.
        func listEmptyState(
            isEmpty: Bool?, presence: Binding<ListRowPresence>, @ViewBuilder emptyState _: () -> some View
        ) -> some View {
            tracksListEmptyState(isEmpty: isEmpty, presence: presence)
        }
    }

    private struct ListRowPresenceTracker: ViewModifier {
        let shows: Bool?
        @Binding var presence: ListRowPresence
        /// Whether the row is an empty state, which gives way to the list's first items.
        let isEmptyState: Bool

        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        /// The last known value of `shows`, nil until one is known.
        @State private var lastShows: Bool?
        @State private var isOnScreen = false
        /// Whether `shows` changed while the screen was hidden, as under a pushed page.
        @State private var changedOffScreen = false

        /// How the list closes the gap once the row's content has drawn out.
        private var closing: Animation { isEmptyState ? Motion.entrance : Motion.exit }

        func body(content: Content) -> some View {
            content
                .onAppear { isOnScreen = true }
                .onDisappear { isOnScreen = false }
                .onChange(of: shows) { if !isOnScreen { changedOffScreen = true } }
                .task(id: shows) {
                    let old = lastShows
                    if let shows { lastShows = shows }
                    let step = ListRowPresence.step(from: old, to: shows, presence: presence)
                    // A change made while the screen was hidden shows as it is on return, as a
                    // screen opens as it is: the motion would play under the navigation transition.
                    let offScreen = changedOffScreen
                    changedOffScreen = false
                    await run(offScreen ? step.withoutMotion : step)
                }
        }

        private func run(_ step: ListRowPresence.Step) async {
            switch step {
            case .none:
                return
            case .appear:
                presence = .shown
            case .remove:
                presence = .hidden
            case .insert:
                guard !reduceMotion else {
                    withAnimation(Motion.reducedFade) { presence = .shown }
                    return
                }
                withAnimation(Motion.entrance) { presence = .arriving }
                // A timed wait: the system list has no public hook for when it has made room.
                guard await motionPause(for: Motion.listRowChange) else { return }
                withAnimation(Motion.entrance) { presence = .shown }
            case .leave:
                guard !reduceMotion else {
                    withAnimation(Motion.reducedFade) { presence = .hidden }
                    return
                }
                guard await animateToEnd(Motion.exit, { presence = .leaving }) else { return }
                withAnimation(closing) { presence = .hidden }
            }
        }
    }

    private struct ListRoomReveal: ViewModifier {
        let isShown: Bool

        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        /// Whether the list has made room for the row.
        @State private var hasRoom = false

        func body(content: Content) -> some View {
            content
                .drawnInList(isShown && hasRoom ? .shown : .arriving)
                .task {
                    if !reduceMotion { guard await motionPause(for: Motion.listRowChange) else { return } }
                    withAnimation(Motion.stateChange(phone: Motion.entrance, reduceMotion: reduceMotion)) {
                        hasRoom = true
                    }
                }
        }
    }
#endif

#if os(macOS)
    extension View {
        /// The Mac's list rows have no motion of their own, so the presence stays hidden.
        func tracksListRow(shows _: Bool?, presence _: Binding<ListRowPresence>) -> some View {
            self
        }

        /// The Mac's list rows have no motion of their own, so the presence stays hidden.
        func tracksListEmptyState(isEmpty _: Bool?, presence _: Binding<ListRowPresence>) -> some View {
            self
        }

        /// The Mac's list rows fade in and out with the list.
        func drawnInList(_: ListRowPresence) -> some View {
            transition(.opacity)
        }

        /// Draws `emptyState` over the list while it is empty.
        func listEmptyState(
            isEmpty: Bool?, presence _: Binding<ListRowPresence>, @ViewBuilder emptyState: () -> some View
        ) -> some View {
            overlay {
                if isEmpty == true { emptyState() }
            }
        }
    }
#endif
