import SwiftUI

extension EnvironmentValues {
    /// Whether the map of recordings is on screen with no page or sheet over it. A map stays
    /// mounted under both, so what reads the musician's position watches this.
    @Entry var mapIsOnShow = true
}

/// Tells a map and its buttons whether the map is on show.
struct ReportsMapOnShow: ViewModifier {
    /// Whether a page covers the map in its own column or stack.
    let isCovered: Bool

    @Environment(\.openSheets) private var openSheets
    @State private var isOnScreen = false

    func body(content: Content) -> some View {
        content
            .environment(\.mapIsOnShow, isOnScreen && !isCovered && openSheets?.isCovered != true)
            .onAppear { isOnScreen = true }
            .onDisappear { isOnScreen = false }
    }
}
