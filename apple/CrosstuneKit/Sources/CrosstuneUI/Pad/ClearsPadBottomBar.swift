import SwiftUI

extension EnvironmentValues {
    /// The room the iPad's bottom bar takes over a column's foot, 0 while it does not show and on
    /// every other platform.
    @Entry var padBottomBarClearance: CGFloat = 0
}

extension View {
    /// Leaves room under a screen's last row for the iPad's bottom bar. Every screen in a column's
    /// navigation stack takes it, the pushed ones too, since a navigation stack does not pass on a
    /// safe area set around it.
    func clearsPadBottomBar() -> some View {
        modifier(ClearsPadBottomBar())
    }
}

private struct ClearsPadBottomBar: ViewModifier {
    @Environment(\.padBottomBarClearance) private var clearance

    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, clearance)
    }
}
