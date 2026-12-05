import CrosstuneCommands
import CrosstuneVocabulary
import Foundation

/// Every word the stats screen and the Settings summary row show, as the web writes them.
public enum StatsCopy {
    nonisolated public static let title = "Stats"

    nonisolated public static let countsHeader = "Catalog"
    nonisolated public static let recordedHeader = "Recorded"
    nonisolated public static let monthsHeader = "Over time"
    nonisolated public static let activityHeader = "Activity"
    nonisolated public static let onThisDayHeader = "On this day"
    nonisolated public static let raritiesHeader = "Rarities"

    nonisolated public static let tunesLabel = "Tunes"
    nonisolated public static let listsLabel = "Lists"
    nonisolated public static let recordingsLabel = "Recordings"
    nonisolated public static let linksLabel = "Links"

    nonisolated public static let tunesAddedLabel = "Tunes added"
    /// The period that covers every year with data.
    nonisolated public static let allTime = "All time"
    nonisolated public static let activityHint = "Tap a day to see what happened."
    /// Names the key grid for assistive technology.
    nonisolated public static let keyGridCaption = "Tunes by key and mode"

    /// Column headings for the key grid, short enough to sit side by side at phone width.
    nonisolated public static let modeColumns = [
        "major": "Maj", "minor": "Min", "dorian": "Dor", "mixolydian": "Mix", "modal": "Modal", "other": "Other",
    ]

    nonisolated static func count(_ n: Int, _ one: String, _ many: String) -> String {
        "\(groupedThousands(n)) \(n == 1 ? one : many)"
    }

    nonisolated private static func countTunes(_ n: Int) -> String { count(n, "tune", "tunes") }
    nonisolated private static func countRecordings(_ n: Int) -> String { count(n, "recording", "recordings") }
    nonisolated private static func countScans(_ n: Int) -> String { count(n, "scan", "scans") }

    /// The Settings row that opens the stats screen. Scans appear only when there are any.
    nonisolated public static func summaryLine(tunes: Int, lists: Int, recordings: Int, scans: Int, ms: Int) -> String {
        [
            countTunes(tunes), count(lists, "list", "lists"), countRecordings(recordings),
            scans > 0 ? countScans(scans) : nil, formatRecorded(ms),
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }

    /// The button that opens a breakdown past its first rows: `Show all 12`.
    nonisolated public static func showAll(_ count: Int) -> String {
        "Show all \(groupedThousands(count))"
    }

    /// The recorded total: `37 recordings · 9 h 12 min`.
    nonisolated public static func recordedLine(recordings: Int, ms: Int) -> String {
        "\(countRecordings(recordings)) · \(formatRecorded(ms))"
    }

    /// The quiet line under the counts, shown only when some tunes are archived.
    nonisolated public static func archivedLine(_ n: Int) -> String {
        "\(count(n, "archived tune", "archived tunes")), not counted above"
    }

    /// The counts block's scans line, shown only when there are any: `86 scans across 41 tunes`.
    nonisolated public static func scansLine(scans: Int, tunes: Int) -> String {
        "\(countScans(scans)) across \(countTunes(tunes))"
    }

    /// A key's total in the key grid, as assistive technology reads its control.
    nonisolated public static func keyCellLabel(_ key: String, _ n: Int) -> String {
        "\(key), \(countTunes(n))"
    }

    /// One key and mode cell of the key grid.
    nonisolated public static func keyModeCellLabel(_ key: String, _ mode: String, _ n: Int) -> String {
        "\(key) \(mode), \(countTunes(n))"
    }

    nonisolated private static func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        // The web writes dates in en-US whatever the device's language, and so do these.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = template
        return formatter
    }

    // Made once: the heatmap formats a day per active cell on every redraw.
    nonisolated private static let plainDate = formatter("yyyy-MM-dd")
    nonisolated private static let shortMonth = formatter("MMM")
    nonisolated private static let monthYear = formatter("MMM yyyy")
    nonisolated private static let longMonthYear = formatter("MMMM yyyy")
    nonisolated private static let dayThisYear = formatter("MMM d")
    nonisolated private static let dayOtherYear = formatter("MMM d, yyyy")

