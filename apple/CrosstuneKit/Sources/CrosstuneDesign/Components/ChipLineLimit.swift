import SwiftUI

/// Who worded a chip's value.
package nonisolated enum ChipTextAuthor {
    /// A name or a note, which can be any length.
    case person
    /// The app's own words, such as a length, a date, or a state.
    case app
}

extension View {
    /// Holds a person's text on a chip to one line, so the chip keeps its capsule shape, and to
    /// three at the accessibility text sizes, so a long name cannot fill the screen. The app's own
    /// text wraps where the chip is too narrow for it, up to three lines, past which the round ends
    /// of a capsule leave letters outside its fill. At the accessibility sizes it is never cut.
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
        guard size.isAccessibilitySize else { return author == .person ? 1 : 3 }
        return author == .person ? 3 : nil
    }
}
