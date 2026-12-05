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
struct DateRange {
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

// MARK: - Measures

private struct TimedEntry {
    let date: String
    let ms: Int
}

/// The local date of every item a measure counts, read once per computation.
private struct DatedItems {
    let tunesAdded: [String]
    let tunesLearned: [String]
    let recordings: [String]
    let timePlaying: [TimedEntry]
    /// Every play event and practice session, link plays included: when tracking started.
    let trackedEvents: [String]
    /// A live tune has a learned date.
    let usesLearning: Bool

    var catalogDates: [String] { tunesAdded + tunesLearned + recordings }

    init(_ input: StatsInput, zone: TimeZone, entries: [StatsEntry]) {
        let learned = learnedDates(input, zone: zone)
        usesLearning = !learned.isEmpty
        tunesAdded = entries.compactMap { localDate($0.userTune.createdAt, in: zone) }
        tunesLearned = entries.compactMap { learned[TextKey($0.userTune.id)] }
        recordings = input.recordings.filter { !isSet($0.deletedAt) }.compactMap {
            localDate($0.recordedAt, in: zone)
        }
        timePlaying = playingEvents(input).compactMap { event in
            localDate(event.startedAt, in: zone).map { TimedEntry(date: $0, ms: event.ms) }
        }
        trackedEvents = (input.playEvents.map(\.startedAt) + input.practiceSessions.map(\.startedAt)).compactMap {
            localDate($0, in: zone)
        }
    }

