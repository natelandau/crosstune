import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import Foundation

/// Every word the stats screen and the Settings summary row show, as the web writes them.
public enum StatsCopy {
    nonisolated public static let title = "Stats"

    nonisolated public static let catalogHeader = "Catalog"
    nonisolated public static let monthsHeader = "Over time"
    nonisolated public static let highlightsHeader = "Highlights"
    nonisolated public static let activityHeader = "Activity"
    nonisolated public static let whenYouPlayHeader = "When you play"
    nonisolated public static let mostPlayedHeader = "Most played"
    nonisolated public static let keysHeader = "Keys"
    nonisolated public static let playedWithHeader = "Played with"
    nonisolated public static let placesHeader = "Places"

    nonisolated public static let tunesLabel = "Tunes"
    nonisolated public static let listsLabel = "Lists"
    nonisolated public static let recordingsLabel = "Recordings"
    nonisolated public static let linksLabel = "Links"

    nonisolated public static let tunesAddedLabel = "Tunes Added"
    /// The period that covers every year with data.
    nonisolated public static let allTime = "All Time"
    /// Opens a breakdown past its first rows.
    nonisolated public static let showAll = "Show All"
    /// Closes an opened breakdown back to its first rows.
    nonisolated public static let showLess = "Show Less"
    /// The scope line of the cards that describe today's catalog in every period.
    nonisolated public static let today = "Today"
    nonisolated public static let mostPlayedLine = "Time playing your recordings of each tune"
    nonisolated public static let playedWithLine = "People on your recordings"
    nonisolated public static let placesLine = "Where your recordings were made"
    /// A place known only by its coordinates.
    nonisolated public static let unnamedPlace = "Unnamed place"

