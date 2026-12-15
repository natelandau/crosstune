import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import SwiftUI

/// The When you play card: a row per weekday, Monday first, of 24 hours, shaded in the heatmap
/// ramp by the time playing recordings and the recordings made in each. The headline names the
/// busiest weekday and part of the day. A tap, the pointer, or the arrow keys show a cell's
/// weekday, hour, and time under the headline.
struct WhenYouPlayCard: View {
    /// 7 rows, Monday first, of 24 hours, in ms.
    let hours: [[Int]]
    let busiest: PeriodStats.BusiestTime
    /// Names the stats `hours` come from.
    let statsID: PeriodStatsID

    @State private var selection = ChartSelection<Int>()
    /// The grid's size, which sets each weekday name's row to its row of cells and each hour
    /// label over its column.
    @State private var gridSize = CGSize.zero
    @State private var cells = PeriodStatsCache<[HeatmapCell?]>()
    @Environment(\.spacing) private var spacing
    @ScaledMetric(relativeTo: .caption2) private var rowLabelWidth: CGFloat = 26

    private static let hoursPerDay = 24
    private static let gap: CGFloat = 2
    /// The hours labeled under the grid: its two ends, and every six hours between.
    private static let labeledHours = [0, 6, 12, 18, 23]

    /// A cell's step of the heatmap ramp, by its share of the busiest cell: 0 for an empty cell.
    nonisolated static func level(_ ms: Int, busiest: Int) -> Int {
        guard ms > 0, busiest > 0 else { return 0 }
        let share = Double(ms) / Double(busiest)
        return share <= 0.25 ? 1 : share <= 0.5 ? 2 : share <= 0.75 ? 3 : 4
    }

    var body: some View {
        let values = hours.flatMap { $0 }
        let busiestMs = values.max() ?? 0
        StatsCard(
            StatsCopy.whenYouPlayHeader, systemImage: "clock", color: .timePlaying,
            headline: Text(StatsCopy.busiestTimeHeadline(busiest)),
            line: selection.shown.map { detail($0, values: values) }, reservesLine: true
        ) {
            HStack(alignment: .top, spacing: spacing(4)) {
                weekdayNames
                VStack(alignment: .leading, spacing: spacing(4)) {
                    HeatmapGrid(
                        layout: layout,
                        cells: cells.value(id: statsID) {
                            values.indices.map { cell in
                                HeatmapCell(
                                    level: Self.level(values[cell], busiest: busiestMs),
                                    label: values[cell] > 0 ? detail(cell, values: values) : nil)
                            }
                        },
                        cellsID: statsID,
                        selected: selection.tapped,
                        tap: { selection.tap($0) },
                        hover: { selection.hover($0) }
                    )
                    .onGeometryChange(for: CGSize.self) {
                        $0.size
                    } action: {
                        gridSize = $0
                    }
                    hourLabels
                }
            }
            .gridCursor { move($0, values: values, busiestMs: busiestMs) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(StatsCopy.whenYouPlayHeader)
        }
    }

    private var layout: HeatmapLayout {
        HeatmapLayout(columns: Self.hoursPerDay, rows: hours.count, gap: Self.gap, byColumns: false)
    }

    /// One short weekday name per row, each as tall as its row of cells.
    private var weekdayNames: some View {
        let rows = CGFloat(max(hours.count, 1))
        let rowHeight = max((gridSize.height - Self.gap * (rows - 1)) / rows, 0)
        return VStack(alignment: .leading, spacing: Self.gap) {
            ForEach(hours.indices, id: \.self) { weekday in
                Text(StatsCopy.weekdayShortName(weekday))
                    .font(.platform(.caption2))
                    .foregroundStyle(.textSecondary)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: rowHeight)
            }
        }
        .frame(width: rowLabelWidth)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityHidden(true)
    }

    /// Each labeled hour centered under its column, kept inside the grid's edges.
    private var hourLabels: some View {
        let width = gridSize.width
        return ZStack(alignment: .topLeading) {
            ForEach(Self.labeledHours, id: \.self) { hour in
                let center = layout.frame(of: hour, in: gridSize).midX
                Text(StatsCopy.hourLabel(hour))
                    .fixedSize()
                    .alignmentGuide(.leading) { label in
                        -(center - label.width / 2).clamped(min: 0, max: max(width - label.width, 0))
                    }
            }
        }
        .frame(width: width, alignment: .leading)
        .font(.platform(.caption2))
        .monospacedDigit()
        .foregroundStyle(.textSecondary)
        // Larger labels run into each other over a phone-width grid.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityHidden(true)
    }

    private func detail(_ cell: Int, values: [Int]) -> String {
        StatsCopy.hourCellDetail(
            weekday: cell / Self.hoursPerDay, hour: cell % Self.hoursPerDay,
            ms: values.indices.contains(cell) ? values[cell] : 0)
    }

    /// The first arrow lands on the busiest hour, the cell the headline names.
    private func move(_ key: KeyEquivalent, values: [Int], busiestMs: Int) -> String? {
        let last = values.count - 1
        guard last >= 0 else { return nil }
        let next: Int
        if let step = GridStep.byRows(key, length: Self.hoursPerDay) {
            next = selection.tapped.map { $0 + step } ?? values.firstIndex(of: busiestMs) ?? 0
        } else if key == .home {
            next = 0
        } else if key == .end {
            next = last
        } else {
            return nil
        }
        let cell = next.clamped(min: 0, max: last)
        selection.select(cell)
        return detail(cell, values: values)
    }
}