    /// The first year of the catalog measures; a year with only time playing does not count.
    var firstCatalogYear: Int? { earliestDate(catalogDates).map(yearOf) }
}

private func earliestDate(_ dates: [String]) -> String? {
    dates.min(by: precedes)
}

private func measureValues(_ items: DatedItems, range: DateRange, trackingStart: String?) -> PeriodStats.MeasureValues {
    let playingMs = items.timePlaying.filter { range.contains($0.date) }.reduce(0) { $0 + $1.ms }
    // Play events exist only from the day tracking started, so a span before it has no value.
    let beforeTracking = trackingStart.map { precedes(range.end, $0) } ?? false
    return PeriodStats.MeasureValues(
        tunesAdded: items.tunesAdded.count(where: range.contains),
        tunesLearned: items.tunesLearned.count(where: range.contains),
        recordings: items.recordings.count(where: range.contains),
        timePlayingMs: beforeTracking ? nil : playingMs)
}

private func overview(_ input: StatsInput, items: DatedItems) -> StatsOverview {
    let dates = items.catalogDates + items.timePlaying.map(\.date)
    let years = Set(dates.map(yearOf) + [yearOf(input.today)])
    return StatsOverview(
        years: years.sorted(),
        firstMonth: earliestDate(dates).map { String($0.prefix(7)) },
        trackingStart: earliestDate(items.trackedEvents),
        usesLearning: items.usesLearning)
}

/// The years and boundaries every period of the stats page shares.
public func computeStatsOverview(_ input: StatsInput) -> StatsOverview {
    let zone = TimeZone(identifier: input.timeZone) ?? .gmt
    return overview(input, items: DatedItems(input, zone: zone, entries: catalogEntries(input)))
}

private func previousValues(
    _ items: DatedItems, year: Int, trackingStart: String?, today: String
) -> PeriodStats.PreviousValues {
    let values = measureValues(items, range: previousSpan(year, today: today), trackingStart: trackingStart)
    let catalogKnown = items.firstCatalogYear.map { year - 1 >= $0 } ?? false
    // With no events at all, the span's 0 is no comparison; before tracking it is already nil.
    let playingKnown = trackingStart != nil
    return PeriodStats.PreviousValues(
        tunesAdded: catalogKnown ? values.tunesAdded : nil,
        tunesLearned: catalogKnown ? values.tunesLearned : nil,
        recordings: catalogKnown ? values.recordings : nil,
        timePlayingMs: playingKnown ? values.timePlayingMs : nil)
}

private func seriesPoints(_ items: DatedItems, spans: [SeriesSpan], trackingStart: String?) -> [PeriodStats.SeriesPoint]
{
    spans.map { span in
        PeriodStats.SeriesPoint(
            label: span.label, values: measureValues(items, range: span.range, trackingStart: trackingStart))
    }
}

// MARK: - Activity

/// What happened on each local date with any activity; a play counts on its start date.
private func dayCounts(_ input: StatsInput, zone: TimeZone, entries: [StatsEntry]) -> [String: PeriodStats.ActivityDay]
{
    var byDate: [String: PeriodStats.ActivityDay] = [:]
    func update(_ instant: String, _ change: (inout PeriodStats.ActivityDay) -> Void) {
        guard let date = localDate(instant, in: zone) else { return }
        change(
            &byDate[
                date,
                default: PeriodStats.ActivityDay(
                    date: date, playingMs: 0, recordings: 0, tunesAdded: 0, statusChanges: 0, scanViews: 0,
                    weightMs: 0, level: 0)
            ])
    }
    for event in playingEvents(input) {
        update(event.startedAt) { day in
            day.playingMs += event.ms
            day.weightMs += event.ms
        }
    }
    for recording in input.recordings where !isSet(recording.deletedAt) {
        update(recording.recordedAt) { day in
            day.recordings += 1
            day.weightMs += trimmedLength(recording)
        }
    }
    for entry in entries { update(entry.userTune.createdAt) { $0.tunesAdded += 1 } }
    // A change with no `from_status` stamps the status a tune was created with: not a change.
    for change in input.statusChanges where isSet(change.fromStatus) {
        update(change.changedAt) { $0.statusChanges += 1 }
    }
    for view in input.scanViews { update(view.startedAt) { $0.scanViews += 1 } }
    return byDate
}

private func isActive(_ day: PeriodStats.ActivityDay) -> Bool {
    day.playingMs > 0 || day.recordings > 0 || day.tunesAdded > 0 || day.statusChanges > 0 || day.scanViews > 0
}

private func activeDays(_ days: [String: PeriodStats.ActivityDay], within range: DateRange) -> [PeriodStats.ActivityDay]
{
    days.values.filter { range.contains($0.date) && isActive($0) }.sorted { precedes($0.date, $1.date) }
}

/// A year covers itself; All time covers the last 12 months, from the first of the month.
private func activityRange(_ period: Period, range: DateRange, today: String) -> DateRange {
    if case .year = period { return range }
    return DateRange(start: "\(addMonths(String(today.prefix(7)), -11))-01", end: today)
}

private func activity(_ days: [String: PeriodStats.ActivityDay], range: DateRange) -> PeriodStats.Activity {
    let active = activeDays(days, within: range)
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

/// The tunes with the most time playing in the range, top first, ties by title and then ID. Only
/// a tune whose tune and user-tune are both live counts; an archived tune counts.
private func mostPlayed(
    _ input: StatsInput, zone: TimeZone, entries: [StatsEntry], range: DateRange
) -> [PeriodStats.TunePlayingTime] {
    var titles: [TextKey: String] = [:]
    for entry in entries { titles[TextKey(entry.tune.id)] = entry.tune.title }
    var msByTune: [TextKey: Int] = [:]
    for event in playingEvents(input) {
        guard let tuneID = present(event.tuneID), titles[TextKey(tuneID)] != nil,
            let date = localDate(event.startedAt, in: zone), range.contains(date)
        else { continue }
        msByTune[TextKey(tuneID), default: 0] += event.ms
    }
    let ranked = msByTune.filter { $0.value > 0 }.sorted { a, b in
        if a.value != b.value { return a.value > b.value }
        let byTitle = compareText(titles[a.key]!, titles[b.key]!)
        return byTitle != 0 ? byTitle < 0 : precedes(a.key.text, b.key.text)
    }
    return ranked.prefix(mostPlayedCount).map { PeriodStats.TunePlayingTime(tuneID: $0.key.text, ms: $0.value) }
}

// MARK: - Highlights

/// The day with the most weight in the range, ties to the earlier day.
private func busiestDay(_ days: [String: PeriodStats.ActivityDay], range: DateRange) -> Highlight? {
    var busiest: PeriodStats.ActivityDay?
    for day in activeDays(days, within: range) where day.weightMs > (busiest?.weightMs ?? 0) {
        busiest = day
    }
    return busiest.map {
        .busiestDay(date: $0.date, playingMs: $0.playingMs, recordings: $0.recordings, tunesAdded: $0.tunesAdded)
    }
}

/// The recording with the longest trimmed length, ties by recording ID.
private func longestRecording(_ recordings: [StatsInput.Recording]) -> Highlight? {
    let longest = recordings.map { (id: $0.id, ms: trimmedLength($0)) }
        .filter { $0.ms > 0 }
        .min { a, b in a.ms != b.ms ? a.ms > b.ms : precedes(a.id, b.id) }
    return longest.map { .longestRecording(recordingID: $0.id, lengthMs: $0.ms) }
}

/// The tune with the most of the given recordings, at least two, ties by title and then ID. Only a
/// tune whose tune and user-tune are both live counts; an archived tune counts.
private func mostRecorded(_ entries: [StatsEntry], recordings: [StatsInput.Recording]) -> Highlight? {
    var titles: [TextKey: String] = [:]
    for entry in entries { titles[TextKey(entry.tune.id)] = entry.tune.title }
    var countByTune: [TextKey: Int] = [:]
    for recording in recordings {
        if let tuneID = present(recording.tuneID), titles[TextKey(tuneID)] != nil {
            countByTune[TextKey(tuneID), default: 0] += 1
        }
    }
    let top = countByTune.filter { $0.value >= minMostRecorded }.min { a, b in
        if a.value != b.value { return a.value > b.value }
        let byTitle = compareText(titles[a.key]!, titles[b.key]!)
        return byTitle != 0 ? byTitle < 0 : precedes(a.key.text, b.key.text)
    }
    return top.map { .mostRecorded(tuneID: $0.key.text, count: $0.value) }
}

private struct HighlightSources {
    let days: [String: PeriodStats.ActivityDay]
    /// Every catalog entry, archived ones included.
    let entries: [StatsEntry]
    /// Today's non-archived catalog.
    let current: [StatsEntry]
    let range: DateRange
    /// The period's live recordings.
    let recordings: [StatsInput.Recording]
    /// Every live recording, in any period.
    let liveRecordings: [StatsInput.Recording]
    let totalMs: Int
    let equivalence: Stats.Equivalence?
    /// The current year and All time show today's rarities and anniversaries.
    let includesToday: Bool
}

/// The Highlights row: each kind only when the period holds its value, in a fixed order.
private func highlights(_ input: StatsInput, zone: TimeZone, sources: HighlightSources) -> [Highlight] {
    var list = [
        busiestDay(sources.days, range: sources.range),
        longestRecording(sources.recordings),
        mostRecorded(sources.entries, recordings: sources.recordings),
    ].compactMap(\.self)
    if sources.totalMs > 0 {
        list.append(.recorded(totalMs: sources.totalMs, equivalence: sources.equivalence))
    }
    if sources.includesToday {
        let rarest = rarities(sources.current, instruments: input.instruments).prefix(maxHighlightRarities)
        let anniversaries = onThisDay(
            input, zone: zone, entries: sources.entries, recordings: sources.liveRecordings
        ).prefix(maxHighlightAnniversaries)
        list += rarest.map(Highlight.rarity) + anniversaries.map(Highlight.onThisDay)
    }
    return Array(list.prefix(maxHighlights))
}

// MARK: - Period stats

/// The four measures of one period, their change against the year before, the series the tiles
/// and Over time chart draw, and the Highlights, Activity, When you play, Most played, Played
/// with, and Places cards.
public func computePeriodStats(_ input: StatsInput, period: Period) -> PeriodStats {
    let zone = TimeZone(identifier: input.timeZone) ?? .gmt
    let entries = catalogEntries(input)
    let items = DatedItems(input, zone: zone, entries: entries)
    let overview = overview(input, items: items)
    let trackingStart = overview.trackingStart
    let range = periodRange(period, overview: overview, today: input.today)
    let days = dayCounts(input, zone: zone, entries: entries)
    let beforeTracking = trackingStart.map { precedes(range.end, $0) } ?? false
    let grid =
        beforeTracking || activeDays(days, within: range).count < minActiveDays
        ? nil : hourGrid(input, zone: zone, start: range.start, end: range.end)
    // A grid of zeros has nothing to show, so the card is absent.
    let hours = grid.flatMap { grid in grid.contains { row in row.contains { $0 > 0 } } ? grid : nil }
    let liveRecordings = input.recordings.filter { !isSet($0.deletedAt) }
    let recordings = liveRecordings.filter { recording in
        localDate(recording.recordedAt, in: zone).map { range.contains($0) } ?? false
    }
    let totalMs = recordings.reduce(0) { $0 + trimmedLength($1) }
    let current = entries.filter { !isSet($0.userTune.archivedAt) }
    let periodEquivalence = equivalence(
        totalMs: totalMs, today: input.today, current: current, recordings: recordings)
    let previous: PeriodStats.PreviousValues?
    let previousSeries: [PeriodStats.SeriesPoint]
    let includesToday: Bool
    switch period {
    case .year(let year):
        previous = previousValues(items, year: year, trackingStart: trackingStart, today: input.today)
        previousSeries =
            year - 1 >= overview.years[0]
            ? seriesPoints(items, spans: yearMonthSpans(year - 1), trackingStart: trackingStart) : []
        includesToday = year == yearOf(input.today)
    case .allTime:
        previous = nil
        previousSeries = []
        includesToday = true
    }
    return PeriodStats(
        period: period,
        start: range.start,
        end: range.end,
        totals: measureValues(items, range: range, trackingStart: trackingStart),
        previous: previous,
        series: seriesPoints(items, spans: seriesSpans(period, range: range), trackingStart: trackingStart),
        previousSeries: previousSeries,
        activity: activity(days, range: activityRange(period, range: range, today: input.today)),
        hours: hours,
        busiestTime: busiestTime(hours),
        mostPlayed: beforeTracking ? [] : mostPlayed(input, zone: zone, entries: entries, range: range),
        recorded: Stats.Recorded(count: recordings.count, totalMs: totalMs),
        equivalence: periodEquivalence,
        players: playerCounts(recordings),
        places: groupPlaces(recordings, places: input.places),
        highlights: highlights(
            input, zone: zone,
            sources: HighlightSources(
                days: days, entries: entries, current: current, range: range, recordings: recordings,
                liveRecordings: liveRecordings, totalMs: totalMs, equivalence: periodEquivalence,
                includesToday: includesToday)))
}
