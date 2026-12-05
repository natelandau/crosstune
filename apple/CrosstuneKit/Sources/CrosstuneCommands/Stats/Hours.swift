import CrosstuneStore
import CrosstuneVocabulary
import Foundation

private let hourMs = 3_600_000
private let weekdays = 7
private let hoursPerDay = 24

/// One stretch of time playing recordings: a play event of a recording, or a session.
struct PlayingEvent: Sendable {
    let startedAt: String
    let ms: Int
    let tuneID: String?
}

/// Every event that counts as time playing recordings. A play of a link, or one with no
/// recording, is not one and counts nowhere.
private func playingEvents(_ input: StatsInput) -> [PlayingEvent] {
    input.playEvents.filter { isSet($0.recordingID) }.map {
        PlayingEvent(startedAt: $0.startedAt, ms: $0.listenedMs, tuneID: $0.tuneID)
    }
        + input.practiceSessions.map {
            PlayingEvent(startedAt: $0.startedAt, ms: $0.durationMs, tuneID: $0.tuneID)
        }
}

/// A playing event with its start read in the musician's zone, once per read of the rows.
struct LocalPlayingEvent: Sendable {
    let event: PlayingEvent
    let local: LocalDateTime
    let startMs: Int
}

/// A live recording with its `recorded_at` read in the musician's zone.
struct LocalRecording: Sendable {
    let recording: StatsInput.Recording
    let local: LocalDateTime
    let lengthMs: Int
}

/// Reads each playing event's start in `calendar`'s zone. An event whose start does not parse
/// counts nowhere.
func localPlayingEvents(_ input: StatsInput, calendar: Calendar) -> [LocalPlayingEvent] {
    playingEvents(input).compactMap { event in
        guard let started = Timestamp(iso: event.startedAt), let local = localDateTime(started, in: calendar)
        else { return nil }
        return LocalPlayingEvent(event: event, local: local, startMs: Int(started.milliseconds))
    }
}

/// Reads each live recording's `recorded_at` in `calendar`'s zone. A recording whose
/// `recorded_at` does not parse is in no period.
func localRecordings(_ input: StatsInput, calendar: Calendar) -> [LocalRecording] {
    input.recordings.compactMap { recording in
        guard !isSet(recording.deletedAt), let recordedAt = Timestamp(iso: recording.recordedAt),
            let local = localDateTime(recordedAt, in: calendar)
        else { return nil }
        return LocalRecording(recording: recording, local: local, lengthMs: trimmedLength(recording))
    }
}

private func offsetSeconds(_ milliseconds: Int, in calendar: Calendar) -> Int {
    calendar.timeZone.secondsFromGMT(for: Timestamp(milliseconds: Int64(milliseconds)).date)
}

/// Adds an event's time to every local hour it spans. Past its first hour the reading steps by
/// whole hours, unless the zone's offset differs at the end: then each hour is read again, so the
/// hour a clock change skips gets nothing and the hour it repeats gets both stretches.
private func spreadOverHours(_ grid: inout [[Int]], _ playing: LocalPlayingEvent, calendar: Calendar) {
    let local = playing.local
    var remaining = playing.event.ms
    let intoHour = local.minute * 60_000 + local.second * 1000 + local.millisecond
    let first = min(remaining, hourMs - intoHour)
    grid[local.weekday][local.hour] += first
    remaining -= first
    guard remaining > 0 else { return }
    let endMs = playing.startMs + playing.event.ms
    if offsetSeconds(playing.startMs, in: calendar) == offsetSeconds(endMs, in: calendar) {
        var (weekday, hour) = (local.weekday, local.hour)
        while remaining > 0 {
            hour += 1
            if hour == hoursPerDay {
                hour = 0
                weekday = (weekday + 1) % weekdays
            }
            let stretch = min(remaining, hourMs)
            grid[weekday][hour] += stretch
            remaining -= stretch
        }
        return
    }
    var at = playing.startMs + first
    while remaining > 0 {
        guard let next = localDateTime(Timestamp(milliseconds: Int64(at)), in: calendar) else {
            assertionFailure("A play's later hour has no local reading")
            return
        }
        let stretch = min(remaining, hourMs - (next.minute * 60_000 + next.second * 1000 + next.millisecond))
        grid[next.weekday][next.hour] += stretch
        remaining -= stretch
        at += stretch
    }
}

/// Time playing and recorded length by local weekday (Monday first) and hour, for the items that
/// start in `range`. A play spreads over every local hour it spans.
func hourGrid(
    _ events: [LocalPlayingEvent], recordings: [LocalRecording], range: DateRange, calendar: Calendar
) -> [[Int]] {
    var grid = Array(repeating: Array(repeating: 0, count: hoursPerDay), count: weekdays)
    for playing in events where range.contains(playing.local.date) {
        spreadOverHours(&grid, playing, calendar: calendar)
    }
    for recording in recordings where range.contains(recording.local.date) {
        grid[recording.local.weekday][recording.local.hour] += recording.lengthMs
    }
    return grid
}

private func hours(of part: PeriodStats.PartOfDay) -> [Int] {
    switch part {
    case .morning: Array(5...11)
    case .afternoon: Array(12...16)
    case .evening: Array(17...21)
    case .night: [22, 23, 0, 1, 2, 3, 4]
    }
}

/// The weekday with the most time in the grid, and its part of the day with the most, for the
/// When you play headline. Ties go to the earlier weekday and the earlier part.
func busiestTime(_ grid: [[Int]]?) -> PeriodStats.BusiestTime? {
    guard let grid else { return nil }
    var busiestRow = -1
    var busiestSum = 0
    for (index, row) in grid.enumerated() {
        let rowSum = row.reduce(0, +)
        if rowSum > busiestSum {
            busiestRow = index
            busiestSum = rowSum
        }
    }
    guard busiestRow >= 0 else { return nil }
    let row = grid[busiestRow]
    var best = PeriodStats.PartOfDay.morning
    var bestSum = -1
    for candidate in PeriodStats.PartOfDay.allCases {
        let partSum = hours(of: candidate).reduce(0) { $0 + row[$1] }
        if partSum > bestSum {
            best = candidate
            bestSum = partSum
        }
    }
    return PeriodStats.BusiestTime(weekday: busiestRow, part: best)
}
