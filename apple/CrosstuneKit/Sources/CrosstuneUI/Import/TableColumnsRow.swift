import CrosstuneCommands
import SwiftUI

/// What the headings and the rows of a table share, so their columns line up.
@MainActor
@Observable
final class TableColumnsPlacement {
    /// How far the columns are scrolled sideways.
    fileprivate(set) var offset: CGFloat = 0
    /// The width that a row has for its columns.
    fileprivate(set) var width: CGFloat = 0
}

/// The columns of one row or of the headings. They scroll sideways, together with those of every
/// other row, only when they do not fit. One scroll view around all of the rows would draw every row
/// at once.
struct TableColumnsRow<Cells: View>: View {
    private let targets: [ColumnTarget]
    private let placement: TableColumnsPlacement
    private let cells: ([CGFloat]) -> Cells

    @ScaledMetric private var textScale: CGFloat = 1

    /// - Parameter cells: Makes a view for each column, from their widths.
    init(
        _ targets: [ColumnTarget], placement: TableColumnsPlacement,
        @ViewBuilder cells: @escaping ([CGFloat]) -> Cells
    ) {
        self.targets = targets
        self.placement = placement
        self.cells = cells
    }

    var body: some View {
        let widths = ReviewLayout.columnWidths(targets, in: placement.width, scale: textScale)
        let row = HStack(alignment: .top, spacing: ReviewLayout.columnGap) { cells(widths) }
        Group {
            // Half a point covers the rounding of the shares.
            if ReviewLayout.total(widths) > placement.width + 0.5 {
                SharedSidewaysScroll(placement: placement) { row }
            } else {
                row
            }
        }
        // Takes the width that it is offered, however wide the columns are.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width in
            if placement.width != width { placement.width = width }
        }
    }
}

/// A sideways scroll view that stays level with the others of its table.
private struct SharedSidewaysScroll<Content: View>: View {
    private let placement: TableColumnsPlacement
    private let content: Content

    @State private var position = ScrollPosition()
    @State private var phase = ScrollPhase.idle
    /// Where this row is scrolled to.
    @State private var current: CGFloat = 0
    /// The offset that another row asked of this one, until this one has it.
    @State private var requested: CGFloat?

    init(placement: TableColumnsPlacement, @ViewBuilder content: () -> Content) {
        self.placement = placement
        self.content = content()
    }

    var body: some View {
        ScrollView(.horizontal) { content }
            .scrollIndicators(.never)
            .scrollPosition($position)
            .scrollBounceBehavior(.basedOnSize)
            .onScrollPhaseChange { _, phase in self.phase = phase }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let end = max(geometry.contentSize.width - geometry.containerSize.width, 0)
                return min(max(geometry.contentOffset.x, 0), end)
            } action: { _, offset in
                share(offset)
            }
            .onChange(of: placement.offset, initial: true) { _, offset in follow(offset) }
    }

    /// Moves the other rows too, when the person scrolled this one or moved the focus along it.
    private func share(_ offset: CGFloat) {
        current = offset
        if let requested, phase == .idle {
            if abs(requested - offset) < 1 { self.requested = nil }
            return
        }
        requested = nil
        if abs(placement.offset - offset) >= 1 { placement.offset = offset }
    }

    private func follow(_ offset: CGFloat) {
        guard phase == .idle, abs(current - offset) >= 1 else { return }
        requested = offset
        position.scrollTo(x: offset)
    }
}
