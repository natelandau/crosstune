import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// The Activity card: the period's days with music, shaded by weight in the heatmap ramp, as 12
/// month calendars at compact width and one year grid at regular width. In All time it covers the
/// last 12 months. A tap, the pointer, or the arrow keys show a day's date and parts under the
/// headline; the tapped day is the page's selected date, which the Busiest day highlight also sets.
struct ActivityCard: View {
    let model: StatsModel
    let activity: PeriodStats.Activity
    /// Names the stats `activity` comes from.
    let statsID: PeriodStatsID
    let today: String
    /// Month calendars rather than the year grid.
    let compact: Bool

    @State private var hovered: String?
    @State private var built = ActivityCalendarCache()

    private var isAllTime: Bool { model.period == .allTime }

    var body: some View {
        let (calendar, dayCells) = built.value(activity, id: statsID, today: today)
        StatsCard(
            StatsCopy.activityHeader, systemImage: "calendar", color: .timePlaying,
            headline: Text(StatsCopy.daysWithMusic(activity.activeDays)).monospacedDigit(),
            line: line(calendar), reservesLine: true
        ) {
            Group {
                if compact {
                    ActivityMonths(
                        calendar: calendar, dayCells: dayCells, cellsID: statsID, selected: model.selectedDate,
                        hovered: hovered, tap: tap, hover: hover)
                } else {
                    ActivityYearGrid(
                        calendar: calendar, dayCells: dayCells, cellsID: statsID, selected: model.selectedDate,
                        tap: tap, hover: hover)
                }
            }
            .gridCursor { move($0, in: calendar) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(StatsCopy.activityHeader)
        }
    }

    /// The day under the pointer, else the selected day; else in All time, the card's scope.
    private func line(_ calendar: ActivityCalendar) -> String? {
        let shown = ChartSelection(tapped: model.selectedDate, hovered: hovered).shown
        if let shown, let index = calendar.index(of: shown) {
            return Self.detail(calendar.days[index], today: today)
        }
        return isAllTime ? StatsCopy.lastTwelveMonths : nil
    }

    private func tap(_ date: String) {
        var selection = ChartSelection(tapped: model.selectedDate, hovered: hovered)
        selection.tap(date)
        model.selectedDate = selection.tapped
        hovered = selection.hovered
    }

    private func hover(_ date: String?) { hovered = date }

    private func move(_ key: KeyEquivalent, in calendar: ActivityCalendar) -> String? {
        let next: String? =
            if let step = compact ? GridStep.byRows(key, length: 7) : GridStep.byWeekColumns(key) {
                calendar.date(from: model.selectedDate, movedBy: step)
            } else if key == .home {
                calendar.days.first?.date
            } else if key == .end {
                calendar.end
            } else {
                nil
            }
        guard let next, let index = calendar.index(of: next) else { return nil }
        var selection = ChartSelection(tapped: model.selectedDate, hovered: hovered)
        selection.select(next)
        model.selectedDate = selection.tapped
        hovered = selection.hovered
        return Self.detail(calendar.days[index], today: today)
    }

    /// A day's date and parts; just the date for a day with no music.
    static func detail(_ day: ActivityCalendar.Day, today: String) -> String {
        StatsCopy.activityDayDetail(
            day.activity
                ?? PeriodStats.ActivityDay(
                    date: day.date, playingMs: 0, recordings: 0, tunesAdded: 0, statusChanges: 0, scanViews: 0,
                    weightMs: 0, level: 0),
            today: today)
    }

    /// `days` as heatmap cells after `leadingBlanks` blank slots. A day with music carries its
    /// detail for VoiceOver; a day with none is hidden.
    nonisolated static func cells(_ days: [ActivityCalendar.Day], leadingBlanks: Int, today: String) -> [HeatmapCell?] {
        Array(repeating: nil, count: leadingBlanks)
            + days.map { day in
                HeatmapCell(
                    level: day.activity?.level ?? 0, isDimmed: day.isAfterEnd,
                    label: day.activity.map { StatsCopy.activityDayDetail($0, today: today) })
            }
    }
}

/// The calendar and its day cells, built once per period's stats rather than on every move of the
/// pointer, which redraws the card for its detail line. Each cell's VoiceOver label formats a
/// date, so rebuilding them all per move would be wasted work.
@MainActor
final class ActivityCalendarCache {
    private var key: PeriodStatsID?
    private var built: (calendar: ActivityCalendar, dayCells: [HeatmapCell?])?

    /// The calendar of `activity` and one cell per day of it, in the calendar's order. `id` names
    /// the stats `activity` comes from, and with them the day `today` they were read for.
    func value(_ activity: PeriodStats.Activity, id: PeriodStatsID, today: String) -> (ActivityCalendar, [HeatmapCell?])
    {
        if let built, key == id {
            return (built.calendar, built.dayCells)
        }
        let calendar = ActivityCalendar(activity)
        let dayCells = ActivityCard.cells(calendar.days, leadingBlanks: 0, today: today)
        key = id
        built = (calendar, dayCells)
        return (calendar, dayCells)
    }
}
