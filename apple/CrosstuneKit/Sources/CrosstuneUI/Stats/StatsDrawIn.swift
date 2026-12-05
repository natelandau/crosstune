import CrosstuneDesign
import SwiftUI

/// The cards of the stats page that have drawn in on this visit. A card draws in the first time its
/// chart, map, or rows enter the view, and stays drawn: scrolling back, a new period, or a move to
/// the other column layout never draws it again. Under Reduce Motion every card shows drawn from
/// the start.
struct StatsDrawIn: Equatable {
    enum Card: Hashable {
        case tiles, overTime
        case section(StatsSection)
    }

    /// How much of a card's chart, map, or rows shows before the card draws in, so the growth
    /// plays where it can be seen.
    static let visibleShare = 0.5

    private var drawn: Set<Card> = []

    /// Records that `card` entered or left the view.
    mutating func visibilityChanged(_ card: Card, isVisible: Bool) {
        if isVisible { drawn.insert(card) }
    }

    /// Whether `card` shows its full values and charts, rather than the zeros it grows from.
    func isDrawn(_ card: Card, reduceMotion: Bool) -> Bool {
        reduceMotion || drawn.contains(card)
    }
}

extension EnvironmentValues {
    /// Whether the stats card around a view has drawn in. True outside a card, so a chart drawn on
    /// its own shows its values.
    @Entry var statsDrawn = true

    /// Reports that the drawing part of the stats card around a view entered or left the view. Nil
    /// outside a card.
    @Entry var statsDrawInVisibility: StatsDrawInVisibility?
}

/// The page's drawn cards, held by reference so the action each card reads from the environment
/// compares equal across redraws.
@MainActor
@Observable
final class StatsDrawInState {
    var value = StatsDrawIn()
}

/// The action a card's chart, map, or rows calls as it enters or leaves the view, which draws the
/// card in. Equal for the same card on the same page, so a page redraw does not update every card
/// that reads it.
@MainActor
struct StatsDrawInVisibility: Equatable {
    let card: StatsDrawIn.Card
    let state: StatsDrawInState

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.card == rhs.card && lhs.state === rhs.state
    }

    func changed(_ isVisible: Bool) {
        var next = state.value
        next.visibilityChanged(card, isVisible: isVisible)
        // Writes only a change, so a card scrolling past redraws nothing.
        if next != state.value { state.value = next }
    }
}

extension View {
    /// Animates changes of `value` with the charts' one ease on every platform. Pass `reduced: nil`
    /// for a change that moves something, which Reduce Motion then shows at once.
    func statsAnimation<Value: Equatable>(reduced: Animation? = Motion.reducedFade, value: Value) -> some View {
        everyPlatformAnimation(Motion.chartDraw, reduced: reduced, value: value)
    }

    /// A number whose text shows `value`: its digits roll from the old value to the new one, and
    /// fade under Reduce Motion.
    func statsCount(_ value: Double) -> some View {
        modifier(StatsCount(value: value))
    }

    /// Marks the part of a stats card that grows as the card draws in: the card draws in once
    /// this part is well in view, not when the card's top edge appears.
    func statsDrawsInWhenShown() -> some View {
        modifier(StatsDrawsInWhenShown())
    }

    /// Under Reduce Motion, fades a chart from its old values to its new ones when `key` changes,
    /// in place of the move the chart makes otherwise.
    func statsChangeFade<Key: Hashable>(_ key: Key) -> some View {
        modifier(StatsChangeFade(key: key))
    }
}

private struct StatsCount: ViewModifier {
    let value: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .opacity : .numericText(value: value))
            .statsAnimation(value: value)
    }
}

private struct StatsDrawsInWhenShown: ViewModifier {
    @Environment(\.statsDrawInVisibility) private var visibility

    func body(content: Content) -> some View {
        if let visibility {
            content.onScrollVisibilityChange(threshold: StatsDrawIn.visibleShare, visibility.changed)
        } else {
            content
        }
    }
}

private struct StatsChangeFade<Key: Hashable>: ViewModifier {
    let key: Key

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            // The old chart fades out over the new one in the same place.
            ZStack {
                content
                    .id(key)
                    .phoneTransition(.opacity)
            }
            .phoneAnimation(Motion.reducedFade, value: key)
        } else {
            content
        }
    }
}
