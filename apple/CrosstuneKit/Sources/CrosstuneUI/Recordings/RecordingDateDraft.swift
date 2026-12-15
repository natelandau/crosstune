import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// A recorded date as its editor holds it: a year, narrowed by an optional month and day, and
/// the view (Day, Month, or Year) that says how much of it to save. A recording's time of day
/// stays with it whatever day is picked, so moving a recording to another day never loses when
/// it was made.
public struct RecordingDateDraft: Equatable, Sendable {
    /// The editor's Day, Month, or Year view, which is also the most a save writes.
    public enum PrecisionChoice: CaseIterable, Hashable, Sendable {
        case day, month, year
    }

    /// A recording's time on its day, read in the device's zone.
    private struct TimeOfDay: Equatable, Sendable {
        var hour: Int
        var minute: Int
        var second: Int
        var millisecond: Int
    }

    /// The parts a save writes, so moving between views and back changes nothing.
    private struct Saved: Equatable, Sendable {
        var year: Int?
        var month: Int?
        var day: Int?
        var time: TimeOfDay?
    }

    /// The view the draft shows. Setting it keeps every part, so Day to Month keeps the month and
    /// year, and coming back to Day finds the day again. A finer view invents no part the draft
    /// lacks.
    public var precisionChoice: PrecisionChoice
    public private(set) var year: Int?
    /// Nil without a year.
    public private(set) var month: Int?
    /// Nil without a month.
    public private(set) var day: Int?
    /// Set only for a recording that opened with an exact time. Clear Date keeps it, so a day
    /// picked after clearing gets the recording's time back.
    private var time: TimeOfDay?
    private let opened: Saved
    /// The instant the recording opened on, written back while nothing has changed so a time
    /// that occurs twice on a daylight-saving change keeps its own instant.
    private let openedAt: Timestamp?
    private let timeZone: TimeZone

