import CrosstuneStore
import CrosstuneVocabulary
import Foundation

// A port of web/src/features/stats/periodStats.ts and period.ts. Both clients must return the same
// `PeriodStats` for every case in fixtures/stats-period, so each rule and tie-break here mirrors
// the web module.

// Under this many active days, the Activity and When you play cards are absent.
private let minActiveDays = 7
private let mostPlayedCount = 5
private let maxHighlights = 6
private let maxHighlightRarities = 2
private let maxHighlightAnniversaries = 2
private let minMostRecorded = 2
// All time draws one point per month up to this many months, else one per year.
private let maxMonthlyPoints = 36

// MARK: - Ranges

/// Local dates, `YYYY-MM-DD`, both ends included.
struct DateRange: Sendable {
    let start: String
    let end: String

    func contains(_ date: String) -> Bool { !precedes(date, start) && !precedes(end, date) }
}

/// A point of a series and the dates it covers.
struct SeriesSpan {
    /// `YYYY-MM` for a month, `YYYY` for a year.
    let label: String
    let range: DateRange
}

/// The same month and day in `year`; February 29 becomes February 28 in a year without it.
private func sameDateInYear(_ date: String, year: Int) -> String {
    let monthDay = String(date.dropFirst(5))
    return "\(yearLabel(year))-\(monthDay == "02-29" && !isLeapYear(year) ? "02-28" : monthDay)"
}

/// The dates a period covers: a current year ends today, and All time starts at the oldest item.
func periodRange(_ period: Period, overview: StatsOverview, today: String) -> DateRange {
    switch period {
    case .allTime:
        return DateRange(start: overview.firstMonth.map { "\($0)-01" } ?? today, end: today)
    case .year(let year):
        let label = yearLabel(year)
        return DateRange(start: "\(label)-01-01", end: year == yearOf(today) ? today : "\(label)-12-31")
    }
}

/// The span of the year before `year` that a year compares with: the whole year, or for the
/// current year January 1 to today's month and day, so a partial year never meets a full one.
func previousSpan(_ year: Int, today: String) -> DateRange {
    let previous = yearLabel(year - 1)
    return DateRange(
        start: "\(previous)-01-01",
        end: year == yearOf(today) ? sameDateInYear(today, year: year - 1) : "\(previous)-12-31")
}

/// Every month of `year`, whole.
func yearMonthSpans(_ year: Int) -> [SeriesSpan] {
    let label = yearLabel(year)
    return monthsBetween("\(label)-01", "\(label)-12").map { month in
        SeriesSpan(label: month, range: DateRange(start: "\(month)-01", end: monthEnd(month)))
    }
}

/// The points of a period's series, each cut to the period's range. A year has one per month
/// through its last month; All time has one per month up to 36 months, else one per year.
func seriesSpans(_ period: Period, range: DateRange) -> [SeriesSpan] {
    let months = monthsBetween(String(range.start.prefix(7)), String(range.end.prefix(7)))
    func clamped(_ label: String, _ start: String, _ end: String) -> SeriesSpan {
        SeriesSpan(
            label: label,
            range: DateRange(
                start: precedes(start, range.start) ? range.start : start,
                end: precedes(range.end, end) ? range.end : end))
    }
    if case .year = period {
        return months.map { clamped($0, "\($0)-01", monthEnd($0)) }
    }
    if months.count <= maxMonthlyPoints {
        return months.map { clamped($0, "\($0)-01", monthEnd($0)) }
    }
    return (yearOf(range.start)...yearOf(range.end)).map { year in
        let label = yearLabel(year)
        return clamped(label, "\(label)-01-01", "\(label)-12-31")
    }
}

// MARK: - Prepared input

private struct TimedEntry: Sendable {
    let date: String
    let ms: Int
}

/// The local date of every item a measure counts.
private struct DatedItems: Sendable {
    var tunesAdded: [String] = []
    var tunesLearned: [String] = []
    var recordings: [String] = []
    var timePlaying: [TimedEntry] = []
}

/// The four measures summed over a month or a year, time playing counted in full.
private struct MeasureSums: Sendable {
    var tunesAdded = 0
    var tunesLearned = 0
    var recordings = 0
    var playingMs = 0

