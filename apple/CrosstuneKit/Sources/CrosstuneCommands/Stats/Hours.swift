import CrosstuneStore
import CrosstuneVocabulary
import Foundation

private let hourMs = 3_600_000
private let weekdays = 7
private let hoursPerDay = 24

/// One stretch of time playing recordings: a play event of a recording, or a session.
struct PlayingEvent {
    let startedAt: String
    let ms: Int
    let tuneID: String?
}

/// Every event that counts as time playing recordings. A play of a link, or one with no
/// recording, is not one and counts nowhere.
func playingEvents(_ input: StatsInput) -> [PlayingEvent] {
    input.playEvents.filter { isSet($0.recordingID) }.map {
        PlayingEvent(startedAt: $0.startedAt, ms: $0.listenedMs, tuneID: $0.tuneID)
    }
        + input.practiceSessions.map {
            PlayingEvent(startedAt: $0.startedAt, ms: $0.durationMs, tuneID: $0.tuneID)
        }
}

/// Time playing and recorded length by local weekday (Monday first) and hour, for the items that
/// start from `start` through `end`. A play spreads over every local hour it spans, so the hour a
/// clock change skips gets nothing and the hour it repeats gets both stretches.
func hourGrid(_ input: StatsInput, zone: TimeZone, start: String, end: String) -> [[Int]] {
    var grid = Array(repeating: Array(repeating: 0, count: hoursPerDay), count: weekdays)
    func startsInRange(_ date: String) -> Bool { !precedes(date, start) && !precedes(end, date) }

    for event in playingEvents(input) {
        guard let started = Timestamp(iso: event.startedAt), var local = localDateTime(started, in: zone),
            startsInRange(local.date)
        else { continue }
        var at = Int(started.milliseconds)
        var remaining = event.ms
        while remaining > 0 {
            let intoHour = local.minute * 60_000 + local.second * 1000 + local.millisecond
            let stretch = min(remaining, hourMs - intoHour)
            grid[local.weekday][local.hour] += stretch
            remaining -= stretch
            at += stretch
            if remaining > 0 {
                guard let next = localDateTime(Timestamp(milliseconds: Int64(at)), in: zone) else {
                    assertionFailure("A play's later hour has no local reading")
                    break
                }
                local = next
            }
        }
    }
    for recording in input.recordings where !isSet(recording.deletedAt) {
        guard let recordedAt = Timestamp(iso: recording.recordedAt),
            let local = localDateTime(recordedAt, in: zone), startsInRange(local.date)
        else { continue }
        grid[local.weekday][local.hour] += trimmedLength(recording)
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
