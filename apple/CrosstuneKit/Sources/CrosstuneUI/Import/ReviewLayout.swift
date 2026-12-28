import CrosstuneCommands
import Foundation

/// How the review places its parts, by the width that it has. The Mac's sheet and a regular iPad
/// window share the rule.
enum ReviewLayout {
    /// The width of the questions beside the table.
    static let questionsWidth: CGFloat = 350
    /// The space between the table and the questions beside it.
    static let gap: CGFloat = 24
    /// The narrowest width that leaves the table room for its usual columns beside the questions.
    private static let besideMinWidth: CGFloat = 980

    static func placesQuestionsBeside(width: CGFloat) -> Bool { width >= besideMinWidth }

    /// The space between two columns of the table.
    static let columnGap: CGFloat = 8

    /// Shares `width` between the columns of a table, so its headings and rows line up. The titles
    /// get twice the room of any other column. Columns that do not fit keep their least widths, and
    /// the table then scrolls sideways.
    ///
    /// - Parameter scale: How much larger than usual the text is.
    static func columnWidths(_ targets: [ColumnTarget], in width: CGFloat, scale: CGFloat = 1) -> [CGFloat] {
        let narrowest = targets.map { leastWidth($0) * scale }
        let extra = width - total(narrowest)
        guard extra > 0 else { return narrowest }
        let shares = targets.map { $0 == .title ? 2.0 : 1 }
        let share = extra / max(shares.reduce(0, +), 1)
        return zip(narrowest, shares).map { $0 + share * $1 }
    }

    /// The width of columns side by side, with the space between them.
    static func total(_ widths: [CGFloat]) -> CGFloat {
        widths.reduce(0, +) + columnGap * CGFloat(max(widths.count - 1, 0))
    }

    private static func leastWidth(_ target: ColumnTarget) -> CGFloat {
        switch target {
        case .title: 168
        case .status: 124
        case .key: 96
        default: 112
        }
    }
}
