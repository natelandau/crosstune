import CrosstuneCommands
import CrosstuneDesign
import SwiftUI

/// A month of a Gregorian year, the calendar a partial recorded date is stored in.
struct CalendarMonth: Comparable, Hashable, Sendable {
    let year: Int
    /// 1 for January through 12 for December.
    let month: Int

    /// Years before this one are not stored dates, matching the web.
    static let earliestYear = 1000

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }

    /// This month in `calendar`, the latest a month or year grid accepts. Pass the device's
    /// calendar and zone, so the last evening of a month west of UTC still offers that month and
    /// never the next.
    static func latest(at now: Date = .now, calendar: Calendar = CalendarDay.gregorian) -> CalendarMonth {
        let parts = zonedCalendar(calendar.timeZone).dateComponents([.year, .month], from: now)
        return CalendarMonth(year: parts.year ?? 1, month: parts.month ?? 1)
    }
}

/// A date field's Month view: the twelve months of one year, with arrows to change the year and
/// This Month and, when `onClear` is set, Clear Date under them. Months after `latest` are dimmed
/// and cannot be picked. It closes nothing itself.
struct MonthGrid: View {
    let selection: CalendarMonth?
    let latest: CalendarMonth
    let onPick: (CalendarMonth) -> Void
    let onClear: (() -> Void)?

    @Environment(\.spacing) private var spacing
    @Environment(\.locale) private var locale
    /// The year the grid shows, which the arrows change without picking anything.
    @State private var shownYear: Int

    static let previousYear = StatsCopy.previousYear
    static let nextYear = StatsCopy.nextYear

    /// - Parameter showing: The year to open on, such as the year of a date with no month yet. Nil
    ///   opens on `latest`.
    init(
        selection: CalendarMonth?, showing: Int?, latest: CalendarMonth,
        onPick: @escaping (CalendarMonth) -> Void, onClear: (() -> Void)?
    ) {
        self.selection = selection
        self.latest = latest
        self.onPick = onPick
        self.onClear = onClear
        _shownYear = State(initialValue: Self.openingYear(showing: selection?.year ?? showing, latest: latest))
    }

    /// The year the grid opens on: the date's own year, or this year for an empty date. A stored
    /// year later than this one opens on this one, where every month can be seen.
    static func openingYear(showing year: Int?, latest: CalendarMonth) -> Int {
        min(year ?? latest.year, latest.year)
    }

    var body: some View {
        let names = MonthNames(locale: locale)
        VStack(spacing: spacing(8)) {
            GridHeader(
                title: String(shownYear),
                previous: GridArrow(label: Self.previousYear, isEnabled: shownYear > CalendarMonth.earliestYear) {
                    shownYear -= 1
                },
                next: GridArrow(label: Self.nextYear, isEnabled: shownYear < latest.year) { shownYear += 1 })
            GridCells {
                ForEach(1...12, id: \.self) { number in
                    let month = CalendarMonth(year: shownYear, month: number)
                    GridCell(
                        title: names.short[number - 1], accessibilityName: names.full(month),
                        isSelected: month == selection, isCurrent: month == latest, isAvailable: month <= latest
                    ) { onPick(month) }
                }
            }
            DateFieldFooter(pickTitle: DateFieldText.thisMonth, onPick: pickThisMonth, onClear: onClear)
        }
    }

    private func pickThisMonth() {
        shownYear = latest.year
        onPick(latest)
    }
}

/// The months' names in a field's locale, built once per grid rather than per cell. The grid
/// holds Gregorian months, so the names come from that calendar whatever calendar the device
/// uses.
private struct MonthNames {
    let short: [String]
    private let calendar: Calendar
    private let style: Date.FormatStyle

    init(locale: Locale) {
        var calendar = zonedCalendar(.gmt)
        calendar.locale = locale
        self.calendar = calendar
        short = calendar.shortStandaloneMonthSymbols
        style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: .gmt)
            .month(.wide).year()
    }

    /// The month and year in full, as VoiceOver reads a month: "September 2026".
    func full(_ month: CalendarMonth) -> String {
        guard let date = calendar.date(from: DateComponents(year: month.year, month: month.month, day: 1)) else {
            preconditionFailure("Expected a Gregorian month to have a first day")
        }
        return date.formatted(style)
    }
}