    nonisolated static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(groupedThousands(n)) \(n == 1 ? one : many)"
    }

    nonisolated static func countTunes(_ n: Int) -> String { count(n, "tune", "tunes") }
    nonisolated static func countRecordings(_ n: Int) -> String { count(n, "recording", "recordings") }
    nonisolated private static func countScans(_ n: Int) -> String { count(n, "scan", "scans") }

    /// The Settings row that opens the stats screen. Scans appear only when there are any.
    nonisolated public static func summaryLine(tunes: Int, lists: Int, recordings: Int, scans: Int, ms: Int) -> String {
        [
            countTunes(tunes), count(lists, "list", "lists"), countRecordings(recordings),
            scans > 0 ? countScans(scans) : nil, formatRecorded(ms),
        ]
        .compactMap { $0 }
        .joined(separator: TuneDetailText.separator)
    }

    /// The Catalog card's archived part, shown only when some tunes are archived.
    nonisolated public static func archivedLine(_ n: Int) -> String {
        "\(count(n, "archived tune", "archived tunes")), not counted above"
    }

    /// The Catalog card's scans part, shown only when there are any: `86 scans across 41 tunes`.
    nonisolated public static func scansLine(scans: Int, tunes: Int) -> String {
        "\(countScans(scans)) across \(countTunes(tunes))"
    }

    /// The Catalog card's line under its legend: lists, links, scans across tunes, and archived
    /// tunes, each only when nonzero. Nil when every one is zero.
    nonisolated public static func catalogCountsLine(_ counts: Stats.Counts) -> String? {
        TuneDetailText.joined([
            counts.lists > 0 ? "\(listsLabel) \(groupedThousands(counts.lists))" : nil,
            counts.links > 0 ? "\(linksLabel) \(groupedThousands(counts.links))" : nil,
            counts.scans > 0 ? scansLine(scans: counts.scans, tunes: counts.scanTunes) : nil,
            counts.archived > 0 ? archivedLine(counts.archived) : nil,
        ])
    }

    /// A breakdown row as assistive technology reads it: `Irish, 3 tunes`.
    nonisolated public static func valueLabel(_ value: String, _ n: Int) -> String {
        "\(value), \(countTunes(n))"
    }

    /// The Keys headline, from the top row: `Mostly D`.
    nonisolated public static func keysHeadline(_ name: String) -> String {
        "Mostly \(name)"
    }

    /// The Played with headline, from the first name as written: `Ruth Adams most of all`.
    nonisolated public static func playedWithHeadline(_ name: String) -> String {
        "\(name) most of all"
    }

    /// The Places headline: `7 places`.
    nonisolated public static func placesHeadline(_ n: Int) -> String {
        count(n, "place", "places")
    }

    /// The selected pin's name and count under the Places map: `The Hall · 2 recordings`.
    nonisolated public static func placeDetail(name: String?, count: Int) -> String {
        (name ?? unnamedPlace) + TuneDetailText.separator + countRecordings(count)
    }

    nonisolated private static func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        // The web writes dates in en-US whatever the device's language, and so do these.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = template
        return formatter
    }

    // Made once: the Activity card formats a day per active cell.
    nonisolated private static let plainDate = formatter("yyyy-MM-dd")
    nonisolated private static let shortMonth = formatter("MMM")
    nonisolated private static let monthYear = formatter("MMM yyyy")
    nonisolated private static let longMonthYear = formatter("MMMM yyyy")
    nonisolated private static let dayThisYear = formatter("MMM d")
    nonisolated private static let dayOtherYear = formatter("MMM d, yyyy")
    nonisolated private static let weekdayDayThisYear = formatter("EEE, MMM d")
    nonisolated private static let weekdayDayOtherYear = formatter("EEE, MMM d, yyyy")

    nonisolated private static func utcDate(_ text: String) -> Date? {
        plainDate.date(from: String(text.prefix(10)))
    }

    /// The month label over each column of the Activity year grid: the short month at the week
    /// holding its 1st, or nil. Two 1sts are at least four weeks apart, so no two labels crowd
    /// each other.
    nonisolated public static func weekMonthLabels(_ calendar: ActivityCalendar) -> [String?] {
        let cells = calendar.leadingBlanks + calendar.days.count
        return stride(from: 0, to: cells, by: 7).map { start in
            let first = max(start - calendar.leadingBlanks, 0)
            let week = calendar.days[first..<min(start + 7 - calendar.leadingBlanks, calendar.days.count)]
            guard let day = week.first(where: { $0.date.hasSuffix("-01") }), let date = utcDate(day.date)
            else { return nil }
            return shortMonth.string(from: date)
        }
    }

    /// `YYYY-MM` as `Oct 2026`.
    nonisolated public static func monthLabel(_ month: String) -> String {
        utcDate("\(month)-01").map(monthYear.string) ?? month
    }

    nonisolated private static func yearsAgo(_ years: Int) -> String {
        years == 1 ? "one year ago" : "\(years) years ago"
    }

    nonisolated private static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// One on-this-day line. `title` names the tune, or for a recording line its tune or its own
    /// label. Nil, when nothing names it, reads as "a tune" or "a recording".
    nonisolated public static func onThisDayLine(_ line: Stats.OnThisDay, title: String?) -> String {
        let ago = yearsAgo(line.years)
        let name = title ?? "a tune"
        return switch line.kind {
        case .firstTune: "Your first tune, \(name), \(ago)"
        case .firstRecording: "Your first recording, \(ago)"
        case .tuneAdded: "\(capitalized(ago)) you added \(name)"
        // A recording counts on the day it was added, which may be long after it was played.
        case .recording:
            title.map { "\(capitalized(ago)) you added a recording of \($0)" }
                ?? "\(capitalized(ago)) you added a recording"
        case .learned: "You learned \(name) \(ago)"
        }
    }

    nonisolated private static func instrumentWord(_ instrument: String?, played: Set<String>) -> String {
        guard let instrument else { return "" }
        return Vocabulary.instrumentName(instrument, played: played).lowercased()
    }

    /// One rarity line. The tune it names shows beside it.
    nonisolated public static func rarityLine(_ rarity: Stats.Rarity, played: Set<String>) -> String {
        switch rarity.attribute {
        case .keyMode: "Your only tune in \(rarity.value)"
        case .timeSignature: "Your only \(rarity.value) tune"
        case .tuning: "Your only \(instrumentWord(rarity.instrument, played: played)) tune in \(rarity.value)"
        case .tuneType: "Your only \(rarity.value)"
        case .genre: "Your only \(rarity.value) tune"
        }
    }

    // MARK: - Period, measures, and Over time

    nonisolated public static let tunesLearnedLabel = "Tunes Learned"
    nonisolated public static let timePlayingLabel = "Time Playing Recordings"
    nonisolated public static let firstYear = "First year"
    /// The header label above the current year.
    nonisolated public static let currentYearRange = "January 1 to today"
    /// The header label above a past year.
    nonisolated public static let pastYearRange = "January to December"
    /// The time-playing tile's value for a period that ends before tracking started.
    nonisolated public static let notRecordedValue = "–"
    /// Names the year arrows for assistive technology and the pointer's tooltip.
    nonisolated public static let previousYear = "Previous Year"
    nonisolated public static let nextYear = "Next Year"

    nonisolated public static func measureLabel(_ measure: StatsMeasure) -> String {
        switch measure {
        case .tunesAdded: tunesAddedLabel
        case .tunesLearned: tunesLearnedLabel
        case .recordings: recordingsLabel
        case .timePlaying: timePlayingLabel
        }
    }

    /// A stretch of time as `3 h 12 m`, or `42 min` under an hour. Minutes round down.
    nonisolated public static func formatTimePlaying(_ ms: Int) -> String {
        let minutes = ms / 60_000
        let hours = minutes / 60
        return hours > 0 ? "\(hours) h \(minutes % 60) m" : "\(minutes) min"
    }

    /// All time's header label and scope: `Since August 2024`, from the `YYYY-MM` of the oldest item.
    nonisolated public static func sinceLabel(_ month: String) -> String {
        "Since \(utcDate("\(month)-01").map(longMonthYear.string) ?? month)"
    }

    /// The `YYYY-MM` All time starts at: the oldest item's, or `today`'s with no data.
    nonisolated private static func firstMonth(_ firstMonth: String?, today: String) -> String {
        firstMonth ?? String(today.prefix(7))
    }

    /// The header label above the year.
    nonisolated public static func periodHeaderLabel(_ period: Period, today: String, firstMonth: String?) -> String {
        switch period {
        case .allTime: sinceLabel(Self.firstMonth(firstMonth, today: today))
        case .year(let year): year == calendarYear(today) ? currentYearRange : pastYearRange
        }
    }

    /// The period's name as the header shows it, large: `2026`, or `All Time`.
    nonisolated public static func periodName(_ period: Period) -> String {
        switch period {
        case .allTime: allTime
        case .year(let year): String(year)
        }
    }

    /// The scope a unit line ends with: `in 2026`, or `since August 2024` for All time.
    nonisolated public static func periodScope(_ period: Period, today: String, firstMonth: String?) -> String {
        switch period {
        case .year(let year): return "in \(year)"
        case .allTime:
            let since = sinceLabel(Self.firstMonth(firstMonth, today: today))
            return since.prefix(1).lowercased() + since.dropFirst()
        }
    }

    /// The scope of one Over time bar: `in Mar 2026` for a month, `in 2025` for a year.
    nonisolated public static func seriesScope(_ label: String) -> String {
        "in \(seriesName(label))"
    }

    /// A series point's name as assistive technology reads it: `Mar 2026`, or `2025`.
    nonisolated public static func seriesName(_ label: String) -> String {
        label.count == 4 ? label : monthLabel(label)
    }

    /// A series point's short name under its bar: `Mar` for a month, `2025` for a year.
    nonisolated public static func seriesAxisLabel(_ label: String) -> String {
        label.count == 4 ? label : utcDate("\(label)-01").map(shortMonth.string) ?? label
    }

    /// A measure's unit, singular at one: `tunes added`, `recordings made`.
    nonisolated private static func measureUnit(_ measure: StatsMeasure, _ n: Double) -> String {
        let one = n == 1
        return switch measure {
        case .tunesAdded: one ? "tune added" : "tunes added"
        case .tunesLearned: one ? "tune learned" : "tunes learned"
        case .recordings: one ? "recording made" : "recordings made"
        case .timePlaying: "playing your recordings"
        }
    }

    /// The unit under a measure's value: `tunes added in 2026`, `recordings made in Mar 2026`, or
    /// `playing your recordings since August 2024`. `n` picks the singular.
    nonisolated public static func measureUnitLine(_ measure: StatsMeasure, _ n: Int, scope: String) -> String {
        "\(measureUnit(measure, Double(n))) \(scope)"
    }

    /// A measure's value as a tile or headline shows it; time playing is in ms.
    nonisolated public static func measureValue(_ measure: StatsMeasure, _ value: Int) -> String {
        measure == .timePlaying ? formatTimePlaying(value) : groupedThousands(value)
    }

    /// A period's total as a tile or headline shows it, or the dash for time playing in a period
    /// that ends before tracking started.
    nonisolated public static func totalValue(_ measure: StatsMeasure, _ value: Int?) -> String {
        value.map { measureValue(measure, $0) } ?? notRecordedValue
    }

    /// The selected bar's line: `tunes added in Mar 2026 · 4 in Mar 2025`.
    nonisolated public static func selectedBarLine(
        _ measure: StatsMeasure, _ value: Int, scope: String, previous: Int, previousScope: String
    ) -> String {
        "\(measureUnitLine(measure, value, scope: scope)) · \(measureValue(measure, previous)) \(previousScope)"
    }

    /// The dashed line's label: `Average 4 tunes added`, to one decimal place.
    nonisolated public static func averageLine(_ measure: StatsMeasure, _ average: Double) -> String {
        if measure == .timePlaying {
            return "Average \(formatTimePlaying(Int(average))) \(measureUnit(measure, average))"
        }
        let rounded = (average * 10).rounded() / 10
        return "Average \(rounded.formatted(oneDecimal)) \(measureUnit(measure, rounded))"
    }

    nonisolated private static let oneDecimal = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US"))
        .precision(.fractionLength(0...1))

    /// A tile's change from the year before: `▲ 12 vs 2025`, `▼ 3 h 10 m vs 2025`. No change, or a
    /// change that rounds to zero in the shown unit, reads `0 vs 2025`, with no arrow.
    nonisolated public static func changeLine(
        _ measure: StatsMeasure, value: Int, previous: Int, previousYear: Int
    ) -> String {
        let delta = value - previous
        let shown = measureValue(measure, abs(delta))
        if delta == 0 || shown == measureValue(measure, 0) { return "0 vs \(previousYear)" }
        return "\(delta > 0 ? "▲" : "▼") \(shown) vs \(previousYear)"
    }

    /// The time-playing tile's note for a period before tracking: `Not recorded before Oct 2026`.
    nonisolated public static func notRecordedBefore(_ trackingStart: String) -> String {
        "Not recorded before \(monthLabel(String(trackingStart.prefix(7))))"
    }

    /// The period header's sentence: `In 2026 you added 48 tunes, learned 19, and made 37
    /// recordings.` `learned` is nil for a musician who does not use learning.
    nonisolated public static func summarySentence(
        _ period: Period, today: String, firstMonth: String?, added: Int, learned: Int?, recordings: Int
    ) -> String {
        let lead =
            switch period {
            case .year(let year): "In \(year)"
            case .allTime: sinceLabel(Self.firstMonth(firstMonth, today: today))
            }
        let addedPart = "added \(countTunes(added))"
        let madePart = "made \(countRecordings(recordings))"
        guard let learned else { return "\(lead) you \(addedPart) and \(madePart)." }
        return "\(lead) you \(addedPart), learned \(groupedThousands(learned)), and \(madePart)."
    }

    // MARK: - Highlights, Activity, and When you play

    nonisolated public static let busiestDayLabel = "Busiest day"
    nonisolated public static let longestRecordingLabel = "Longest recording"
    nonisolated public static let mostRecordedLabel = "Most recorded"
    nonisolated public static let recordedLabel = "Recorded"
    nonisolated public static let onThisDayLabel = "On this day"
    /// The Activity card's scope in All time.
    nonisolated public static let lastTwelveMonths = "Last 12 months"

    nonisolated private static let weekdays = [
        "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
    ]

    /// A day as a highlight shows it: `Mar 14`, with the year only when it is not `today`'s.
    nonisolated public static func dayLabel(_ date: String, today: String) -> String {
        let format = date.prefix(4) == today.prefix(4) ? dayThisYear : dayOtherYear
        return utcDate(date).map(format.string) ?? date
    }

    /// The time-playing part of a day: `42 min playing recordings`.
    nonisolated public static func playingRecordingsPart(_ ms: Int) -> String {
        "\(formatTimePlaying(ms)) playing recordings"
    }

    /// An Activity day's nonzero parts: `42 min playing recordings`, `1 recording made`, and so on.
    nonisolated public static func activityDayParts(_ day: PeriodStats.ActivityDay) -> [String] {
        dayParts(
            playingMs: day.playingMs, scanViews: day.scanViews, recordings: day.recordings,
            tunesAdded: day.tunesAdded, statusChanges: day.statusChanges)
    }

    /// A day's nonzero parts, in the order the Activity day detail lists them.
    nonisolated private static func dayParts(
        playingMs: Int, scanViews: Int = 0, recordings: Int, tunesAdded: Int, statusChanges: Int = 0
    ) -> [String] {
        [
            playingMs > 0 ? playingRecordingsPart(playingMs) : nil,
            scanViews > 0 ? count(scanViews, "scan viewed", "scans viewed") : nil,
            recordings > 0 ? count(recordings, "recording made", "recordings made") : nil,
            tunesAdded > 0 ? count(tunesAdded, "tune added", "tunes added") : nil,
            statusChanges > 0 ? count(statusChanges, "status change", "status changes") : nil,
        ]
        .compactMap { $0 }
    }

    /// The Busiest day highlight's detail: its time playing, or with none, what else the day
    /// held in the Activity day detail's words, `1 recording made`. Nil for a day with none of them.
    nonisolated public static func busiestDayDetail(playingMs: Int, recordings: Int, tunesAdded: Int) -> String? {
        if playingMs > 0 { return playingRecordingsPart(playingMs) }
        return TuneDetailText.joined(dayParts(playingMs: 0, recordings: recordings, tunesAdded: tunesAdded))
    }

    /// An Activity day's detail, with the year only when it is not `today`'s: `Sun, Mar 14 · 42 min
    /// playing recordings · 1 recording made · 2 tunes added`.
    nonisolated public static func activityDayDetail(_ day: PeriodStats.ActivityDay, today: String) -> String {
        let format = day.date.prefix(4) == today.prefix(4) ? weekdayDayThisYear : weekdayDayOtherYear
        let date = utcDate(day.date).map(format.string) ?? day.date
        return ([date] + activityDayParts(day)).joined(separator: TuneDetailText.separator)
    }

    /// The Activity headline: `212 days with music`.
    nonisolated public static func daysWithMusic(_ n: Int) -> String {
        count(n, "day with music", "days with music")
    }

    /// The Recorded highlight's value: `9 h 12 m recorded`.
    nonisolated public static func recordedTotal(_ ms: Int) -> String {
        "\(formatTimePlaying(ms)) recorded"
    }

    /// A rarity card's detail, from the local date its tune was added: `Added Mar 2025`.
    nonisolated public static func addedMonthLine(_ date: String) -> String {
        "Added \(monthLabel(String(date.prefix(7))))"
    }

    /// The When you play headline: `Sunday afternoons`.
    nonisolated public static func busiestTimeHeadline(_ time: PeriodStats.BusiestTime) -> String {
        let part =
            switch time.part {
            case .morning: "mornings"
            case .afternoon: "afternoons"
            case .evening: "evenings"
            case .night: "nights"
            }
        return "\(weekdayName(time.weekday)) \(part)"
    }

    /// An hour of the day on a 12-hour clock: `12 am`, `3 pm`.
    nonisolated public static func hourLabel(_ hour: Int) -> String {
        "\(hour % 12 == 0 ? 12 : hour % 12) \(hour < 12 ? "am" : "pm")"
    }

    /// A When you play row's short weekday name, `weekday` 0 for Monday: `Mon`.
    nonisolated public static func weekdayShortName(_ weekday: Int) -> String {
        String(weekdayName(weekday).prefix(3))
    }

    /// One When you play cell, `weekday` 0 for Monday: `Sundays, 3 pm · 2 h 40 m`.
    nonisolated public static func hourCellDetail(weekday: Int, hour: Int, ms: Int) -> String {
        "\(weekdayName(weekday))s, \(hourLabel(hour)) · \(formatTimePlaying(ms))"
    }

    nonisolated private static func weekdayName(_ weekday: Int) -> String {
        guard weekdays.indices.contains(weekday) else {
            assertionFailure("weekday must be 0 for Monday through 6 for Sunday")
            return ""
        }
        return weekdays[weekday]
    }

    // MARK: - Play statistics

    /// The Most played switch's two choices.
    nonisolated public static let mostPlayedPlaysLabel = "Plays"
    nonisolated public static let mostPlayedTimeLabel = "Time"
    nonisolated public static let mostPlayedPlaysLine = "Plays of each tune, recordings and links"
    /// What VoiceOver names the Most played switch.
    nonisolated public static let mostPlayedRankingLabel = "Rank by"

    nonisolated public static let onRepeatLabel = "On repeat"
    nonisolated public static let speedGainLabel = "Biggest speed gain"
    nonisolated public static let mostLoopedLabel = "Most looped"

    nonisolated public static let howYouPlayHeader = "How you play"
    nonisolated public static let howYouPlayLine = "Speed, loops, keys, and more from the player"

    /// A tune's play count in Most played: `48 plays`.
    nonisolated public static func countPlays(_ n: Int) -> String { count(n, "play", "plays") }

    /// The On repeat highlight's detail: `11 plays in a row`.
    nonisolated public static func playsInARow(_ n: Int) -> String { "\(countPlays(n)) in a row" }

    /// The Biggest speed gain highlight's detail: `60% to 100%`.
    nonisolated public static func speedChange(from: Int, to: Int) -> String { "\(from)% to \(to)%" }

    /// A Speed list row's value, drawn beside its range: `60% → 100%`.
    nonisolated public static func speedRange(from: Int, to: Int) -> String { "\(from)% → \(to)%" }

    /// A loop's name: its label, else its time range, `0:32–0:48`.
    nonisolated public static func loopName(label: String?, startMs: Int, endMs: Int) -> String {
        if let label, !label.isEmpty { return label }
        // The same clock the player shows.
        return "\(ScrubDrag.clockText(Double(startMs) / 1000))–\(ScrubDrag.clockText(Double(endMs) / 1000))"
    }

    /// The Most looped highlight's detail: the loop's tune and its time, `Morrison's Jig, 2 h 10 m`,
    /// or the time alone for a loop with no tune.
    nonisolated public static func mostLoopedDetail(tuneTitle: String?, ms: Int) -> String {
        let time = formatTimePlaying(ms)
        return tuneTitle.map { "\($0), \(time)" } ?? time
    }

    /// A Keys row's note for the time a pitch shift moved into it. A whole hour drops its zero
    /// minutes: `1 h by pitch shift`, `2 h 30 m by pitch shift`.
    nonisolated public static func byPitchShift(_ ms: Int) -> String {
        let minutes = ms / 60_000
        let time = minutes >= 60 && minutes % 60 == 0 ? "\(minutes / 60) h" : formatTimePlaying(ms)
        return "\(time) by pitch shift"
    }

    /// An Isolate row's value: `12 times`.
    nonisolated public static func countTimes(_ n: Int) -> String { count(n, "time", "times") }

    /// The Speed tile's value: the tunes that reached full speed, else the tunes slowed down.
    nonisolated public static func speedTileValue(_ speed: PlayStats.Speed) -> String {
        countTunes(speed.reachedFull > 0 ? speed.reachedFull : speed.belowFull)
    }

    nonisolated public static func speedTileDetail(_ speed: PlayStats.Speed) -> String {
        speed.reachedFull > 0 ? "reached 100%" : "slowed down"
    }

    nonisolated public static func keysTileValue(_ keys: PlayStats.Keys) -> String {
        count(keys.keyCount, "key", "keys")
    }

    /// The Keys tile's detail, only when a key was played by pitch shift alone.
    nonisolated public static func keysTileDetail(_ keys: PlayStats.Keys) -> String? {
        keys.shiftedOnly > 0 ? "\(groupedThousands(keys.shiftedOnly)) only by pitch shift" : nil
    }

    /// The Links tile's detail from the service with the most plays: `Mostly YouTube`.
    nonisolated public static func linksTileDetail(service: String) -> String {
        "Mostly \(LinkText.providerLabel(service))"
    }

    /// The How you play headline: the first of tunes up to full speed, loops played, and keys that
    /// holds, else the first tile that shows, in tile order. Nil when no tile shows.
    nonisolated public static func howYouPlayHeadline(_ play: PlayStats) -> String? {
        if let speed = play.speed, speed.reachedFull > 0 {
            return "\(countTunes(speed.reachedFull)) up to full speed"
        }
        if let loops = play.loops { return "\(count(loops.loopCount, "loop", "loops")) played" }
        if let keys = play.keys { return keysTileValue(keys) }
        if let speed = play.speed { return "\(countTunes(speed.belowFull)) slowed down" }
        if let isolate = play.isolate { return "\(countTimes(isolate.sessions)) with Isolate" }
        if let links = play.links { return count(links.plays, "link play", "link plays") }
        if let skipped = play.skipped { return "\(count(skipped.skipped, "skip", "skips")) in lists" }
        return nil
    }
}
