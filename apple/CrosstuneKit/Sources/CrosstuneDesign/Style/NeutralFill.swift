import SwiftUI

/// The fill of a capsule or pill with no color of its own. Off the Mac it follows its container,
/// as the web's controls do: `field` on the page background and `surfaceRaised` on a grouped
/// surface in dark mode. The Mac draws `field`, and its own chips on a card.
package struct NeutralFill: ShapeStyle {
    /// Where a neutral fill sits.
    package enum Container: Equatable {
        case pageBackground, groupedSurface
    }

    package func resolve(in environment: EnvironmentValues) -> Color {
        let container = Self.container(onGroupedSurface: environment.onGroupedSurface)
        return Palette.color(Self.token(container, scheme: environment.colorScheme))
    }

    package static func container(onGroupedSurface: Bool) -> Container {
        #if os(macOS)
            return .pageBackground
        #else
            return onGroupedSurface ? .groupedSurface : .pageBackground
        #endif
    }

    /// The palette fill for `container`. A grouped surface is
    /// the page background in light mode and the surface in dark mode, so a chip on it takes the
    /// fill that contrasts with that layer.
    package static func token(_ container: Container, scheme: ColorScheme) -> Palette.Token {
        switch container {
        case .pageBackground: .field
        case .groupedSurface: scheme == .dark ? .surfaceRaised : .field
        }
    }
}

extension ShapeStyle where Self == NeutralFill {
    package static var neutralFill: NeutralFill { NeutralFill() }
}

extension EnvironmentValues {
    /// Whether this view sits on a grouped form's card, which ``GroupedForm`` sets.
    @Entry package var onGroupedSurface = false
}

extension View {
    /// Draws this view as a new page: what a card or a tinted or selected row set for its
    /// controls, chips, and rings goes back to the page's values. A sheet takes its presenter's
    /// environment, so its root carries this.
    package func resetsSurfaceEnvironment() -> some View {
        environment(\.onGroupedSurface, false)
            .environment(\.statusRingOnFill, false)
            #if os(macOS)
                .environment(\.macRowSelected, false)
                .environment(\.macContainer, .pageBackground)
                .environment(\.macFormRowPadding, nil)
            #else
                .environment(\.phoneRowSelected, false)
            #endif
    }
}
