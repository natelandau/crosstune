import SwiftUI

/// Lays cards out in rows of equal columns, two unless set, each row as tall as its tallest card,
/// and offers every card its row's full height so the cards of a row line up. With
/// `oneRowMinimumWidth`, the cards share one row instead whenever all of them fit there at their
/// ideal widths, each at least that wide.
struct CardRowsLayout: Layout {
    var horizontalSpacing: CGFloat
    var verticalSpacing: CGFloat
    var columns = 2
    /// Set to let the cards share one row when they all fit in it.
    var oneRowMinimumWidth: CGFloat?
    /// Whether one row also needs room for each card's ideal width. Off, the minimum alone
    /// decides, for cards whose text wraps to fit any width at or above it.
    var oneRowNeedsIdealWidths = true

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
    /// else `columns`.
    private func columnCount(for width: CGFloat?, subviews: Subviews) -> Int {
        guard oneRowMinimumWidth != nil, !subviews.isEmpty else { return columns }
        guard let width else { return subviews.count }
        return Self.columnCount(
            width: width, oneRowCardWidths: subviews.map(idealWidth(of:)), spacing: horizontalSpacing,
            columns: columns)
    }

    /// Every card in one row when `oneRowCardWidths`, with `spacing` between them, fit `width`,
    /// else `columns`.
    nonisolated static func columnCount(
        width: CGFloat, oneRowCardWidths: [CGFloat], spacing: CGFloat, columns: Int
    ) -> Int {
        let oneRowWidth = oneRowCardWidths.reduce(0, +) + spacing * CGFloat(max(oneRowCardWidths.count - 1, 0))
        return oneRowWidth <= width ? oneRowCardWidths.count : columns
    }

    /// A card's ideal width, and at least the one-row minimum when there is one. With
    /// `oneRowNeedsIdealWidths` off, the minimum alone.
    private func idealWidth(of subview: LayoutSubview) -> CGFloat {
        if !oneRowNeedsIdealWidths, let oneRowMinimumWidth { return oneRowMinimumWidth }
        return max(subview.sizeThatFits(.unspecified).width, oneRowMinimumWidth ?? 0)
    }
}