    static func += (total: inout MeasureSums, part: MeasureSums) {
        total.tunesAdded += part.tunesAdded
        total.tunesLearned += part.tunesLearned
        total.recordings += part.recordings
        total.playingMs += part.playingMs
    }
}

/// A month's items, for a span that cuts the month, and their sums, for one that holds it.
private struct MonthBucket: Sendable {
    var items = DatedItems()
    var sums = MeasureSums()
}

/// The rows read once in the musician's zone and counted by day, month, and year, so each period
/// only sums or filters by its range. Build it once per read of the rows with
/// ``prepareStatsInput(_:)``.
public struct PreparedStatsInput: Sendable {
    let input: StatsInput
    public let overview: StatsOverview
    /// The musician's zone, built once for every reading the computation makes.
    let calendar: Calendar
    /// Every catalog entry, archived ones included.
    let entries: [StatsEntry]
    /// Today's non-archived catalog.
    let current: [StatsEntry]
    /// Each catalog entry's tune title, by tune ID.
    let titles: [TextKey: String]
    let events: [LocalPlayingEvent]
    /// Every live recording whose `recorded_at` reads as a local date.
    let recordings: [LocalRecording]
    /// Every live recording, for the anniversaries, which count one with an unreadable date too.
    let liveRecordings: [StatsInput.Recording]
    /// What happened on each local date with any activity, by date.
    let days: [String: PeriodStats.ActivityDay]
    /// By `YYYY-MM`.
    fileprivate let months: [String: MonthBucket]
    fileprivate let years: [Int: MeasureSums]
    /// The first year of the catalog measures; a year with only time playing does not count.
    let firstCatalogYear: Int?
    /// Every play event of any kind dated on or before today, in time order.
    let playEvents: [DatedRow<StatsInput.PlayEvent>]
    /// Every practice session dated on or before today, in time order.
    let sessions: [DatedRow<StatsInput.PracticeSession>]
    /// Every On repeat run, in time order, for each period to filter by its range.
    let repeatRuns: [RepeatRun]
    /// The loops, recording tunes, and key groups the play stats read in every period.
    let playLookups: PlayLookups
}

private func earliestDate(_ dates: [String]) -> String? {
    dates.min(by: precedes)
}

/// The items of each month and the sums of each month and year, from one pass over the items.
private func bucketItems(_ items: DatedItems) -> (months: [String: MonthBucket], years: [Int: MeasureSums]) {
    var months: [String: MonthBucket] = [:]
    var years: [Int: MeasureSums] = [:]
    func add(_ date: String, _ change: (inout MonthBucket, inout MeasureSums) -> Void) {
        change(&months[String(date.prefix(7)), default: MonthBucket()], &years[yearOf(date), default: MeasureSums()])
    }
    for date in items.tunesAdded {
        add(date) { bucket, year in
            bucket.items.tunesAdded.append(date)
            bucket.sums.tunesAdded += 1
            year.tunesAdded += 1
        }
    }
    for date in items.tunesLearned {
        add(date) { bucket, year in
            bucket.items.tunesLearned.append(date)
            bucket.sums.tunesLearned += 1
            year.tunesLearned += 1
        }
    }
    for date in items.recordings {
        add(date) { bucket, year in
            bucket.items.recordings.append(date)
            bucket.sums.recordings += 1
            year.recordings += 1
        }
    }
    for entry in items.timePlaying {
        add(entry.date) { bucket, year in
            bucket.items.timePlaying.append(entry)
            bucket.sums.playingMs += entry.ms
            year.playingMs += entry.ms
        }
    }
    return (months, years)
}

