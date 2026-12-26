import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// Where a drag leaves the panel over the map.
enum PlacePanelRest {
    case tall, small, closed
}

/// The two heights of the panel over the map, from the height of the map it may cover.
struct PlacePanelHeights: Equatable {
    /// The space between the panel and what is around it.
    static let margin: CGFloat = 8
    /// How much of the map the small panel covers.
    private static let smallShare = 0.58

    /// The clear height the small panel leaves over it. MapKit draws Apple's mark only on a map with
    /// about this much.
    static let leastClearHeight: CGFloat = 100

    let small: CGFloat
    let tall: CGFloat

    /// `leastSmall` is the height that shows the header and a row, which a low window or large
    /// text needs more of the map for. The row gives up its room to Apple's mark, but the `header`
    /// never does.
    init(clearHeight: CGFloat, header: CGFloat, leastSmall: CGFloat) {
        tall = max(0, clearHeight - 2 * Self.margin)
        let wanted = max(leastSmall, clearHeight * Self.smallShare)
        small = min(tall, max(header, min(wanted, tall - Self.leastClearHeight)))
    }

    /// Where a drag that would come to rest at `height` ends.
    func rest(near height: CGFloat) -> PlacePanelRest {
        if height < small / 2 { return .closed }
        return height > (small + tall) / 2 ? .tall : .small
    }
}

/// A panel over the foot of a map that shows one place's recordings. It is not a system sheet, so
/// the tab bar and the player under it stay in reach.
struct PlacePanel<Rows: View>: View {
    let place: PlaceOfRecordings
    let heights: PlacePanelHeights
    @Binding var isTall: Bool
    let isHeaderFocused: AccessibilityFocusState<Bool>.Binding
    let onClose: @MainActor () -> Void
    /// The place's recordings, a scrolling view that fills the rest of the panel.
    @ViewBuilder let rows: Rows

    /// How far down a finger has moved the panel's top edge.
    @GestureState private var dragged: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var restingHeight: CGFloat { isTall ? heights.tall : heights.small }

    var body: some View {
        let height = min(heights.tall, restingHeight - dragged)
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                handle
                    // Over the header, which its touch target reaches into.
                    .zIndex(1)
                PlaceHeader(place: place, isFocused: isHeaderFocused, onClose: onClose)
                    .padding(.horizontal, Spacing.rowSideInset)
                    .padding(.bottom, 12)
            }
            .contentShape(.rect)
            // Ahead of the handle's own press, which would otherwise end the drag.
            .highPriorityGesture(drag)
            Divider()
            rows
        }
        .frame(height: max(heights.small, height), alignment: .top)
        .floatingCard(radius: 28)
        // Below its small height the panel moves down whole instead of getting shorter.
        .offset(y: max(0, heights.small - height))
        .padding(PlacePanelHeights.margin)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, onClose)
        // A drag that the system ends, as for an alert, never reaches the gesture's end.
        .animation(settleAnimation, value: dragged == 0)
    }

    private var handle: some View {
        Button {
            settle(at: isTall ? .small : .tall)
        } label: {
            RoundedRectangle(cornerRadius: 2.5)
                .fill(Palette.textTertiary)
                .frame(width: 36, height: 5)
                .frame(width: 120, height: 20)
                .hitOutset(.bottom, by: minimumTapTarget - 20)
        }
        .buttonStyle(.labelOnly)
        .accessibilityLabel(isTall ? RecordingsMapText.collapsePanel : RecordingsMapText.expandPanel)
    }

    private var drag: some Gesture {
        // The panel's own space moves with the finger.
        DragGesture(minimumDistance: ControlMetrics.dragThreshold, coordinateSpace: .global)
            .updating($dragged) { value, dragged, _ in dragged = value.translation.height }
            .onEnded { value in
                settle(at: heights.rest(near: restingHeight - value.predictedEndTranslation.height))
            }
    }

    private func settle(at rest: PlacePanelRest) {
        guard rest != .closed else { return onClose() }
        withAnimation(settleAnimation) { isTall = rest == .tall }
    }

    private var settleAnimation: Animation? {
        Motion.stateChange(phone: Motion.state, reduceMotion: reduceMotion)
    }
}
