import CrosstuneStore
import CrosstuneVocabulary
import Foundation

// A port of web/src/features/stats. Both clients must return the same `Stats` for every case in
// fixtures/stats, so each rule and tie-break here mirrors the web module.

private let maxOnThisDay = 3
// Under a minute recorded, no comparison reads as more than a joke.
private let minEquivalenceMs = 60_000

/// The catalog stats every period shares, from the rows on the device.
public func computeStats(_ input: StatsInput) -> Stats {
    let zone = TimeZone(identifier: input.timeZone) ?? .gmt
    let entries = catalogEntries(input)
    let current = entries.filter { !isSet($0.userTune.archivedAt) }
    let recordings = input.recordings.filter { !isSet($0.deletedAt) }
    return Stats(
        counts: counts(input, entries: entries, current: current),
        onThisDay: onThisDay(input, zone: zone, entries: entries, recordings: recordings),
        breakdowns: breakdowns(current, instruments: input.instruments),
        rarities: rarities(current, instruments: input.instruments)
    )
}

/// A recording's length between its trim points, or zero before its duration is known.
func trimmedLength(_ recording: StatsInput.Recording) -> Int {
    let end = recording.trimEndMs ?? recording.durationMs ?? 0
    return max(0, end - recording.trimStartMs)
}

// MARK: - Catalog

/// Every user-tune not deleted, with its tune when that is not deleted either.
func catalogEntries(_ input: StatsInput) -> [StatsEntry] {
    var tuneByID: [TextKey: StatsInput.Tune] = [:]
    for tune in input.tunes where !isSet(tune.deletedAt) { tuneByID[TextKey(tune.id)] = tune }
    return input.userTunes.compactMap { userTune in
        guard let tune = tuneByID[TextKey(userTune.tuneID)], !isSet(userTune.deletedAt) else { return nil }
        return StatsEntry(tune: tune, userTune: userTune)
    }
}

private func counts(_ input: StatsInput, entries: [StatsEntry], current: [StatsEntry]) -> Stats.Counts {
    func withStatus(_ status: String) -> Int { current.count { $0.userTune.status == status } }
    let currentTunes = Set(current.map { TextKey($0.tune.id) })
    let scans = input.scans.filter { !isSet($0.deletedAt) && currentTunes.contains(TextKey($0.tuneID)) }
    return Stats.Counts(
        known: withStatus("known"),
        learning: withStatus("learning"),
        wantToLearn: withStatus("want_to_learn"),
        tunes: current.count,
        archived: entries.count - current.count,
        lists: input.lists.count { !isSet($0.deletedAt) },
        recordings: input.recordings.count { !isSet($0.deletedAt) },
        links: input.recordingLinks.count { !isSet($0.deletedAt) },
        scans: scans.count,
        scanTunes: Set(scans.map { TextKey($0.tuneID) }).count
    )
}

// MARK: - Equivalence

private func median(_ sorted: [Int]) -> Double {
    let middle = sorted.count / 2
    return sorted.count % 2 == 1
        ? Double(sorted[middle]) : Double(sorted[middle - 1] + sorted[middle]) / 2
}

/// The tune with the most recordings that have a length, and its median length.
private func mostRecordedTune(
    current: [StatsEntry], recordings: [StatsInput.Recording]
) -> (tuneID: String, medianMs: Double)? {
    var lengths: [TextKey: [Int]] = [:]
    for recording in recordings {
        let length = trimmedLength(recording)
        if let tuneID = recording.tuneID, isSet(tuneID), length > 0 {
            lengths[TextKey(tuneID), default: []].append(length)
        }
    }
    let ranked = current.filter { lengths[TextKey($0.tune.id)] != nil }.sorted { a, b in
        let countA = lengths[TextKey(a.tune.id)]!.count
        let countB = lengths[TextKey(b.tune.id)]!.count
        if countA != countB { return countA > countB }
        let byTitle = compareText(a.tune.title, b.tune.title)
        return byTitle != 0 ? byTitle < 0 : precedes(a.tune.id, b.tune.id)
    }
    guard let top = ranked.first else { return nil }
    return (top.tune.id, median(lengths[TextKey(top.tune.id)]!.sorted()))
}