/// A date field's Year view: twelve years, with arrows to move by twelve and This Year and, when
/// `onClear` is set, Clear Date under them. Years after `latest` are dimmed and cannot be picked. It
/// closes nothing itself.
struct YearGrid: View {
    let selection: Int?
    let latest: Int
    let onPick: (Int) -> Void
    let onClear: (() -> Void)?

    @Environment(\.spacing) private var spacing
    /// The first year the grid shows, which the arrows change without picking anything.
    @State private var firstYear: Int

    private static let yearsShown = 12
    static let previousYears = "Previous 12 Years"
    static let nextYears = "Next 12 Years"

    init(selection: Int?, latest: Int, onPick: @escaping (Int) -> Void, onClear: (() -> Void)?) {
        self.selection = selection
        self.latest = latest
        self.onPick = onPick
        self.onClear = onClear
        _firstYear = State(initialValue: Self.firstYear(showing: min(selection ?? latest, latest)))
    }

    var body: some View {
        let lastYear = firstYear + Self.yearsShown - 1
        VStack(spacing: spacing(8)) {
            GridHeader(
                title: "\(firstYear) \u{2013} \(lastYear)",
                previous: GridArrow(label: Self.previousYears, isEnabled: firstYear > CalendarMonth.earliestYear) {
                    firstYear -= Self.yearsShown
                },
                next: GridArrow(label: Self.nextYears, isEnabled: lastYear < latest) {
                    firstYear += Self.yearsShown
                })
            GridCells {
                ForEach(firstYear...lastYear, id: \.self) { year in
                    GridCell(
                        title: String(year), accessibilityName: String(year), isSelected: year == selection,
                        isCurrent: year == latest, isAvailable: year <= latest && year >= CalendarMonth.earliestYear
                    ) { onPick(year) }
                }
            }
            DateFieldFooter(pickTitle: DateFieldText.thisYear, onPick: pickThisYear, onClear: onClear)
        }
    }

    private func pickThisYear() {
        firstYear = Self.firstYear(showing: latest)
        onPick(latest)
    }

    /// The first year of the page the grid opens on to show `year`: the start of its decade. The
    /// arrows then move by twelve years, so later pages start anywhere in a decade.
    static func firstYear(showing year: Int) -> Int {
        max(CalendarMonth.earliestYear, year - year % 10)
    }
}

/// An arrow of a grid's header: its VoiceOver name, whether it can move, and the move.
private struct GridArrow {
    let label: String
    let isEnabled: Bool
    let action: () -> Void
}

/// The year or the years a grid shows, between the arrows that change them.
private struct GridHeader: View {
    let title: String
    let previous: GridArrow
    let next: GridArrow

    var body: some View {
        HStack {
            arrow(previous, systemImage: "chevron.left")
            Spacer(minLength: 0)
            Text(title)
                .font(PageStyle.body.weight(.semibold))
                .monospacedDigit()
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            arrow(next, systemImage: "chevron.right")
        }
    }

    private func arrow(_ arrow: GridArrow, systemImage: String) -> some View {
        StepArrowButton(label: arrow.label, systemImage: systemImage, isEnabled: arrow.isEnabled, action: arrow.action)
    }
}

/// Three columns of equal width, as the system's month and year pickers lay them out.
private struct GridCells<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.spacing) private var spacing

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: spacing(8)), count: 3), spacing: spacing(8)
        ) {
            content
        }
    }
}

/// One month or year, a choice chip that fills the column. The current one is in the accent, as
/// the calendar marks today, and one that cannot be picked is dimmed.
private struct GridCell: View {
    let title: String
    let accessibilityName: String
    let isSelected: Bool
    let isCurrent: Bool
    let isAvailable: Bool
    let action: () -> Void

    var body: some View {
        Chip(
            .choice(isChosen: isSelected), labelColor: isCurrent && !isSelected ? Palette.accent : nil,
            action: action
        ) {
            Text(title)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
        }
        .disabled(!isAvailable)
        .accessibilityLabel(accessibilityName)
    }
}