/// What happened on each local date with any activity; a play counts on its start date.
private func dayCounts(
    _ input: StatsInput, calendar: Calendar, events: [LocalPlayingEvent], recordings: [LocalRecording],
    tunesAdded: [String]
) -> [String: PeriodStats.ActivityDay] {
    var byDate: [String: PeriodStats.ActivityDay] = [:]
    func update(_ date: String?, _ change: (inout PeriodStats.ActivityDay) -> Void) {
        guard let date else { return }
        change(&byDate[date, default: emptyActivityDay(date)])
    }
    for playing in events {
        update(playing.local.date) { day in
            day.playingMs += playing.event.ms
            day.weightMs += playing.event.ms
        }
    }
    for recording in recordings {
        update(recording.local.date) { day in
            day.recordings += 1
            day.weightMs += recording.lengthMs
        }
    }
    for date in tunesAdded { update(date) { $0.tunesAdded += 1 } }
    // A change with no `from_status` stamps the status a tune was created with: not a change.
    for change in input.statusChanges where isSet(change.fromStatus) {
        update(localDate(change.changedAt, in: calendar)) { $0.statusChanges += 1 }
    }
    for view in input.scanViews { update(localDate(view.startedAt, in: calendar)) { $0.scanViews += 1 } }
    return byDate
}

/// A day with nothing on it.
private func emptyActivityDay(_ date: String) -> PeriodStats.ActivityDay {
    PeriodStats.ActivityDay(
        date: date, playingMs: 0, recordings: 0, tunesAdded: 0, statusChanges: 0, scanViews: 0, weightMs: 0, level: 0)
}

/// Reads every row in the musician's zone once and counts it by day, month, and year. Every period
/// of one read of the rows computes from the result.
public func prepareStatsInput(_ input: StatsInput) -> PreparedStatsInput {
    let calendar = zonedCalendar(input)
    // A device with a wrong clock can date an item after today, which then counts nowhere.
    func notAfterToday(_ date: String) -> Bool { !precedes(input.today, date) }
    let entries = catalogEntries(input)
    let learned = learnedDates(input, calendar: calendar)
    let events = localPlayingEvents(input, calendar: calendar).filter { notAfterToday($0.local.date) }
    let recordings = localRecordings(input, calendar: calendar).filter { notAfterToday($0.local.date) }
    let items = DatedItems(
        tunesAdded: entries.compactMap { localDate($0.userTune.createdAt, in: calendar) }.filter(notAfterToday),
        tunesLearned: entries.compactMap { learned[TextKey($0.userTune.id)] }.filter(notAfterToday),
        recordings: recordings.map(\.local.date),
        timePlaying: events.map { TimedEntry(date: $0.local.date, ms: $0.event.ms) })
    let catalogDates = items.tunesAdded + items.tunesLearned + items.recordings
    let dates = catalogDates + items.timePlaying.map(\.date)
    // A link play counts no time but still marks when tracking started.
    let linkPlayDates = input.playEvents.filter { !isSet($0.recordingID) }.compactMap {
        localDate($0.startedAt, in: calendar)
    }.filter(notAfterToday)
    let buckets = bucketItems(items)
    var titles: [TextKey: String] = [:]
    for entry in entries { titles[TextKey(entry.tune.id)] = entry.tune.title }
    let playEvents = datedRows(
        input.playEvents, id: \.id, startedAt: \.startedAt, calendar: calendar, today: input.today)
    return PreparedStatsInput(
        input: input,
        overview: StatsOverview(
            years: Set(dates.map(yearOf) + [yearOf(input.today)]).sorted(),
            firstMonth: earliestDate(dates).map { String($0.prefix(7)) },
            trackingStart: earliestDate(items.timePlaying.map(\.date) + linkPlayDates),
            usesLearning: !learned.isEmpty),
        calendar: calendar,
        entries: entries,
        current: entries.filter { !isSet($0.userTune.archivedAt) },
        titles: titles,
        events: events,
        recordings: recordings,
        liveRecordings: input.recordings.filter { !isSet($0.deletedAt) },
        days: dayCounts(
            input, calendar: calendar, events: events, recordings: recordings, tunesAdded: items.tunesAdded),
        months: buckets.months,
        years: buckets.years,
        firstCatalogYear: earliestDate(catalogDates).map(yearOf),
        playEvents: playEvents,
        sessions: datedRows(
            input.practiceSessions, id: \.id, startedAt: \.startedAt, calendar: calendar, today: input.today),
        repeatRuns: repeatRuns(playEvents, titles: titles),
        playLookups: playLookups(input, entries: entries))
}

// MARK: - Measures

