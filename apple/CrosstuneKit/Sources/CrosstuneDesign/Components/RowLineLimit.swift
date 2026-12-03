import SwiftUI

/// Who worded a row's line of text, or a chip's value.
package nonisolated enum RowTextAuthor {
    /// A name or a note, which can be any length.
    case person
    /// The app's own words, such as a length, a date, or a state.
    case app
}

extension View {
    /// Holds a row's line of text to one line. At the accessibility text sizes a person's text
    /// takes up to three lines, so a long name cannot fill the screen, and the app's own text is
    /// never cut.
    package func rowLineLimit(_ author: RowTextAuthor = .person) -> some View {
        modifier(RowLineLimit(author: author))
    }
}

private struct RowLineLimit: ViewModifier {
    let author: RowTextAuthor

    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        content.lineLimit(limit)
    }

    private var limit: Int? {
        guard size.isAccessibilitySize else { return 1 }
        return author == .person ? 3 : nil
    }
}
