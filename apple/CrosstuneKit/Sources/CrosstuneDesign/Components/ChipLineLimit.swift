import SwiftUI

/// Who worded a chip's value.
package nonisolated enum ChipTextAuthor {
    /// A name or a note, which can be any length.
    case person
    /// The app's own words, such as a length, a date, or a state.
    case app
}

extension View {
    /// Holds a chip's value to one line, so the chip keeps its capsule shape. At the accessibility
    /// text sizes a person's text takes up to three lines, so a long name cannot fill the screen,
    /// and the app's own text is never cut.
    package func chipLineLimit(_ author: ChipTextAuthor = .person) -> some View {
        modifier(ChipLineLimit(author: author))
    }
}

private struct ChipLineLimit: ViewModifier {
    let author: ChipTextAuthor

    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        content.lineLimit(limit)
    }

    private var limit: Int? {
        guard size.isAccessibilitySize else { return 1 }
        return author == .person ? 3 : nil
    }
}