/// The items of a month that fall in `range`, for a span that cuts the month.
private func sums(of items: DatedItems, within range: DateRange) -> MeasureSums {
    MeasureSums(
        tunesAdded: items.tunesAdded.count(where: range.contains),
        tunesLearned: items.tunesLearned.count(where: range.contains),
        recordings: items.recordings.count(where: range.contains),
        playingMs: items.timePlaying.filter { range.contains($0.date) }.reduce(0) { $0 + $1.ms })
}

/// The measures summed over `range`: whole years and months from their sums, cut months by day.
private func sums(_ prepared: PreparedStatsInput, over range: DateRange) -> MeasureSums {
    var total = MeasureSums()
    for year in yearOf(range.start)...yearOf(range.end) {
        let label = yearLabel(year)
        let yearRange = DateRange(start: "\(label)-01-01", end: "\(label)-12-31")
        if !precedes(yearRange.start, range.start) && !precedes(range.end, yearRange.end) {
            if let yearSums = prepared.years[year] { total += yearSums }
            continue
        }
        let first = precedes(yearRange.start, range.start) ? range.start : yearRange.start
        let last = precedes(range.end, yearRange.end) ? range.end : yearRange.end
        for month in monthsBetween(String(first.prefix(7)), String(last.prefix(7))) {
            guard let bucket = prepared.months[month] else { continue }
            let wholeMonth = !precedes("\(month)-01", range.start) && !precedes(range.end, monthEnd(month))
            total += wholeMonth ? bucket.sums : sums(of: bucket.items, within: range)
        }
    }
    return total
}

private func measureValues(_ prepared: PreparedStatsInput, range: DateRange) -> PeriodStats.MeasureValues {
    let total = sums(prepared, over: range)
    // Play events exist only from the day tracking started, so a span before it has no value.
    let beforeTracking = prepared.overview.trackingStart.map { precedes(range.end, $0) } ?? false
    return PeriodStats.MeasureValues(
        tunesAdded: total.tunesAdded,
        tunesLearned: total.tunesLearned,
        recordings: total.recordings,
        timePlayingMs: beforeTracking ? nil : total.playingMs)
}

private func previousValues(_ prepared: PreparedStatsInput, year: Int) -> PeriodStats.PreviousValues {
    let values = measureValues(prepared, range: previousSpan(year, today: prepared.input.today))
    let catalogKnown = prepared.firstCatalogYear.map { year - 1 >= $0 } ?? false
    // With no events at all, the span's 0 is no comparison; before tracking it is already nil.
    let playingKnown = prepared.overview.trackingStart != nil
    return PeriodStats.PreviousValues(
        tunesAdded: catalogKnown ? values.tunesAdded : nil,
        tunesLearned: catalogKnown ? values.tunesLearned : nil,
        recordings: catalogKnown ? values.recordings : nil,
        timePlayingMs: playingKnown ? values.timePlayingMs : nil)
}

private func seriesPoints(_ prepared: PreparedStatsInput, spans: [SeriesSpan]) -> [PeriodStats.SeriesPoint] {
    spans.map { PeriodStats.SeriesPoint(label: $0.label, values: measureValues(prepared, range: $0.range)) }
}

// MARK: - Activity

private func isActive(_ day: PeriodStats.ActivityDay) -> Bool {
    day.playingMs > 0 || day.recordings > 0 || day.tunesAdded > 0 || day.statusChanges > 0 || day.scanViews > 0
}

private func activeDays(_ days: [String: PeriodStats.ActivityDay], within range: DateRange) -> [PeriodStats.ActivityDay]
{
    days.values.filter { range.contains($0.date) && isActive($0) }.sorted { precedes($0.date, $1.date) }
}

/// A year covers itself; All time covers the last 12 months, from the first of the month.
private func activityRange(_ period: Period, today: String) -> DateRange? {
    if case .year = period { return nil }
    return DateRange(start: "\(addMonths(String(today.prefix(7)), -11))-01", end: today)
}

