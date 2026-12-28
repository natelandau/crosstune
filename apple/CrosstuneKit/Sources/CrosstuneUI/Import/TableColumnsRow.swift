import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// Where the columns of a table are: how wide each one is, and how far all of them are scrolled
/// sideways. The headings and every row draw their columns from it.
@MainActor
@Observable
final class TableColumnsPlacement {
    /// How far the columns are scrolled. Read it through ``offset(in:)``, which keeps it in range.
    private var scrolled: CGFloat = 0
    /// The column that stays in view, also when the widths change, until the person scrolls.
    private var columnInView: Int?
    /// The width that a row has for its columns, or 0 until one is on screen.
    fileprivate(set) var width: CGFloat = 0
    /// The row that the person scrolls, until it comes to rest.
    private var scrollingRow: UUID?

    /// Every row of a layout asks for the same columns.
    @ObservationIgnored private var latest: TableColumnsLayout?
    /// The column that ``reveal(waitingColumn:in:)`` showed last.
    @ObservationIgnored private var revealedColumn: Int?

    fileprivate func layout(_ targets: [ColumnTarget], scale: CGFloat) -> TableColumnsLayout {
        if let latest, latest.isOf(targets, width: width, scale: scale) { return latest }
        let layout = TableColumnsLayout(targets, width: width, scale: scale)
        latest = layout
        return layout
    }

    fileprivate func offset(in layout: TableColumnsLayout) -> CGFloat {
        let offset = min(scrolled, layout.end)
        guard let column = columnInView, layout.widths.indices.contains(column) else { return offset }
        let start = layout.start(of: column)
        return min(max(offset, start + layout.widths[column] - width), start)
    }

    /// The offset once no row scrolls.
    fileprivate func restingOffset(in layout: TableColumnsLayout) -> CGFloat? {
        scrollingRow == nil ? offset(in: layout) : nil
    }

    /// Moves the columns as little as it takes to show all of one.
    fileprivate func reveal(_ column: Int, in layout: TableColumnsLayout) {
        scrolled = offset(in: layout)
        columnInView = column
        scrollingRow = nil
    }

    /// Shows a column that waits for an answer, once for each time that one does. The headings can
    /// leave the screen and come back, which must not undo the person's scrolling.
    fileprivate func reveal(waitingColumn column: Int?, in layout: TableColumnsLayout) {
        guard column != revealedColumn else { return }
        revealedColumn = column
        if let column { reveal(column, in: layout) }
    }

    fileprivate func startScrolling(_ row: UUID, in layout: TableColumnsLayout) {
        scrolled = offset(in: layout)
        columnInView = nil
        scrollingRow = row
    }

    fileprivate func isScrolling(_ row: UUID) -> Bool { scrollingRow == row }

    fileprivate func scroll(_ row: UUID, to offset: CGFloat, in layout: TableColumnsLayout) {
        guard scrollingRow == row else { return }
        scrolled = min(max(offset, 0), layout.end)
    }

    /// Takes a scroll that has no start and no end, such as one from the wheel of an older mouse. A
    /// row that scrolls goes first.
    fileprivate func scroll(by distance: CGFloat, in layout: TableColumnsLayout) {
        guard scrollingRow == nil else { return }
        scrolled = min(max(offset(in: layout) + distance, 0), layout.end)
        columnInView = nil
    }

    fileprivate func endScrolling(_ row: UUID) {
        if scrollingRow == row { scrollingRow = nil }
    }
}

/// The widths of a table's columns in the width that a row has.
private struct TableColumnsLayout {
    let widths: [CGFloat]
    /// How far the columns can scroll, or 0 when all of them fit.
    let end: CGFloat

    private let targets: [ColumnTarget]
    private let width: CGFloat
    private let scale: CGFloat

    @MainActor init(_ targets: [ColumnTarget], width: CGFloat, scale: CGFloat) {
        self.targets = targets
        self.width = width
        self.scale = scale
        widths = ReviewLayout.columnWidths(targets, in: width, scale: scale)
        let excess = ReviewLayout.total(widths) - width
        // Half a point covers the rounding of the shares.
        end = excess > 0.5 ? excess : 0
    }

    func isOf(_ targets: [ColumnTarget], width: CGFloat, scale: CGFloat) -> Bool {
        self.width == width && self.scale == scale && self.targets == targets
    }

    func start(of column: Int) -> CGFloat {
        widths.prefix(column).reduce(0) { $0 + $1 + ReviewLayout.columnGap }
    }
}

/// The columns of one row or of the headings.
///
/// Columns that do not fit scroll sideways, all rows as one: each row draws its columns at the one
/// offset of the ``TableColumnsPlacement``, wherever its own scroll view is, so no two can differ.
/// The scroll view of a row only takes the person's scrolling. One scroll view around all of the rows
/// would draw every row at once.
struct TableColumnsRow<Cell: View>: View {
    private let targets: [ColumnTarget]
    private let placement: TableColumnsPlacement
    private let isHeading: Bool
    private let cell: (Int, CGFloat) -> Cell

    @ScaledMetric private var textScale: CGFloat = 1
    @FocusState private var focusedColumn: Int?
    @AccessibilityFocusState private var spokenColumn: Int?

    /// - Parameters:
    ///   - isHeading: Whether this row has the table's scroll bar, and shows a column that waits.
    ///   - cell: Makes the view of a column, from its place and its width.
    init(
        _ targets: [ColumnTarget], placement: TableColumnsPlacement, isHeading: Bool = false,
        @ViewBuilder cell: @escaping (Int, CGFloat) -> Cell
    ) {
        self.targets = targets
        self.placement = placement
        self.isHeading = isHeading
        self.cell = cell
    }

