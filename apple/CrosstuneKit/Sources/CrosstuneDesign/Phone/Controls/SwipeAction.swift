import SwiftUI

/// One action a swipe reveals on a row: its word, glyph, and fill.
package struct SwipeAction: Identifiable {
    package let id: String
    package let title: String
    package let systemImage: String
    package let fill: Palette.Token
    /// Why the action is unavailable; nil when it can run.
    package let disabledReason: String?
    package let perform: @MainActor () -> Void

    package init(
        id: String, title: String, systemImage: String, fill: Palette.Token, disabledReason: String? = nil,
        perform: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.fill = fill
        self.disabledReason = disabledReason
        self.perform = perform
    }
}
