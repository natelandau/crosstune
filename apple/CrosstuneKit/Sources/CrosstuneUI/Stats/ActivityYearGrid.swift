import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// The Activity calendar at regular width: a column per week from Sunday, with the short month
/// over the week that holds its 1st.
struct ActivityYearGrid: View {
    let calendar: ActivityCalendar
    let today: String
    let selected: String?
    let tap: (String) -> Void
    let hover: (String?) -> Void

    @Environment(\.spacing) private var spacing

    fileprivate static let gap: CGFloat = 2

    var body: some View {
        let lead = calendar.leadingBlanks
        let cells = ActivityCard.cells(calendar.days, leadingBlanks: lead)
        let layout = HeatmapLayout(columns: (cells.count + 6) / 7, rows: 7, gap: Self.gap, byColumns: true)
        VStack(alignment: .leading, spacing: spacing(4)) {
            ActivityWeekLabels(calendar: calendar).equatable()
            HeatmapGrid(
                layout: layout, cells: cells, selected: selected.flatMap(calendar.index(of:)).map { $0 + lead },
                label: { [calendar, today] in
                    calendar.days.indices.contains($0 - lead)
                        ? ActivityCard.label(calendar.days[$0 - lead], today: today) : nil
                },
                tap: { tap(calendar.days[$0 - lead].date) },
                hover: { cell in hover(cell.map { calendar.days[$0 - lead].date }) })
        }
    }
}

/// The month over each week's column, read once per calendar.
private struct ActivityWeekLabels: View, Equatable {
    let calendar: ActivityCalendar

    var body: some View {
        HStack(spacing: ActivityYearGrid.gap) {
            ForEach(StatsCopy.weekMonthLabels(calendar).enumerated(), id: \.offset) { _, label in
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 0)
                    .overlay(alignment: .leading) {
                        if let label {
                            Text(label).font(.platform(.caption2)).foregroundStyle(.textSecondary).fixedSize()
                        }
                    }
            }
        }
        .frame(height: 14)
        // Each label overhangs a column a few points wide, so larger type would run labels together.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityHidden(true)
    }
}
