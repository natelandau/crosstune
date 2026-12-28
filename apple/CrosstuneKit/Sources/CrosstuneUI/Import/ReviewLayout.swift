import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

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
    /// get twice the room of any other column. A table whose columns do not fit scrolls sideways, and
    /// `width` then ends inside a column, which shows that there are more.
    ///
    /// - Parameter scale: How much larger than usual the text is.
    @MainActor
    static func columnWidths(_ targets: [ColumnTarget], in width: CGFloat, scale: CGFloat = 1) -> [CGFloat] {
        let narrowest = targets.map { leastWidth($0) * scale }
        let extra = width - total(narrowest)
        guard extra > 0 else { return cut(narrowest, at: width) }
        let shares = targets.map { $0 == .title ? 2.0 : 1 }
        let share = extra / max(shares.reduce(0, +), 1)
        return zip(narrowest, shares).map { $0 + share * $1 }
    }

    /// Widens the first columns until `width` ends in the middle of the one after them.
    private static func cut(_ widths: [CGFloat], at width: CGFloat) -> [CGFloat] {
        let middles = widths.indices.map { total(Array(widths[...$0])) - widths[$0] / 2 }
        guard let last = middles.lastIndex(where: { $0 <= width }), last > 0 else { return widths }
        let share = (width - middles[last]) / CGFloat(last)
        return widths.enumerated().map { $0 < last ? $1 + share : $1 }
    }

    /// The width of columns side by side, with the space between them.
    static func total(_ widths: [CGFloat]) -> CGFloat {
        widths.reduce(0, +) + columnGap * CGFloat(max(widths.count - 1, 0))
    }

    @MainActor private static func leastWidth(_ target: ColumnTarget) -> CGFloat {
        let usual: CGFloat =
            switch target {
            case .title: 168
            case .status: 124
            case .key: 96
            default: 112
            }
        #if os(macOS)
            // The menu over the column shows its label on one line.
            return max(usual, MacPopUpStyle.width(ofValue: target.label))
        #else
            return usual
        #endif
    }
}

#if os(macOS)
    /// Places the questions of a review beside its tunes where there is room, else over them. Both
    /// keep their place in the view tree, so a field in use keeps its focus and its text.
    ///
    /// It takes three views: the questions, the tunes, and an empty one that it makes as high as the
    /// space that the questions need over the tunes.
    struct QuestionsAndTunesLayout: Layout {
        let hasQuestions: Bool
        /// Where the tunes stand, or nil for right under the questions.
        let tunesTop: CGFloat?
        /// The space under questions that are over the tunes.
        let spacing: CGFloat

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            let width = proposal.replacingUnspecifiedDimensions().width
            let (questions, tunes) = sizes(subviews, in: width)
            let tunesBottom = (tunesTop ?? needed(for: questions, in: width)) + tunes.height
            return CGSize(
                width: width, height: isBeside(in: width) ? max(questions.height, tunesBottom) : tunesBottom)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let (questions, tunes) = sizes(subviews, in: bounds.width)
            let needed = needed(for: questions, in: bounds.width)
            let tunesTop = tunesTop ?? needed
            let isBeside = isBeside(in: bounds.width)
            // Free space that holds the tunes in place is over the questions, not under them.
            subviews[0].place(
                at: CGPoint(
                    x: isBeside ? bounds.maxX - ReviewLayout.questionsWidth : bounds.minX,
                    y: bounds.minY + max(tunesTop - needed, 0)),
                proposal: ProposedViewSize(width: questionsWidth(in: bounds.width), height: questions.height))
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + tunesTop),
                proposal: ProposedViewSize(width: tunesWidth(in: bounds.width), height: tunes.height))
            subviews[2].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: needed))
        }

        /// The space that the questions need over the tunes.
        private func needed(for questions: CGSize, in width: CGFloat) -> CGFloat {
            hasQuestions && !isBeside(in: width) ? questions.height + spacing : 0
        }

        private func isBeside(in width: CGFloat) -> Bool {
            hasQuestions && ReviewLayout.placesQuestionsBeside(width: width)
        }

        private func questionsWidth(in width: CGFloat) -> CGFloat {
            isBeside(in: width) ? ReviewLayout.questionsWidth : width
        }

        private func tunesWidth(in width: CGFloat) -> CGFloat {
            isBeside(in: width) ? width - ReviewLayout.questionsWidth - ReviewLayout.gap : width
        }

        private func sizes(_ subviews: Subviews, in width: CGFloat) -> (questions: CGSize, tunes: CGSize) {
            (
                subviews[0].sizeThatFits(ProposedViewSize(width: questionsWidth(in: width), height: nil)),
                subviews[1].sizeThatFits(ProposedViewSize(width: tunesWidth(in: width), height: nil))
            )
        }
    }
#endif
