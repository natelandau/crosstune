import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// The Activity calendar at compact width: 12 month calendars, three across, each a week per row
/// from Sunday.
struct ActivityMonths: View {
    let calendar: ActivityCalendar
    /// One cell per day of `calendar`.
    let dayCells: [HeatmapCell?]
    /// Names the stats `dayCells` were built from.
    let cellsID: PeriodStatsID
    let selected: String?
    /// The day under the pointer, so leaving one month clears it only when it is that month's.
    let hovered: String?
    let tap: (String) -> Void
    let hover: (String?) -> Void

    @Environment(\.spacing) private var spacing

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: spacing(12), alignment: .top), count: 3),
            alignment: .leading, spacing: spacing(14)
        ) {
            ForEach(calendar.months, id: \.month) { month in
                VStack(alignment: .leading, spacing: spacing(4)) {
                    Text(StatsCopy.monthLabel(month.month))
                        .font(.platform(.caption))
                        .foregroundStyle(.textSecondary)
                        .accessibilityHidden(true)
                    grid(month)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(StatsCopy.monthLabel(month.month))
            }
        }
    }

    private func grid(_ month: ActivityCalendar.Month) -> some View {
        let lead = month.leadingBlanks
        let start = month.days.first.flatMap { calendar.index(of: $0.date) } ?? 0
        let cells = [HeatmapCell?](repeating: nil, count: lead) + dayCells[start..<(start + month.days.count)]
        let selectedIndex = selected.flatMap { date in month.days.firstIndex { $0.date == date } }
        return HeatmapGrid(
            layout: HeatmapLayout(columns: 7, rows: (cells.count + 6) / 7, gap: 2, byColumns: false),
            cells: cells, cellsID: cellsID, selected: selectedIndex.map { $0 + lead },
            tap: { tap(month.days[$0 - lead].date) },
            hover: { cell in
                if let cell {
                    hover(month.days[cell - lead].date)
                } else if hovered?.hasPrefix(month.month) == true {
                    hover(nil)
                }
            })
    }
}
