import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneUI

private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

/// A recording's date, read and written west of UTC, where a local read of a partial date
/// lands in the period before it.
struct RecordingDateDraftTests {
    private let now = Timestamp(iso: "2026-10-04T12:00:00.000Z")!
    /// October 2026, the month of `now` in Los Angeles.
    private let latest = CalendarMonth(year: 2026, month: 10)

    private func at(_ iso: String) -> Timestamp { Timestamp(iso: iso)! }

    private func draft(_ iso: String? = nil, _ precision: RecordingPrecision? = nil) -> RecordingDateDraft {
        RecordingDateDraft(recordedAt: iso.map(at), precision: precision, timeZone: losAngeles)
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = losAngeles
        return calendar
    }

    /// The day a calendar tap hands over: noon on that day in Los Angeles.
    private func tapped(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    private func parts(_ draft: RecordingDateDraft) -> [Int?] {
        [draft.year, draft.month, draft.day]
    }

    @Test(arguments: [
        ("1998-01-01T00:00:00.000Z", RecordingPrecision.year, RecordingDateDraft.PrecisionChoice.year),
        ("2003-06-01T00:00:00.000Z", .month, .month),
        ("1998-10-03T00:00:00.000Z", .day, .day),
        ("2026-09-24T18:00:00.000Z", .time, .day),
    ])
    func opensOnItsPrecisionAndSavesBackAtIt(
        iso: String, precision: RecordingPrecision, choice: RecordingDateDraft.PrecisionChoice
    ) throws {
        let opened = draft(iso, precision)
        #expect(opened.precisionChoice == choice)
        #expect(opened.isChanged == false)
        let resolved = try opened.resolved(now: now)
        #expect(resolved.at == at(iso))
        #expect(resolved.precision == precision)
    }

    @Test func opensAPartialDateInUTCWestOfIt() {
        // Proves the zone bites: local time reads the stored instant as the year before.
        #expect(calendar.component(.year, from: at("1937-01-01T00:00:00Z").date) == 1936)
        #expect(parts(draft("1937-01-01T00:00:00.000Z", .year)) == [1937, nil, nil])
        #expect(parts(draft("1998-05-01T00:00:00.000Z", .month)) == [1998, 5, nil])
        #expect(parts(draft("1998-10-03T00:00:00.000Z", .day)) == [1998, 10, 3])
    }

    @Test func opensARecordingAsTheLocalDayItShowsWithItsTime() {
        // 01:30 UTC on Oct 4 is still Oct 3 in Los Angeles.
        let timed = draft("2026-10-04T01:30:00.000Z", .time)
        #expect(parts(timed) == [2026, 10, 3])
        #expect(timed.keptTime == at("2026-10-04T01:30:00.000Z"))
        #expect(draft("1998-10-03T00:00:00.000Z", .day).keptTime == nil)
    }

    @Test func opensAnUnknownDateEmptyOnDay() {
        let unknown = draft()
        #expect(parts(unknown) == [nil, nil, nil])
        #expect(unknown.precisionChoice == .day)
        #expect(unknown.isChanged == false)
    }

    @Test func keepsTheTimeWhenOnlyTheDayChanges() throws {
        // 11:00:12.345 on Sep 24 in Los Angeles (UTC-7).
        var timed = draft("2026-09-24T18:00:12.345Z", .time)
        timed.pickDay(tapped(2026, 9, 20))
        #expect(timed.isChanged)
        #expect(timed.keptTime == at("2026-09-20T18:00:12.345Z"))
        let resolved = try timed.resolved(now: now)
        #expect(resolved.at == at("2026-09-20T18:00:12.345Z"))
        #expect(resolved.precision == .time)
    }

    @Test func switchingDayToMonthKeepsTheMonthAndYear() throws {
        let day = draft("2026-09-24T00:00:00.000Z", .day)
        let month = day.switched(to: .month)
        #expect(month.precisionChoice == .month)
        #expect(month.year == 2026)
        #expect(month.month == 9)
        let resolved = try month.resolved(now: now)
        #expect(resolved.at == at("2026-09-01T00:00:00.000Z"))
        #expect(resolved.precision == .month)
        // Back on Day the day is still there, so nothing changed.
        #expect(month.switched(to: .day).isChanged == false)
        #expect(month.switched(to: .year).year == 2026)
    }

    @Test func switchingToAFinerViewInventsNoPart() throws {
        let year = draft("1998-01-01T00:00:00.000Z", .year).switched(to: .day)
        #expect(parts(year) == [1998, nil, nil])
        #expect(year.isChanged == false)
        #expect(try year.resolved(now: now).precision == .year)
    }

    @Test func refusesAMonthOrYearOutsideTheStoredRange() {
        var month = draft().switched(to: .month)
        month.pickMonth(CalendarMonth(year: 2026, month: 12), latest: latest)
        #expect(parts(month) == [nil, nil, nil])
        month.pickMonth(CalendarMonth(year: 999, month: 5), latest: latest)
        #expect(parts(month) == [nil, nil, nil])
        month.pickMonth(latest, latest: latest)
        #expect(parts(month) == [2026, 10, nil])
        var year = draft().switched(to: .year)
        year.pickYear(2027, latest: latest.year)
        #expect(parts(year) == [nil, nil, nil])
        year.pickYear(999, latest: latest.year)
        #expect(parts(year) == [nil, nil, nil])
    }

    @Test func refusesAStoredFutureDateOnceItChanges() {
        // A date from another device can be later than this one's clock.
        let future = draft("2030-05-01T00:00:00.000Z", .month).switched(to: .year)
        #expect(throws: CommandError.recordedDateFuture) { try future.resolved(now: now) }
    }

    @Test func storesAPickedPeriodAtUTCMidnightOnItsFirstDay() throws {
        var date = draft().switched(to: .year)
        date.pickYear(1937, latest: latest.year)
        #expect(try date.resolved(now: now) == (at("1937-01-01T00:00:00.000Z"), .year))
        date = date.switched(to: .month)
        date.pickMonth(CalendarMonth(year: 1998, month: 5), latest: latest)
        #expect(try date.resolved(now: now) == (at("1998-05-01T00:00:00.000Z"), .month))
        date = date.switched(to: .day)
        date.pickDay(tapped(1998, 10, 3))
        #expect(try date.resolved(now: now) == (at("1998-10-03T00:00:00.000Z"), .day))
    }

    @Test func anotherMonthOrYearDropsTheFinerParts() {
        var date = draft("1998-10-03T00:00:00.000Z", .day).switched(to: .month)
        date.pickMonth(CalendarMonth(year: 1998, month: 10), latest: latest)
        #expect(parts(date) == [1998, 10, 3])
        date.pickMonth(CalendarMonth(year: 1998, month: 11), latest: latest)
        #expect(parts(date) == [1998, 11, nil])
        date.pickYear(1998, latest: latest.year)
        #expect(parts(date) == [1998, 11, nil])
        date.pickYear(1999, latest: latest.year)
        #expect(parts(date) == [1999, nil, nil])
    }

    @Test func clearDateEmptiesTheDateAndKeepsTheTimeForTheNextDay() throws {
        var timed = draft("2026-09-24T18:00:00.000Z", .time)
        timed.clear()
        #expect(parts(timed) == [nil, nil, nil])
        #expect(timed.isChanged)
        #expect(timed.keptTime == nil, "No day, so a save writes no time")
        #expect(try timed.resolved(now: now) == (nil, nil))
        timed.pickDay(tapped(2026, 9, 20))
        #expect(try timed.resolved(now: now) == (at("2026-09-20T18:00:00.000Z"), .time))
    }

    @Test func acceptsTodayEastOfUTCWithinTheClockLeeway() throws {
        // 12:00 UTC on Oct 4 is already Oct 5 in Auckland, so today there is after UTC's today.
        let auckland = try #require(TimeZone(identifier: "Pacific/Auckland"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = auckland
        var today = RecordingDateDraft(recordedAt: nil, precision: nil, timeZone: auckland)
        today.pickDay(try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 5, hour: 12))))
        #expect(try today.resolved(now: now) == (at("2026-10-05T00:00:00.000Z"), .day))
    }

    @Test func theLatestMonthIsThisMonthInTheDevicesZone() {
        // 05:00 UTC on Nov 1 is still Oct 31 in Los Angeles.
        let latest = CalendarMonth.latest(at: at("2026-11-01T05:00:00.000Z").date, calendar: calendar)
        #expect(latest == CalendarMonth(year: 2026, month: 10))
        #expect(CalendarMonth(year: 2026, month: 11) > latest)
        #expect(CalendarMonth(year: 2025, month: 12) < latest)
    }
}

/// Where the month grid opens.
struct MonthGridTests {
    private let latest = CalendarMonth(year: 2026, month: 10)

    @Test(arguments: [(Int?.some(1998), 1998), (nil, 2026), (2030, 2026)])
    @MainActor func opensOnTheKeptYear(year: Int?, expected: Int) {
        #expect(MonthGrid.openingYear(showing: year, latest: latest) == expected)
    }
}