/// The comparison under a recorded total, one per day: the date picks among the entries the total
/// fits. `current` is today's non-archived catalog, which names the `tune` entry's tune.
func equivalence(
    totalMs: Int, today: String, current: [StatsEntry], recordings: [StatsInput.Recording]
) -> Stats.Equivalence? {
    guard totalMs >= minEquivalenceMs else { return nil }
    let tune = mostRecordedTune(current: current, recordings: recordings)
    let candidates = equivalences.filter {
        totalMs >= $0.minMs && totalMs <= $0.maxMs && ($0.id != .tune || tune != nil)
    }
    guard !candidates.isEmpty, let todayDay = PlainDate(today)?.daysSinceEpoch else { return nil }
    let pick = candidates[floorMod(todayDay, candidates.count)]
    let unitMs = pick.id == .tune ? tune!.medianMs : Double(pick.unitMs!)
    let n = max(1, Int((Double(totalMs) / unitMs).rounded()))
    return Stats.Equivalence(id: pick.id, n: n, tuneID: pick.id == .tune ? tune!.tuneID : nil)
}

// MARK: - Activity levels

/// Four steps by quartile of the musician's own weighted days: `q(p)` is the nearest-rank value,
/// `v[ceil(p * n) - 1]` of the ascending weights above 0. Returns the level of a weight; a weight
/// of 0 is level 0, and a caller lifts an active day with no weight to level 1.
func quartileLevels(_ weights: [Int]) -> (Int) -> Int {
    let sorted = weights.filter { $0 > 0 }.sorted()
    func q(_ p: Double) -> Int { sorted[Int((p * Double(sorted.count)).rounded(.up)) - 1] }
    return { weight in
        guard weight > 0 else { return 0 }
        return weight <= q(0.25) ? 1 : weight <= q(0.5) ? 2 : weight <= q(0.75) ? 3 : 4
    }
}

// MARK: - On this day

/// The position of the earliest row, so a duplicate ID never marks two rows first.
private func earliest<Row>(
    _ rows: [Row], id: (Row) -> String, instant: (Row) -> String
) -> Int? {
    func milliseconds(_ row: Row) -> Int64 { Timestamp(iso: instant(row))?.milliseconds ?? .max }
    return rows.indices.min { a, b in
        let (msA, msB) = (milliseconds(rows[a]), milliseconds(rows[b]))
        return msA != msB ? msA < msB : precedes(id(rows[a]), id(rows[b]))
    }
}

/// The anniversaries of today, from every catalog entry, archived ones included, and live recordings.
func onThisDay(
    _ input: StatsInput, zone: TimeZone, entries: [StatsEntry], recordings: [StatsInput.Recording]
) -> [Stats.OnThisDay] {
    guard let today = PlainDate(input.today) else { return [] }
    func yearsAgo(_ date: String) -> Int? {
        guard let anchor = PlainDate(date) else { return nil }
        let sameDay =
            (anchor.month == today.month && anchor.day == today.day)
            || (anchor.month == 2 && anchor.day == 29 && today.month == 2 && today.day == 28
                && !isLeapYear(today.year))
        return sameDay && anchor.year < today.year ? today.year - anchor.year : nil
    }
    let firstTune = earliest(entries.map(\.userTune), id: \.id, instant: \.createdAt)
    let firstRecording = earliest(recordings, id: \.id, instant: \.recordedAt)
    var lines: [Stats.OnThisDay] = []
    func add(_ kind: Stats.OnThisDayKind, _ id: String, _ date: String?) {
        if let date, let years = yearsAgo(date) { lines.append(Stats.OnThisDay(kind: kind, id: id, years: years)) }
    }
    for (index, entry) in entries.enumerated() {
        add(
            index == firstTune ? .firstTune : .tuneAdded,
            entry.tune.id,
            localDate(entry.userTune.createdAt, in: zone)
        )
        if let learnedOn = present(entry.userTune.learnedOn) { add(.learned, entry.tune.id, learnedOn) }
    }
    for (index, recording) in recordings.enumerated() {
        add(
            index == firstRecording ? .firstRecording : .recording,
            recording.id,
            localDate(recording.recordedAt, in: zone)
        )
    }
    func isFirst(_ line: Stats.OnThisDay) -> Int { line.kind == .firstTune || line.kind == .firstRecording ? 0 : 1 }
    // Swift's sort is stable, as the web's is, so lines that tie keep the order they were added in.
    return Array(
        lines.sorted { a, b in
            if isFirst(a) != isFirst(b) { return isFirst(a) < isFirst(b) }
            if a.years != b.years { return a.years > b.years }
            return precedes(a.id, b.id)
        }
        .prefix(maxOnThisDay))
}