    nonisolated private static func utcDate(_ text: String) -> Date? {
        plainDate.date(from: String(text.prefix(10)))
    }

    /// The month label over each heatmap column: the short month at the week holding its 1st, or
    /// nil. Two 1sts are at least four weeks apart, so no two labels crowd each other.
    nonisolated public static func weekMonthLabels(_ days: [Stats.Day]) -> [String?] {
        stride(from: 0, to: days.count, by: 7).map { start in
            let week = days[start..<min(start + 7, days.count)]
            guard let first = week.first(where: { $0.date.hasSuffix("-01") }), let date = utcDate(first.date)
            else { return nil }
            return shortMonth.string(from: date)
        }
    }

    /// `YYYY-MM` as `Oct 2026`.
    nonisolated public static func monthLabel(_ month: String) -> String {
        utcDate("\(month)-01").map(monthYear.string) ?? month
    }

    /// One month's bar, as assistive technology reads it.
    nonisolated public static func monthBarLabel(_ month: String, _ n: Int) -> String {
        "\(monthLabel(month)): \(groupedThousands(n))"
    }

    /// A heatmap day's detail, with only the nonzero parts and the year only when it is not
    /// `today`'s: "Mar 14 · 12 plays · 2 practice sessions · 3 scans viewed · 3 tunes added".
    nonisolated public static func dayDetail(_ day: Stats.Day, today: String) -> String {
        let format = day.date.prefix(4) == today.prefix(4) ? dayThisYear : dayOtherYear
        let date = utcDate(day.date).map(format.string) ?? day.date
        let parts: [String?] = [
            day.plays > 0 ? count(day.plays, "play", "plays") : nil,
            day.practiceSessions > 0 ? count(day.practiceSessions, "practice session", "practice sessions") : nil,
            day.scanViews > 0 ? count(day.scanViews, "scan viewed", "scans viewed") : nil,
            day.recordings > 0 ? countRecordings(day.recordings) : nil,
            day.tunesAdded > 0 ? count(day.tunesAdded, "tune added", "tunes added") : nil,
            day.statusChanges > 0 ? count(day.statusChanges, "status change", "status changes") : nil,
        ]
        return ([date] + parts.compactMap { $0 }).joined(separator: " · ")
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

    nonisolated private static func instrumentWord(_ instrument: String?) -> String {
        guard let instrument else { return "" }
        return Vocabulary.instrumentLabels[instrument]?.lowercased() ?? instrument
    }

    /// One rarity line. The tune it names shows beside it.
    nonisolated public static func rarityLine(_ rarity: Stats.Rarity) -> String {
        switch rarity.attribute {
        case .keyMode: "Your only tune in \(rarity.value)"
        case .timeSignature: "Your only \(rarity.value) tune"
        case .tuning: "Your only \(instrumentWord(rarity.instrument)) tune in \(rarity.value)"
        case .tuneType: "Your only \(rarity.value)"
        case .genre: "Your only \(rarity.value) tune"
        }
    }

    // MARK: - Period, measures, and Over time

    nonisolated public static let tunesLearnedLabel = "Tunes learned"
    nonisolated public static let timePlayingLabel = "Time playing recordings"
    nonisolated public static let firstYear = "First year"
    /// The header label above the current year.
    nonisolated public static let currentYearRange = "January 1 to today"
    /// The header label above a past year.
    nonisolated public static let pastYearRange = "January to December"
    /// The time-playing tile's value for a period that ends before tracking started.
    nonisolated public static let notRecordedValue = "–"
    /// Names the year arrows for assistive technology and the pointer's tooltip.
    nonisolated public static let previousYear = "Previous year"
    nonisolated public static let nextYear = "Next year"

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

    /// The period's name as the header shows it, large: `2026`, or `All time`.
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
}
