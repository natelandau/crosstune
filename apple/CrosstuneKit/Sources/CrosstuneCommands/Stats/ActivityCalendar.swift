import CrosstuneStore
import CrosstuneVocabulary

/// The Activity card's calendar: every day of the 12 months from the first of the period's first
/// month, with the period's active days in place and the empty days filled in, so a view lays the
/// days out without date arithmetic of its own.
public struct ActivityCalendar: Equatable, Sendable {
    public struct Day: Equatable, Sendable {
        /// `YYYY-MM-DD`.
        public let date: String
        /// Nil for a day with no music.
        public let activity: PeriodStats.ActivityDay?
        /// After the period's last day, such as the rest of the current year: shown, never chosen.
        public let isAfterEnd: Bool
    }

    public struct Month: Equatable, Sendable {
        /// `YYYY-MM`.
        public let month: String
        /// The blank cells before the 1st in a week that starts on Sunday.
        public let leadingBlanks: Int
        public let days: [Day]
    }

    /// Every day, oldest first.
    public let days: [Day]
    public let months: [Month]
    /// The blank cells before the first day in a week that starts on Sunday.
    public let leadingBlanks: Int
    /// The last day that can be chosen: the period's end.
    public let end: String

    public init(_ activity: PeriodStats.Activity) {
        let byDate = Dictionary(activity.days.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        let first = String(activity.start.prefix(7))
        let months = monthsBetween(first, addMonths(first, 11))
        var all: [Day] = []
        var calendarMonths: [Month] = []
        for month in months {
            guard let start = PlainDate("\(month)-01"), let last = PlainDate(monthEnd(month)) else {
                assertionFailure("ActivityCalendar expects a YYYY-MM-DD start")
                continue
            }
            let days = (start.daysSinceEpoch...last.daysSinceEpoch).map { offset in
                let date = PlainDate(daysSinceEpoch: offset).text
                return Day(date: date, activity: byDate[date], isAfterEnd: precedes(activity.end, date))
            }
            calendarMonths.append(Month(month: month, leadingBlanks: start.weekday, days: days))
            all += days
        }
        days = all
        self.months = calendarMonths
        leadingBlanks = calendarMonths.first?.leadingBlanks ?? 0
        end = activity.end
    }

    /// The position of `date` in ``days``, or nil for a date outside the calendar.
    public func index(of date: String) -> Int? {
        guard let first = days.first.flatMap({ PlainDate($0.date) }), let day = PlainDate(date) else { return nil }
        let index = day.daysSinceEpoch - first.daysSinceEpoch
        return days.indices.contains(index) ? index : nil
    }

    /// The day `delta` days from `date`, kept between the first day and the period's end. With no
    /// `date`, the period's end, the day a musician looks for first.
    public func date(from date: String?, movedBy delta: Int) -> String? {
        guard let endIndex = index(of: end) else { return nil }
        guard let date, let start = index(of: date) else { return end }
        return days[(start + delta).clamped(min: 0, max: endIndex)].date
    }
}
