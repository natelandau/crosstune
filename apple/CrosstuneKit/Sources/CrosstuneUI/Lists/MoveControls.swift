import SwiftUI

/// A row's moves as buttons, one for each place in `places`. The row menu's Move submenu and the
/// row's VoiceOver actions both list these.
struct MoveButtons: View {
    let places: [MovePlace]
    let move: (MovePlace) -> Void

    var body: some View {
        ForEach(places, id: \.self) { place in
            Button(place.label, systemImage: place.systemImage) { move(place) }
        }
    }
}

/// A row's moves in its context menu, under one Move submenu.
struct MoveSubmenu: View {
    let places: [MovePlace]
    let move: (MovePlace) -> Void

    var body: some View {
        Menu(ListScreen.moveSubmenu, systemImage: "arrow.up.arrow.down") {
            MoveButtons(places: places, move: move)
        }
    }
}

extension View {
    /// Offers a reorderable row's moves as accessibility actions. The row has no move button, so
    /// they are reachable without the context menu.
    func moveAccessibilityActions(
        reorderable: Bool, places: [MovePlace], move: @escaping (MovePlace) -> Void
    ) -> some View {
        accessibilityActions {
            if reorderable { MoveButtons(places: places, move: move) }
        }
    }
}
