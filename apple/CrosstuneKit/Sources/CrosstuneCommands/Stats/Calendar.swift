import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// A calendar day with no zone. Arithmetic runs on days since 1970-01-01, so a day is always one
/// day long whatever the musician's zone does around a clock change.
struct PlainDate {
    let year: Int
    let month: Int
    let day: Int

    /// Reads `YYYY-MM-DD`, or the date part of a longer string.
    init?(_ text: String) {
        let parts = text.prefix(10).split(separator: "-")
        guard parts.count == 3, let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    var daysSinceEpoch: Int { daysFromCivil(year: year, month: month, day: day) }

    // Howard Hinnant's civil_from_days, the inverse of ``daysFromCivil(year:month:day:)``.
    init(daysSinceEpoch days: Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let month = shiftedMonth + (shiftedMonth < 10 ? 3 : -9)
        self.init(
            year: yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month: month,
            day: dayOfYear - (153 * shiftedMonth + 2) / 5 + 1)
    }

    /// 0 for Sunday through 6 for Saturday.
    var weekday: Int { floorMod(daysSinceEpoch + 4, 7) }  // 1970-01-01 was a Thursday.

    var text: String { String(format: "%04d-%02d-%02d", year, month, day) }
}

func floorMod(_ value: Int, _ divisor: Int) -> Int {
    ((value % divisor) + divisor) % divisor
}

/// A Gregorian calendar in `zone`. A computation builds one and passes it down, since building a
/// calendar costs far more than reading an instant with it.
public func zonedCalendar(_ zone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar
}

/// A Gregorian calendar in the input's zone, or in GMT for a zone the device does not know.
func zonedCalendar(_ input: StatsInput) -> Calendar {
    zonedCalendar(TimeZone(identifier: input.timeZone) ?? .gmt)
}

/// The calendar reading of `timestamp` in `calendar`'s zone, and its milliseconds into the
/// second. Every local reading goes through here, so the date an instant counts on and its hour
/// never drift.
private func wallClock(
    _ timestamp: Timestamp, in calendar: Calendar, _ components: Set<Calendar.Component>
) -> (parts: DateComponents, millisecond: Int) {
    let millisecond = floorMod(Int(timestamp.milliseconds), 1000)
    let seconds = (Int(timestamp.milliseconds) - millisecond) / 1000
    // Whole seconds, so a floating-point fraction never tips the reading into the next second.
    // Modern zone offsets are whole seconds, so the UTC milliseconds are the local ones.
    let parts = calendar.dateComponents(components, from: Date(timeIntervalSince1970: Double(seconds)))
    return (parts, millisecond)
}

/// The local date of `timestamp` in `calendar`'s zone.
func localPlainDate(_ timestamp: Timestamp, in calendar: Calendar) -> PlainDate? {
    let parts = wallClock(timestamp, in: calendar, [.year, .month, .day]).parts
    guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
    return PlainDate(year: year, month: month, day: day)
}

/// The local date of an ISO 8601 instant in `calendar`'s zone, `YYYY-MM-DD`.
func localDate(_ instant: String, in calendar: Calendar) -> String? {
    Timestamp(iso: instant).flatMap { localPlainDate($0, in: calendar) }?.text
}

/// The local date of an ISO 8601 instant in `zone`, `YYYY-MM-DD`, for a one-off reading. A
/// computation that reads many instants builds one calendar with ``zonedCalendar(_:)-(TimeZone)``.
public func localDate(_ instant: String, in zone: TimeZone) -> String? {
    localDate(instant, in: zonedCalendar(zone))
}

/// The local date of `timestamp` in `zone`, `YYYY-MM-DD`, for a one-off reading.
public func localDate(_ timestamp: Timestamp, in zone: TimeZone) -> String? {
    localPlainDate(timestamp, in: zonedCalendar(zone))?.text
}

/// The `YYYY-MM` that is `count` months after `month`; negative counts go back.
func addMonths(_ month: String, _ count: Int) -> String {
    let parts = month.split(separator: "-")
    let index = (Int(parts[0]) ?? 0) * 12 + (Int(parts[1]) ?? 1) - 1 + count
    let year = Int((Double(index) / 12).rounded(.down))
    return String(format: "%04d-%02d", year, floorMod(index, 12) + 1)
}

/// Every `YYYY-MM` from `first` through `last`, inclusive.
func monthsBetween(_ first: String, _ last: String) -> [String] {
    var months: [String] = []
    var month = first
    while !precedes(last, month) {
        months.append(month)
        month = addMonths(month, 1)
    }
    return months
}

/// The last `YYYY-MM-DD` of a `YYYY-MM`.
func monthEnd(_ month: String) -> String {
    guard let first = PlainDate("\(addMonths(month, 1))-01") else {
        assertionFailure("monthEnd expects a YYYY-MM month")
        return month
    }
    return PlainDate(daysSinceEpoch: first.daysSinceEpoch - 1).text
}

/// A year as the four digits a `YYYY-MM-DD` date starts with.
func yearLabel(_ year: Int) -> String {
    String(format: "%04d", year)
}

/// The year a `YYYY-MM-DD` or `YYYY-MM` text starts with.
func yearOf(_ date: String) -> Int {
    guard let year = Int(date.prefix(4)) else {
        assertionFailure("yearOf expects a date that starts with a four-digit year")
        return 0
    }
    return year
}

/// The local wall-clock reading of an instant, to place it in a day and hour.
struct LocalDateTime: Sendable {
    /// `YYYY-MM-DD`.
    let date: String
    /// 0 for Monday through 6 for Sunday.
    let weekday: Int
    let hour: Int
    let minute: Int
    let second: Int
    let millisecond: Int
}

/// The local wall-clock reading of `timestamp` in `calendar`'s zone.
func localDateTime(_ timestamp: Timestamp, in calendar: Calendar) -> LocalDateTime? {
    let (parts, millisecond) = wallClock(timestamp, in: calendar, [.year, .month, .day, .hour, .minute, .second])
    guard let year = parts.year, let month = parts.month, let day = parts.day, let hour = parts.hour,
        let minute = parts.minute, let second = parts.second
    else { return nil }
    let date = PlainDate(year: year, month: month, day: day)
    return LocalDateTime(
        date: date.text, weekday: floorMod(date.weekday + 6, 7), hour: hour, minute: minute, second: second,
        millisecond: millisecond)
}