private func activity(_ active: [PeriodStats.ActivityDay], range: DateRange) -> PeriodStats.Activity {
    let levelOf = quartileLevels(active.map(\.weightMs))
    return PeriodStats.Activity(
        visible: active.count >= minActiveDays,
        start: range.start,
        end: range.end,
        activeDays: active.count,
        days: active.map { day in
            var leveled = day
            leveled.level = day.weightMs > 0 ? levelOf(day.weightMs) : 1
            return leveled
        })
}

// MARK: - Tunes

/// Tune totals, top first: by total, then title, then tune ID.
func rankedByTune(_ totals: [TextKey: Int], titles: [TextKey: String]) -> [(key: TextKey, value: Int)] {
    totals.sorted { a, b in
        if a.value != b.value { return a.value > b.value }
        let byTitle = compareText(titles[a.key]!, titles[b.key]!)
        return byTitle != 0 ? byTitle < 0 : precedes(a.key.text, b.key.text)
    }
}

/// The tunes with the most time playing in the range. Only a tune whose tune and user-tune are
/// both live counts; an archived tune counts.
private func mostPlayed(_ prepared: PreparedStatsInput, range: DateRange) -> [PeriodStats.TunePlayingTime] {
    var msByTune: [TextKey: Int] = [:]
    for playing in prepared.events {
        guard let tuneID = present(playing.event.tuneID), prepared.titles[TextKey(tuneID)] != nil,
            range.contains(playing.local.date)
        else { continue }
        msByTune[TextKey(tuneID), default: 0] += playing.event.ms
    }
    return rankedByTune(msByTune.filter { $0.value > 0 }, titles: prepared.titles)
        .prefix(mostPlayedCount)
        .map { PeriodStats.TunePlayingTime(tuneID: $0.key.text, ms: $0.value) }
}

// MARK: - Highlights

/// The day with the most weight among `active`, ties to the earlier day. It is selectable when
/// its year shows Activity, so selecting it lands on a day the page shows.
private func busiestDay(_ prepared: PreparedStatsInput, active: [PeriodStats.ActivityDay]) -> Highlight? {
    var busiest: PeriodStats.ActivityDay?
    for day in active where day.weightMs > (busiest?.weightMs ?? 0) {
        busiest = day
    }
    guard let busiest else { return nil }
    let yearRange = periodRange(
        .year(yearOf(busiest.date)), overview: prepared.overview, today: prepared.input.today)
    return .busiestDay(
        date: busiest.date, playingMs: busiest.playingMs, recordings: busiest.recordings,
        tunesAdded: busiest.tunesAdded,
        selectable: activeDays(prepared.days, within: yearRange).count >= minActiveDays)
}

/// The recording with the longest trimmed length, ties by recording ID.
private func longestRecording(_ recordings: [LocalRecording]) -> Highlight? {
    let longest = recordings.map { (id: $0.recording.id, ms: $0.lengthMs) }
        .filter { $0.ms > 0 }
        .min { a, b in a.ms != b.ms ? a.ms > b.ms : precedes(a.id, b.id) }
    return longest.map { .longestRecording(recordingID: $0.id, lengthMs: $0.ms) }
}

/// The tune with the most of the given recordings, at least two. Only a tune whose tune and
/// user-tune are both live counts; an archived tune counts.
private func mostRecorded(titles: [TextKey: String], recordings: [LocalRecording]) -> Highlight? {
    var countByTune: [TextKey: Int] = [:]
    for recording in recordings {
        if let tuneID = present(recording.recording.tuneID), titles[TextKey(tuneID)] != nil {
            countByTune[TextKey(tuneID), default: 0] += 1
        }
    }
    guard let top = rankedByTune(countByTune, titles: titles).first, top.value >= minMostRecorded else { return nil }
    return .mostRecorded(tuneID: top.key.text, count: top.value)
}

private struct HighlightSources {
    /// The active days in the period range.
    let active: [PeriodStats.ActivityDay]
    /// The period's live recordings.
    let recordings: [LocalRecording]
    let totalMs: Int
    let equivalence: Stats.Equivalence?
    /// The current year and All time show today's rarities and anniversaries.
    let includesToday: Bool
    let onRepeat: Highlight?
    /// The first row of the period's Speed tile.
    let topSpeedRow: PlayStats.SpeedRow?
    /// The first row of the period's Loops tile.
    let topLoopRow: PlayStats.LoopRow?
}