    var body: some View {
        let layout = placement.layout(targets, scale: textScale)
        let waitingColumn = targets.firstIndex(of: .chooseInstrument)
        SharedSidewaysScroll(placement: placement, layout: layout, showsBar: isHeading) {
            HStack(alignment: .top, spacing: ReviewLayout.columnGap) {
                ForEach(targets.indices, id: \.self) { column in
                    cell(column, layout.widths[column])
                        #if os(macOS)
                            .macFocusTarget($focusedColumn, equals: column)
                        #else
                            .focused($focusedColumn, equals: column)
                        #endif
                        .accessibilityFocused($spokenColumn, equals: column)
                }
            }
        }
        // Takes the width that it is offered, however wide the columns are.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width in
            if placement.width != width { placement.width = width }
        }
        .onChange(of: focusedColumn) { _, column in
            if let column { placement.reveal(column, in: layout) }
        }
        .onChange(of: spokenColumn) { _, column in
            if let column { placement.reveal(column, in: layout) }
        }
        .onChange(of: waitingColumn, initial: true) {
            if isHeading { placement.reveal(waitingColumn: waitingColumn, in: layout) }
        }
    }
}

/// Where a sideways scroll view is, and how far it can go.
private struct SidewaysOffset: Equatable {
    let offset: CGFloat
    let end: CGFloat

    init(_ geometry: ScrollGeometry) {
        offset = geometry.contentOffset.x
        end = max(geometry.contentSize.width - geometry.containerSize.width, 0)
    }

    /// Whether only a change of the widths moved the scroll view here.
    func isClamped(from before: SidewaysOffset) -> Bool {
        abs(offset - min(before.offset, end)) < 0.5
    }
}

extension GeometryProxy {
    /// How far this content of a sideways scroll view is scrolled. A frame starts at the left in every
    /// layout, but a scroll view starts at the leading edge, as the shared offset and a drawn offset do.
    fileprivate func scrolledSideways(_ direction: LayoutDirection) -> CGFloat {
        let space = NamedCoordinateSpace.scrollView(axis: .horizontal)
        let frame = frame(in: space)
        guard direction == .rightToLeft, let room = bounds(of: space) else { return -frame.minX }
        return frame.maxX - room.width
    }
}

/// A sideways scroll view whose content is drawn at the offset that its table shares.
private struct SharedSidewaysScroll<Content: View>: View {
    private let placement: TableColumnsPlacement
    private let layout: TableColumnsLayout
    private let showsBar: Bool
    private let content: Content

    @Environment(\.layoutDirection) private var layoutDirection
    @State private var id = UUID()
    @State private var position = ScrollPosition()
    /// Where this scroll view itself is.
    @State private var current: CGFloat = 0
    /// How far the shared offset was from ``current`` when the person started to scroll here.
    @State private var lead: CGFloat = 0
    /// The offsets that this view asked its scroll view for and that have not come yet, oldest first.
    @State private var requested: [CGFloat] = []

    /// A control draws its focus ring around itself, which the scroll view would cut.
    private static var focusRingRoom: CGFloat { 4 }

    init(
        placement: TableColumnsPlacement, layout: TableColumnsLayout, showsBar: Bool,
        @ViewBuilder content: () -> Content
    ) {
        self.placement = placement
        self.layout = layout
        self.showsBar = showsBar
        self.content = content()
    }

    var body: some View {
        let shared = placement.offset(in: layout)
        ScrollView(.horizontal) {
            content
                .padding(Self.focusRingRoom)
                .visualEffect { [layoutDirection] content, geometry in
                    content.offset(x: geometry.scrolledSideways(layoutDirection) - shared)
                }
        }
        .scrollIndicators(showsBar && layout.end > 0 ? .automatic : .never)
        // The same view when all columns fit, so a field keeps its focus as the width changes.
        .scrollDisabled(layout.end == 0)
        .scrollBounceBehavior(.basedOnSize)
        .scrollPosition($position)
        // The columns stay where they would be with no room around them.
        .padding(-Self.focusRingRoom)
        .onScrollPhaseChange { before, phase in
            switch phase {
            case .idle:
                placement.endScrolling(id)
            case .tracking, .interacting:
                startScrolling()
            default:
                if before == .idle { startScrolling() }
            }
        }
        .onScrollGeometryChange(for: SidewaysOffset.self, of: SidewaysOffset.init) { before, now in
            current = now.offset
            if placement.isScrolling(id) {
                placement.scroll(id, to: now.offset + lead, in: layout)
            } else if !takeRequested(now), !now.isClamped(from: before) {
                placement.scroll(by: now.offset - before.offset, in: layout)
            }
        }
        .onChange(of: followed(shared), initial: true) { _, offset in
            guard let offset, abs(offset - current) >= 0.5 else { return }
            requested.append(offset)
            position.scrollTo(x: offset)
        }
        .onDisappear { placement.endScrolling(id) }
    }

    /// Whether the scroll view came to an offset that this view asked for. It can come there late,
    /// after this view asked for another.
    private func takeRequested(_ now: SidewaysOffset) -> Bool {
        guard let index = requested.firstIndex(where: { abs(min($0, now.end) - now.offset) < 0.5 }) else {
            return false
        }
        requested.removeSubrange(...index)
        return true
    }

    /// The offset that this scroll view itself goes to. The one with the bar follows at once, so the
    /// bar is right; the others wait until the person's scrolling ends.
    private func followed(_ shared: CGFloat) -> CGFloat? {
        showsBar && !placement.isScrolling(id) ? shared : placement.restingOffset(in: layout)
    }

    private func startScrolling() {
        guard !placement.isScrolling(id) else { return }
        // The person's scrolling ends the ones that this view asked for.
        requested = []
        lead = placement.offset(in: layout) - current
        placement.startScrolling(id, in: layout)
    }
}
