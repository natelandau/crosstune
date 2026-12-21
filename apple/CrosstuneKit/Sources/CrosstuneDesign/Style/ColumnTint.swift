import SwiftUI

/// Which fill the leftmost column takes, and how its selected row reads on it.
package enum ColumnTint {
    /// The background role of a list column: `surface` for the leftmost, else the page.
    package static func background(isLeftmost: Bool) -> Palette.Token {
        isLeftmost ? .surface : .pageBackground
    }

    /// Whether a row takes the subtle accent tint as its selection, which only a row in the
    /// leftmost column does; elsewhere the system's selection fill stands.
    package static func tintsSelection(isSelected: Bool, isLeftmost: Bool) -> Bool {
        isSelected && isLeftmost
    }
}

#if !os(macOS)
    extension EnvironmentValues {
        /// Set by the shell on a column that is the leftmost on screen. Only a list's own
        /// background reads it, through ``SwiftUI/View/columnListBackground()``.
        @Entry package var columnIsLeftmost = false
        /// Set on a list whose column is tinted, for its rows alone: a sheet or screen the list
        /// opens reads the column's flag, not this one.
        @Entry package var listIsTinted = false
    }

    extension View {
        /// A list on its column's background: `surface` in the leftmost column, the page
        /// otherwise. Its rows read ``EnvironmentValues/listIsTinted``.
        package func columnListBackground() -> some View {
            modifier(ColumnListBackground(fillsSafeArea: true))
        }

        /// A band over a list, such as a tip, filled to match the list's column background.
        package func columnBandBackground() -> some View {
            modifier(ColumnListBackground(fillsSafeArea: false, hidesListBackground: false))
        }

        /// A row's background and selection prominence: the subtle accent tint, with the row's
        /// own text colors, when the row is selected in a tinted column; otherwise `fallback`
        /// and the system's selection.
        package func tintedColumnSelection<Fallback: View>(
            isSelected: Bool, fallback: Fallback?
        ) -> some View {
            modifier(TintedColumnSelection(isSelected: isSelected, fallback: fallback))
        }
    }

    private struct ColumnListBackground: ViewModifier {
        let fillsSafeArea: Bool
        var hidesListBackground = true

        @Environment(\.columnIsLeftmost) private var isLeftmost

        func body(content: Content) -> some View {
            let fill = Palette.color(ColumnTint.background(isLeftmost: isLeftmost))
            content
                .scrollContentBackground(hidesListBackground ? .hidden : .automatic)
                .background {
                    if fillsSafeArea { fill.ignoresSafeArea() } else { fill }
                }
                .environment(\.listIsTinted, hidesListBackground && isLeftmost)
        }
    }

    private struct TintedColumnSelection<Fallback: View>: ViewModifier {
        let isSelected: Bool
        let fallback: Fallback?

        @Environment(\.listIsTinted) private var isTinted
        @Environment(\.colorScheme) private var colorScheme

        func body(content: Content) -> some View {
            let tints = ColumnTint.tintsSelection(isSelected: isSelected, isLeftmost: isTinted)
            let background: TintedRowBackground<Fallback>? =
                tints ? .tint(Palette.tintSubtle(colorScheme)) : fallback.map { .fallback($0) }
            // One chain for both states, so selecting a row keeps its identity and its state.
            content
                .listRowBackground(background)
                .environment(\.phoneRowSelected, isSelected)
                .selectedRowProminence(isSelected: isSelected && !tints)
        }
    }

    extension EnvironmentValues {
        /// Whether the list row this view sits in draws a selection fill, with or without the
        /// keyboard focus that raises `backgroundProminence`.
        @Entry package var phoneRowSelected = false
    }

    /// A row's background: the subtle accent tint, or the row's own fallback.
    private enum TintedRowBackground<Fallback: View>: View {
        case tint(Color)
        case fallback(Fallback)

        var body: some View {
            switch self {
            case .tint(let color): color
            case .fallback(let fallback): fallback
            }
        }
    }
#endif

#if os(macOS)
    extension View {
        /// The Mac draws its own column backgrounds, so a list keeps its view as is.
        package func columnListBackground() -> some View { self }
    }
#endif
