import SwiftUI

/// Lays cards out in rows of two equal columns, each row as tall as its tallest card, and offers
/// every card its row's full height so the cards of a row line up. With `oneRowMinimumWidth`, the
/// cards share one row instead whenever all of them fit there at their ideal widths, each at least
/// that wide.
struct CardRowsLayout: Layout {
    var horizontalSpacing: CGFloat
    var verticalSpacing: CGFloat
    /// Set to let the cards share one row when they all fit in it.
    var oneRowMinimumWidth: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: proposal.width, subviews: subviews)
        let height = rows.heights.reduce(0, +) + verticalSpacing * CGFloat(max(rows.heights.count - 1, 0))
        let width =
            proposal.width
            ?? rows.columnWidth * CGFloat(rows.columns) + horizontalSpacing * CGFloat(rows.columns - 1)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = rows(for: bounds.width, subviews: subviews)
        var y = bounds.minY
        for (row, height) in rows.heights.enumerated() {
            for column in 0..<rows.columns {
                let index = row * rows.columns + column
                guard subviews.indices.contains(index) else { break }
                let x = bounds.minX + CGFloat(column) * (rows.columnWidth + horizontalSpacing)
                subviews[index].place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: rows.columnWidth, height: height))
            }
            y += height + verticalSpacing
        }
    }

    /// How the cards divide into columns and rows.
    private struct Rows {
        let columns: Int
        let columnWidth: CGFloat
        let heights: [CGFloat]
    }

    /// The rows for a layout `width` wide, or at the cards' ideal widths when nil.
    private func rows(for width: CGFloat?, subviews: Subviews) -> Rows {
        let columns = columnCount(for: width, subviews: subviews)
        let columnWidth: CGFloat =
            if let width {
                max((width - horizontalSpacing * CGFloat(columns - 1)) / CGFloat(columns), 0)
            } else {
                subviews.map(idealWidth(of:)).max() ?? 0
            }
        let proposal = ProposedViewSize(width: columnWidth, height: nil)
        let heights = stride(from: 0, to: subviews.count, by: columns).map { start in
            let row = subviews[start..<min(start + columns, subviews.count)]
            return row.map { $0.sizeThatFits(proposal).height }.max() ?? 0
        }
        return Rows(columns: columns, columnWidth: columnWidth, heights: heights)
    }

    /// Every card in one row when a minimum is set and the cards' ideal widths fit `width`,
    /// else two.
    private func columnCount(for width: CGFloat?, subviews: Subviews) -> Int {
        guard oneRowMinimumWidth != nil, !subviews.isEmpty else { return 2 }
        guard let width else { return subviews.count }
        let oneRowWidth =
            subviews.map(idealWidth(of:)).reduce(0, +) + horizontalSpacing * CGFloat(subviews.count - 1)
        return oneRowWidth <= width ? subviews.count : 2
    }

    /// A card's ideal width, and at least the one-row minimum when there is one.
    private func idealWidth(of subview: LayoutSubview) -> CGFloat {
        max(subview.sizeThatFits(.unspecified).width, oneRowMinimumWidth ?? 0)
    }
}