    /// `timeZone` reads a recording's time; a partial date is read in UTC, where it is stored.
    public init(recordedAt: Timestamp?, precision: RecordingPrecision?, timeZone: TimeZone = .current) {
        self.timeZone = timeZone
        precisionChoice =
            switch precision {
            case .year: .year
            case .month: .month
            case .day, .time, nil: .day
            }
        if let recordedAt, let precision {
            let calendar = zonedCalendar(precision == .time ? timeZone : .gmt)
            let read = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: recordedAt.date)
            year = read.year
            month = precision == .year ? nil : read.month
            day = precision == .day || precision == .time ? read.day : nil
            if precision == .time {
                let millisecond = Int(((recordedAt.milliseconds % 1000) + 1000) % 1000)
                time = TimeOfDay(
                    hour: read.hour ?? 0, minute: read.minute ?? 0, second: read.second ?? 0, millisecond: millisecond)
            }
        }
        openedAt = recordedAt
        opened = Self.saved(precisionChoice, year: year, month: month, day: day, time: time)
    }

    /// The recording's date, or no date when its precision is one this build predates.
    public init(recording: Recording, timeZone: TimeZone = .current) {
        let known = recording.knownRecordedDate
        self.init(recordedAt: known?.at, precision: known?.precision, timeZone: timeZone)
    }

    /// Whether a save would write something other than what the draft opened with.
    public var isChanged: Bool { saved != opened }

    /// The draft in another view, as setting ``precisionChoice`` makes it.
    public func switched(to choice: PrecisionChoice) -> Self {
        var next = self
        next.precisionChoice = choice
        return next
    }

    /// Takes the day of a calendar tap, keeping the recording's time.
    mutating func pickDay(_ date: Date) {
        let parts = zonedCalendar(timeZone).dateComponents([.year, .month, .day], from: date)
        year = parts.year
        month = parts.month
        day = parts.day
    }

    /// Takes a month from the month grid. A month after `latest`, or in a year before
    /// ``CalendarMonth/earliestYear``, is refused, as the grid offers none. Another month drops
    /// the day, which belonged to the month before.
    mutating func pickMonth(_ chosen: CalendarMonth, latest: CalendarMonth) {
        guard chosen <= latest, chosen.year >= CalendarMonth.earliestYear else { return }
        if year != chosen.year || month != chosen.month { day = nil }
        year = chosen.year
        month = chosen.month
    }

    /// Takes a year from the year grid. A year after `latest`, or before
    /// ``CalendarMonth/earliestYear``, is refused, as the grid offers none. Another year drops the
    /// month and day, which belonged to the year before.
    mutating func pickYear(_ chosen: Int, latest: Int) {
        guard chosen <= latest, chosen >= CalendarMonth.earliestYear else { return }
        if year != chosen {
            month = nil
            day = nil
        }
        year = chosen
    }

    public mutating func clear() {
        year = nil
        month = nil
        day = nil
    }

    /// The chosen day as a calendar shows it, nil without a whole day.
    var dayDate: Date? {
        guard let year, let month, let day else { return nil }
        return Self.noon(year: year, month: month, day: day, calendar: zonedCalendar(timeZone))
    }

    /// The first day of the period the draft holds, for a calendar that opens with no day chosen.
    var periodStart: Date? {
        guard let year else { return nil }
        return Self.noon(year: year, month: month ?? 1, day: 1, calendar: zonedCalendar(timeZone))
    }

    /// The recording's instant on the chosen day, for the note under the calendar: the time the
    /// recording keeps whatever day is picked. Nil for a recording with no time, and while no
    /// whole day is chosen, when a save would write no time.
    public var keptTime: Timestamp? {
        guard let time, let year, let month, let day else { return nil }
        return Self.instant(year: year, month: month, day: day, time: time, calendar: zonedCalendar(timeZone))
    }

    private var saved: Saved { Self.saved(precisionChoice, year: year, month: month, day: day, time: time) }

    private static func saved(
        _ choice: PrecisionChoice, year: Int?, month: Int?, day: Int?, time: TimeOfDay?
    ) -> Saved {
        guard let year else { return Saved() }
        switch choice {
        case .year:
            return Saved(year: year)
        case .month:
            return Saved(year: year, month: month)
        case .day:
            let day = month == nil ? nil : day
            return Saved(year: year, month: month, day: day, time: day == nil ? nil : time)
        }
    }

    /// The date to store, at the most specific part the view allows and the draft holds: the
    /// recording's instant while nothing changed, a local time on the chosen day for a recording
    /// with a time, else UTC midnight at the start of the period.
    public func resolved(now: Timestamp = .now) throws(CommandError) -> (at: Timestamp?, precision: RecordingPrecision?)
    {
        let saved = saved
        guard let year = saved.year else { return (nil, nil) }
        if let time = saved.time, let month = saved.month, let day = saved.day {
            if !isChanged, let openedAt { return (openedAt, .time) }
            return (
                Self.instant(year: year, month: month, day: day, time: time, calendar: zonedCalendar(timeZone)), .time
            )
        }
        if year > zonedCalendar(timeZone).component(.year, from: now.date) { throw .recordedDateFuture }
        let components = DateComponents(year: year, month: saved.month ?? 1, day: saved.day ?? 1)
        let at = Timestamp(Self.date(components, calendar: zonedCalendar(.gmt)))
        if at.milliseconds > now.milliseconds + recordedAtLeewayMs { throw .recordedDateFuture }
        let precision: RecordingPrecision = saved.day != nil ? .day : saved.month != nil ? .month : .year
        return (at, precision)
    }

    private static func instant(year: Int, month: Int, day: Int, time: TimeOfDay, calendar: Calendar) -> Timestamp {
        let components = DateComponents(
            year: year, month: month, day: day, hour: time.hour, minute: time.minute, second: time.second)
        let start = Timestamp(date(components, calendar: calendar))
        return Timestamp(milliseconds: start.milliseconds + Int64(time.millisecond))
    }

    private static func noon(year: Int, month: Int, day: Int, calendar: Calendar) -> Date {
        date(DateComponents(year: year, month: month, day: day, hour: 12), calendar: calendar)
    }

    /// The parts always come from a Gregorian calendar, so they always name a real instant.
    private static func date(_ components: DateComponents, calendar: Calendar) -> Date {
        guard let date = calendar.date(from: components) else {
            preconditionFailure("Expected the date parts to name a Gregorian date")
        }
        return date
    }
}