/// The Highlights row: each kind only when the period holds its value, in a fixed order.
private func highlights(_ prepared: PreparedStatsInput, sources: HighlightSources) -> [Highlight] {
    var list = [
        busiestDay(prepared, active: sources.active),
        sources.onRepeat,
        speedGain(sources.topSpeedRow),
        mostLooped(sources.topLoopRow),
        longestRecording(sources.recordings),
        mostRecorded(titles: prepared.titles, recordings: sources.recordings),
    ].compactMap(\.self)
    if sources.totalMs > 0 {
        list.append(.recorded(totalMs: sources.totalMs, equivalence: sources.equivalence))
    }
    if sources.includesToday {
        let input = prepared.input
        let rarest = rarities(prepared.current, instruments: input.instruments).prefix(maxHighlightRarities)
        let anniversaries = onThisDay(
            input, calendar: prepared.calendar, entries: prepared.entries, recordings: prepared.liveRecordings
        ).prefix(maxHighlightAnniversaries)
        list += rarest.map(Highlight.rarity) + anniversaries.map(Highlight.onThisDay)
    }
    return Array(list.prefix(maxHighlights))
}

// MARK: - Period stats

/// The four measures of one period, their change against the year before, the series the tiles
/// and Over time chart draw, and the Highlights, Activity, When you play, Most played, Played
/// with, and Places cards. `play` must be ``computePlayStats(_:period:)`` of the same `prepared`
/// and `period`: two Highlights read its top Speed and Loops rows, so the page computes them once.
public func computePeriodStats(_ prepared: PreparedStatsInput, period: Period, play: PlayStats) -> PeriodStats {
    let input = prepared.input
    let overview = prepared.overview
    let range = periodRange(period, overview: overview, today: input.today)
    let totals = measureValues(prepared, range: range)
    let beforeTracking = totals.timePlayingMs == nil
    let active = activeDays(prepared.days, within: range)
    let grid =
        beforeTracking || active.count < minActiveDays
        ? nil : hourGrid(prepared.events, recordings: prepared.recordings, range: range, calendar: prepared.calendar)
    // A grid of zeros has nothing to show, so the card is absent.
    let hours = grid.flatMap { grid in grid.contains { row in row.contains { $0 > 0 } } ? grid : nil }
    let recordings = prepared.recordings.filter { range.contains($0.local.date) }
    let recordingRows = recordings.map(\.recording)
    let totalMs = recordings.reduce(0) { $0 + $1.lengthMs }
    let periodEquivalence = equivalence(
        totalMs: totalMs, today: input.today, current: prepared.current, recordings: recordingRows)
    let previous: PeriodStats.PreviousValues?
    let previousSeries: [PeriodStats.SeriesPoint]
    let includesToday: Bool
    switch period {
    case .year(let year):
        previous = previousValues(prepared, year: year)
        previousSeries = year - 1 >= overview.years[0] ? seriesPoints(prepared, spans: yearMonthSpans(year - 1)) : []
        includesToday = year == yearOf(input.today)
    case .allTime:
        previous = nil
        previousSeries = []
        includesToday = true
    }
    let activitySpan = activityRange(period, today: input.today)
    return PeriodStats(
        period: period,
        totals: totals,
        previous: previous,
        series: seriesPoints(prepared, spans: seriesSpans(period, range: range)),
        previousSeries: previousSeries,
        activity: activity(
            activitySpan.map { activeDays(prepared.days, within: $0) } ?? active, range: activitySpan ?? range),
        hours: hours,
        busiestTime: busiestTime(hours),
        mostPlayed: beforeTracking ? [] : mostPlayed(prepared, range: range),
        players: playerCounts(recordingRows),
        places: groupPlaces(recordingRows, places: input.places),
        highlights: highlights(
            prepared,
            sources: HighlightSources(
                active: active, recordings: recordings, totalMs: totalMs, equivalence: periodEquivalence,
                includesToday: includesToday, onRepeat: onRepeat(prepared, range: range),
                topSpeedRow: play.speed?.rows.first, topLoopRow: play.loops?.rows.first)))
}
