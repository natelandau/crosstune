import SwiftUI

/// The space between things, tuned at the default text size and scaled as body text scales, so
/// the whole layout grows and shrinks with the text size rather than the type alone.
public struct Spacing: Equatable, Sendable {
    /// How far body text has grown or shrunk from the default size.
    public let scale: CGFloat

    public init(_ size: DynamicTypeSize) {
        scale = TextSize.bodyPointSize(size) / TextSize.bodyPointSize(.large)
    }

    /// `base`, a length at the default size, at this size. Half points keep edges crisp on every
    /// screen scale.
    public func callAsFunction(_ base: CGFloat) -> CGFloat {
        (base * scale * 2).rounded() / 2
    }

    /// Above and below a list row's content.
    public var rowInset: CGFloat { self(10) }
    /// Beside a list row's content: the system's own, which lines up with the navigation title,
    /// at every text size.
    package static let rowSideInset: CGFloat = 16
    /// Between the lines of one row.
    public var rowLineGap: CGFloat { self(2) }
    /// Between the chips of a segmented control.
    public var chipGap: CGFloat { self(8) }
    /// Above and below a chip's label, inside its fill.
    public var chipVertical: CGFloat { self(6) }
    /// Between items of one group.
    public var stackGap: CGFloat { self(8) }
    /// Between groups.
    public var sectionGap: CGFloat { self(16) }
}

extension EnvironmentValues {
    /// The spacing for the text size in effect.
    public var spacing: Spacing { Spacing(dynamicTypeSize) }
}

/// The smallest tap target, in points, whatever the text size. A pointer needs far less than a
/// finger.
#if os(macOS)
    package let minimumTapTarget: CGFloat = 28
#else
    package let minimumTapTarget: CGFloat = 44
#endif

/// A chip's height at the default size. Scaled relative to `.subheadline`, its label's style, it
/// substitutes for a chip's height at any size where a container must leave room for the chip's
/// tap target before the chip lays out.
package let defaultChipHeight: CGFloat = 32

/// How far a control `visibleHeight` tall reaches past each edge to be `minimum` tall.
package func tapOutset(visibleHeight: CGFloat, minimum: CGFloat = minimumTapTarget) -> CGFloat {
    max(0, (minimum - visibleHeight) / 2)
}

extension View {
    /// Makes a control `visibleHeight` tall take taps across `minimum` points without taking that
    /// height in the layout.
    package func tapTarget(visibleHeight: CGFloat, minimum: CGFloat = minimumTapTarget) -> some View {
        hitOutset(.vertical, by: tapOutset(visibleHeight: visibleHeight, minimum: minimum))
    }

    /// Takes presses `length` past `edges` without taking that room in the layout. The hit
    /// shape sits between the two paddings, so it covers the outset.
    package func hitOutset(_ edges: Edge.Set, by length: CGFloat) -> some View {
        padding(edges, length).contentShape(.rect).padding(edges, -length)
    }

    /// ``tapTarget(visibleHeight:)`` for a control that measures its own height.
    package func tapTarget() -> some View {
        modifier(MeasuredTapTarget())
    }

    /// Gives a list row holding chips edge to edge enough room above and below for the chips'
    /// tap targets, which a list cell would otherwise cut off.
    package func chipRowInsets() -> some View {
        modifier(ChipRowInsets())
    }

    /// Gives a list row the scaled space above and below its content. The sides stay at the
    /// system's 16 points, which line up with the navigation title.
    package func scaledRowInsets() -> some View {
        modifier(ScaledRowInsets())
    }

    /// A row that is one of a list's items, with no separator: on iOS the scaled space above and
    /// below, on the Mac edge to edge with `macVerticalInset` above and below, since a Mac row
    /// sets its own height.
    package func listItemRow(macVerticalInset: CGFloat = 0) -> some View {
        #if os(macOS)
            listRowInsets(EdgeInsets(top: macVerticalInset, leading: 0, bottom: macVerticalInset, trailing: 0))
                .listRowSeparator(.hidden)
        #else
            scaledRowInsets()
                .listRowSeparator(.hidden)
        #endif
    }

    /// A list row that is not one of the list's items, such as a heading, a control, or a note:
    /// no separator, no background, and no selection.
    package func plainListRow() -> some View {
        listRowSeparator(.hidden).listRowBackground(Color.clear).selectionDisabled()
    }
}

private struct MeasuredTapTarget: ViewModifier {
    @State private var height = minimumTapTarget

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                height = $0
            }
            .tapTarget(visibleHeight: height)
    }
}

private struct ChipRowInsets: ViewModifier {
    @ScaledMetric(relativeTo: .subheadline) private var chipHeight = defaultChipHeight

    func body(content: Content) -> some View {
        let outset = tapOutset(visibleHeight: chipHeight)
        content.listRowInsets(EdgeInsets(top: outset, leading: 0, bottom: outset, trailing: 0))
    }
}

private struct ScaledRowInsets: ViewModifier {
    @Environment(\.spacing) private var spacing

    func body(content: Content) -> some View {
        content.listRowInsets(
            EdgeInsets(
                top: spacing.rowInset, leading: Spacing.rowSideInset, bottom: spacing.rowInset,
                trailing: Spacing.rowSideInset))
    }
}
