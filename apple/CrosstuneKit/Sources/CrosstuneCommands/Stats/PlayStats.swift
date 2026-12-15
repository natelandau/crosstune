import CrosstuneStore
import CrosstuneVocabulary
import Foundation

// A port of the web's play stats. Both clients must return the same `PlayStats` for every case in
// fixtures/stats-play, and the same play Highlights for every case in fixtures/stats-period, so
// each rule and tie-break here mirrors the web module.

private let maxTileRows = 6
private let maxMostPlayedByPlays = 5
private let fullSpeedPercent = 100
private let listContext = Vocabulary.PlayContext.list.rawValue
// A tune needs this many plays from lists before its skips make a row.
private let minListPlaysForSkippedRow = 3
private let centsPerSemitone = 100.0
private let pitchClassCount = 12
// The spelling of a pitch class that no counted tune's key names.
private let fixedPitchClassSpellings = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
private let minOnRepeatPlays = 3
private let minSpeedGainRise = 10
private let minMostLoopedMs = 600_000

// MARK: - Prepared rows

/// A row with its start read in the musician's zone.
struct DatedRow<Row: Sendable>: Sendable {
    let row: Row
    /// The local date, `YYYY-MM-DD`.
    let date: String
    let startMs: Int64
}

/// Reads each row's start in `calendar`'s zone, in time order, rows that start together by ID.
/// A row whose start does not parse, or that a wrong clock dated after `today`, counts nowhere.
func datedRows<Row: Sendable>(
    _ rows: [Row], id: (Row) -> String, startedAt: (Row) -> String, calendar: Calendar, today: String
) -> [DatedRow<Row>] {
    rows.compactMap { row -> DatedRow<Row>? in
        guard let started = Timestamp(iso: startedAt(row)), let date = localPlainDate(started, in: calendar),
            !precedes(today, date.text)
        else { return nil }
        return DatedRow(row: row, date: date.text, startMs: started.milliseconds)
    }
    .sorted { a, b in a.startMs != b.startMs ? a.startMs < b.startMs : precedes(id(a.row), id(b.row)) }
}

/// The play events and practice sessions that started in one period, each in time order.
struct PeriodPlays {
    let events: [DatedRow<StatsInput.PlayEvent>]
    let sessions: [DatedRow<StatsInput.PracticeSession>]
}

/// The plays dated in `range`.
func periodPlays(_ prepared: PreparedStatsInput, range: DateRange) -> PeriodPlays {
    PeriodPlays(
        events: prepared.playEvents.filter { range.contains($0.date) },
        sessions: prepared.sessions.filter { range.contains($0.date) })
}

/// The tune's key when it is a counted tune: a live tune with a live user-tune, archived or not.
private func countedTune(_ prepared: PreparedStatsInput, _ tuneID: String?) -> TextKey? {
    guard let tuneID = present(tuneID), prepared.titles[TextKey(tuneID)] != nil else { return nil }
    return TextKey(tuneID)
}

/// Rows by count, then `name` in UTF-16 code unit order.
private func byCountThenName<Row>(_ rows: [Row], count: (Row) -> Int, name: (Row) -> String) -> [Row] {
    rows.sorted { a, b in count(a) != count(b) ? count(a) > count(b) : precedes(name(a), name(b)) }
}

// MARK: - Play stats

/// How the musician used the player in one period: Most played by plays and the tiles of How you
/// play. Build `prepared` once per read of the rows with ``prepareStatsInput(_:)``.
public func computePlayStats(_ prepared: PreparedStatsInput, period: Period) -> PlayStats {
    let range = periodRange(period, overview: prepared.overview, today: prepared.input.today)
    let plays = periodPlays(prepared, range: range)
    return PlayStats(
        mostPlayedByPlays: mostPlayedByPlays(prepared, plays: plays),
        speed: speedStats(prepared, plays: plays),
        loops: loopStats(prepared, plays: plays),
        keys: keyStats(prepared, plays: plays),
        isolate: isolateStats(prepared, plays: plays),
        links: linkStats(plays),
        skipped: skippedStats(prepared, plays: plays))
}

// MARK: - Most played by plays

/// A play is an unskipped play event of any kind, or a practice session.
private func mostPlayedByPlays(_ prepared: PreparedStatsInput, plays: PeriodPlays) -> [PlayStats.TunePlays] {
    var playsByTune: [TextKey: Int] = [:]
    let tuneIDs = plays.events.filter { !$0.row.skipped }.map(\.row.tuneID) + plays.sessions.map(\.row.tuneID)
    for tuneID in tuneIDs {
        if let tune = countedTune(prepared, tuneID) { playsByTune[tune, default: 0] += 1 }
    }
    return rankedByTune(playsByTune, titles: prepared.titles)
        .prefix(maxMostPlayedByPlays)
        .map { PlayStats.TunePlays(tuneID: $0.key.text, plays: $0.value) }
}

// MARK: - Speed

/// Each counted tune with a session below full speed, by rise from its first slowed speed to its
/// latest speed.
private func speedStats(_ prepared: PreparedStatsInput, plays: PeriodPlays) -> PlayStats.Speed? {
    // A link play and a skipped play have no speed; a timed recording play runs at full speed.
    var speeds: [(startMs: Int64, id: String, tune: TextKey, percent: Int)] = []
    for event in plays.events where event.row.timed && !event.row.skipped && isSet(event.row.recordingID) {
        if let tune = countedTune(prepared, event.row.tuneID) {
            speeds.append((event.startMs, event.row.id, tune, fullSpeedPercent))
        }
    }
    for session in plays.sessions {
        if let tune = countedTune(prepared, session.row.tuneID) {
            speeds.append((session.startMs, session.row.id, tune, session.row.speedPercent))
        }
    }
    var firstSlowed: [TextKey: Int] = [:]
    var latest: [TextKey: Int] = [:]
    let inTimeOrder = speeds.sorted { a, b in a.startMs != b.startMs ? a.startMs < b.startMs : precedes(a.id, b.id) }
    for speed in inTimeOrder {
        if speed.percent < fullSpeedPercent && firstSlowed[speed.tune] == nil {
            firstSlowed[speed.tune] = speed.percent
        }
        latest[speed.tune] = min(speed.percent, fullSpeedPercent)
    }
    guard !firstSlowed.isEmpty else { return nil }
    let rows = firstSlowed.map { tune, first in
        PlayStats.SpeedRow(tuneID: tune.text, firstPercent: first, latestPercent: latest[tune]!)
    }
    .sorted { a, b in
        let (riseA, riseB) = (a.latestPercent - a.firstPercent, b.latestPercent - b.firstPercent)
        if riseA != riseB { return riseA > riseB }
        let byTitle = compareText(prepared.titles[TextKey(a.tuneID)]!, prepared.titles[TextKey(b.tuneID)]!)
        return byTitle != 0 ? byTitle < 0 : precedes(a.tuneID, b.tuneID)
    }
    return PlayStats.Speed(
        reachedFull: rows.count { $0.latestPercent == fullSpeedPercent },
        belowFull: rows.count,
        rows: Array(rows.prefix(maxTileRows)))
}

// MARK: - Lookups

/// A Keys row: a pitch class, or the fold of a key the parser reads no pitch class from.
enum KeyGroup: Hashable, Sendable {
    case pitchClass(Int)
    case fold(TextKey)

    /// A key with no pitch class never moves.
    func shifted(by semitones: Int) -> KeyGroup {
        guard case .pitchClass(let pitchClass) = self else { return self }
        return .pitchClass(floorMod(pitchClass + semitones, pitchClassCount))
    }
}

/// What the play stats look up for every period, built once per read of the rows.
struct PlayLookups: Sendable {
    /// Every loop that is not deleted and whose recording is not deleted, by loop ID.
    let countedLoops: [TextKey: StatsInput.RecordingLoop]
    /// The counted tune of each recording that has one, by recording ID.
    let countedTuneByRecording: [TextKey: String]
    /// The key group of each counted tune whose key is not blank.
    let keyGroupByTune: [TextKey: KeyGroup]
    /// The spelling every pitch class and every fold group shows: the most common trimmed key
    /// among the counted tunes in the group, played or not, else a pitch class's fixed spelling.
    let keySpellings: [KeyGroup: String]
}

/// Builds the lookups from the counted tunes in `entries`. A recording stats leave out, such as
/// an imported file, does not stop its loops from counting.
func playLookups(_ input: StatsInput, entries: [StatsEntry]) -> PlayLookups {
    var tunes: [TextKey: StatsInput.Tune] = [:]
    for entry in entries where tunes[TextKey(entry.tune.id)] == nil { tunes[TextKey(entry.tune.id)] = entry.tune }

    let deletedRecordings = Set(input.recordings.filter { isSet($0.deletedAt) }.map { TextKey($0.id) })
    var loops: [TextKey: StatsInput.RecordingLoop] = [:]
    for loop in input.recordingLoops
    where !isSet(loop.deletedAt) && !deletedRecordings.contains(TextKey(loop.recordingID))
        && loops[TextKey(loop.id)] == nil
    {
        loops[TextKey(loop.id)] = loop
    }

    var tuneByRecording: [TextKey: String] = [:]
    for recording in input.recordings where tuneByRecording[TextKey(recording.id)] == nil {
        if let tuneID = present(recording.tuneID), tunes[TextKey(tuneID)] != nil {
            tuneByRecording[TextKey(recording.id)] = tuneID
        }
    }

    var keyGroupByTune: [TextKey: KeyGroup] = [:]
    var spellingCounts: [KeyGroup: [TextKey: Int]] = [:]
    for (tune, row) in tunes {
        guard let spelling = heldSpelling(row.key) else { continue }
        let group = keyPitchClass(spelling).map(KeyGroup.pitchClass) ?? .fold(TextKey(foldText(spelling)))
        keyGroupByTune[tune] = group
        spellingCounts[group, default: [:]][TextKey(spelling), default: 0] += 1
    }
    // The spelling counted most, ties to the first in UTF-16 code unit order.
    var keySpellings = spellingCounts.compactMapValues { counts in
        mostCommonText(counts.map { (text: $0.key.text, count: $0.value) })
    }
    for (pitchClass, spelling) in fixedPitchClassSpellings.enumerated()
    where keySpellings[.pitchClass(pitchClass)] == nil {
        keySpellings[.pitchClass(pitchClass)] = spelling
    }

    return PlayLookups(
        countedLoops: loops, countedTuneByRecording: tuneByRecording, keyGroupByTune: keyGroupByTune,
        keySpellings: keySpellings)
}

// MARK: - Loops

/// Each counted loop the period's sessions held, with the whole time of every session that held
/// it, top first.
private func loopStats(_ prepared: PreparedStatsInput, plays: PeriodPlays) -> PlayStats.Loops? {
    let lookups = prepared.playLookups
    var msByLoop: [TextKey: Int] = [:]
    var totalMs = 0
    for session in plays.sessions {
        var held: Set<TextKey> = []
        for loopID in session.row.loopIDs where lookups.countedLoops[TextKey(loopID)] != nil {
            held.insert(TextKey(loopID))
        }
        guard !held.isEmpty else { continue }
        totalMs += session.row.durationMs
        for loop in held { msByLoop[loop, default: 0] += session.row.durationMs }
    }
    let rows = msByLoop.compactMap { loopID, ms -> PlayStats.LoopRow? in
        guard let loop = lookups.countedLoops[loopID] else { return nil }
        return PlayStats.LoopRow(
            loopID: loop.id, tuneID: lookups.countedTuneByRecording[TextKey(loop.recordingID)], label: loop.label,
            startMs: loop.startMs, endMs: loop.endMs, ms: ms)
    }
    guard !rows.isEmpty else { return nil }
    return PlayStats.Loops(
        totalMs: totalMs, loopCount: rows.count,
        rows: Array(byCountThenName(rows, count: \.ms, name: \.loopID).prefix(maxTileRows)))
}

// MARK: - Keys

/// The time played in each key, after each session's pitch shift.
private func keyStats(_ prepared: PreparedStatsInput, plays: PeriodPlays) -> PlayStats.Keys? {
    let lookups = prepared.playLookups
    var totals: [KeyGroup: (ms: Int, shiftedMs: Int)] = [:]
    func add(tuneID: String?, ms: Int, semitones: Int) {
        guard let tune = countedTune(prepared, tuneID), let key = lookups.keyGroupByTune[tune] else { return }
        let group = key.shifted(by: semitones)
        totals[group, default: (0, 0)].ms += ms
        // A key with no pitch class never moves, and a shift of whole octaves lands in the same key,
        // so neither is shifted time.
        if group != key, case .pitchClass = group { totals[group, default: (0, 0)].shiftedMs += ms }
    }
    for event in plays.events where event.row.timed && !event.row.skipped && isSet(event.row.recordingID) {
        add(tuneID: event.row.tuneID, ms: event.row.listenedMs, semitones: 0)
    }
    for session in plays.sessions {
        // Half a semitone rounds away from zero: +150 cents is +2 and -50 is -1.
        let semitones = Int((Double(session.row.pitchCents) / centsPerSemitone).rounded())
        add(tuneID: session.row.tuneID, ms: session.row.durationMs, semitones: semitones)
    }
    guard !totals.isEmpty else { return nil }
    let rows = totals.map { group, total in
        PlayStats.KeyRow(key: lookups.keySpellings[group]!, ms: total.ms, shiftedMs: total.shiftedMs)
    }
    return PlayStats.Keys(
        keyCount: rows.count,
        shiftedOnly: rows.count { $0.shiftedMs > 0 && $0.shiftedMs == $0.ms },
        rows: Array(byCountThenName(rows, count: \.ms, name: \.key).prefix(maxTileRows)))
}

// MARK: - Isolate

private func isolateStats(_ prepared: PreparedStatsInput, plays: PeriodPlays) -> PlayStats.Isolate? {
    // A pulled row may carry an effect from a newer server, which no Isolate stat can name.
    let isolated = plays.sessions.map(\.row).filter { session in
        session.isolate.flatMap(Vocabulary.IsolateEffect.init(rawValue:)) != nil
    }
    guard !isolated.isEmpty else { return nil }
    var sessionsByTune: [TextKey: Int] = [:]
    for session in isolated {
        if let tune = countedTune(prepared, session.tuneID) { sessionsByTune[tune, default: 0] += 1 }
    }
    return PlayStats.Isolate(
        sessions: isolated.count,
        solo: isolated.count { $0.isolate == Vocabulary.IsolateEffect.solo.rawValue },
        mute: isolated.count { $0.isolate == Vocabulary.IsolateEffect.mute.rawValue },
        rows: rankedByTune(sessionsByTune, titles: prepared.titles).prefix(maxTileRows).map {
            PlayStats.TuneSessions(tuneID: $0.key.text, sessions: $0.value)
        })
}

// MARK: - Links

private func linkStats(_ plays: PeriodPlays) -> PlayStats.Links? {
    let linkPlays = plays.events.map(\.row).filter { !$0.skipped && isSet($0.linkID) }
    guard !linkPlays.isEmpty else { return nil }
    var playsByService: [TextKey: Int] = [:]
    for play in linkPlays {
        if let service = present(play.service) { playsByService[TextKey(service), default: 0] += 1 }
    }
    let rows = playsByService.map { PlayStats.ServicePlays(service: $0.key.text, plays: $0.value) }
    return PlayStats.Links(
        plays: linkPlays.count,
        openedExternally: linkPlays.count { $0.openedExternally },
        rows: Array(byCountThenName(rows, count: \.plays, name: \.service).prefix(maxTileRows)))
}

// MARK: - Skipped

/// The plays skipped in lists, and the tunes skipped among enough plays from lists to tell.
private func skippedStats(_ prepared: PreparedStatsInput, plays: PeriodPlays) -> PlayStats.Skipped? {
    let listPlays = plays.events.map(\.row).filter { $0.context == listContext }
    let skipped = listPlays.count { $0.skipped }
    guard skipped > 0 else { return nil }
    var countsByTune: [TextKey: (skipped: Int, plays: Int)] = [:]
    for play in listPlays {
        guard let tune = countedTune(prepared, play.tuneID) else { continue }
        countsByTune[tune, default: (0, 0)].plays += 1
        if play.skipped { countsByTune[tune]!.skipped += 1 }
    }
    let qualifying = countsByTune.filter { $0.value.plays >= minListPlaysForSkippedRow && $0.value.skipped > 0 }
    let ranked = rankedByTune(qualifying.mapValues(\.skipped), titles: prepared.titles)
    return PlayStats.Skipped(
        skipped: skipped,
        rows: ranked.prefix(maxTileRows).map { tune, skips in
            PlayStats.SkippedRow(tuneID: tune.text, skipped: skips, plays: qualifying[tune]!.plays)
        })
}

// MARK: - Highlights

/// What a run of plays repeats: one recording or one link.
private enum PlayedItem: Hashable {
    case recording(TextKey)
    case link(TextKey)

    init?(_ event: StatsInput.PlayEvent) {
        if let recordingID = present(event.recordingID) {
            self = .recording(TextKey(recordingID))
        } else if let linkID = present(event.linkID) {
            self = .link(TextKey(linkID))
        } else {
            return nil
        }
    }
}

/// A run of three or more back-to-back plays of one item whose first play names a counted tune.
struct RepeatRun: Sendable {
    let tune: TextKey
    /// The local date of the run's first play, `YYYY-MM-DD`.
    let date: String
    let plays: Int
}

/// Every run in `events`, in time order. A run is an unskipped play followed by unskipped repeats
/// of the same item; any other play event, or a skipped play, ends it. Build it once per read of
/// the rows from every play event, in a period or not, since any play between two plays ends a
/// run.
func repeatRuns(_ events: [DatedRow<StatsInput.PlayEvent>], titles: [TextKey: String]) -> [RepeatRun] {
    struct Run {
        let first: DatedRow<StatsInput.PlayEvent>
        let item: PlayedItem?
        var plays: Int
    }
    var runs: [RepeatRun] = []
    var current: Run?
    func close() {
        guard let run = current, run.plays >= minOnRepeatPlays, let tuneID = present(run.first.row.tuneID),
            titles[TextKey(tuneID)] != nil
        else { return }
        runs.append(RepeatRun(tune: TextKey(tuneID), date: run.first.date, plays: run.plays))
    }
    for event in events {
        let item = PlayedItem(event.row)
        if event.row.skipped {
            close()
            current = nil
        } else if event.row.repeated, let run = current, let item, run.item == item {
            current!.plays += 1
        } else {
            close()
            current = Run(first: event, item: item, plays: 1)
        }
    }
    close()
    return runs
}

/// The longest run that started in `range`, ties to the run that started first.
func onRepeat(_ prepared: PreparedStatsInput, range: DateRange) -> Highlight? {
    var best: RepeatRun?
    for run in prepared.repeatRuns where range.contains(run.date) && run.plays > (best?.plays ?? 0) {
        best = run
    }
    return best.map { .onRepeat(tuneID: $0.tune.text, plays: $0.plays) }
}

/// The period's top Speed row, when its speed rose enough to stand out.
func speedGain(_ row: PlayStats.SpeedRow?) -> Highlight? {
    guard let row, row.latestPercent - row.firstPercent >= minSpeedGainRise else { return nil }
    return .speedGain(tuneID: row.tuneID, fromPercent: row.firstPercent, toPercent: row.latestPercent)
}

/// The period's top Loops row, when it held enough time to stand out.
func mostLooped(_ row: PlayStats.LoopRow?) -> Highlight? {
    guard let row, row.ms >= minMostLoopedMs else { return nil }
    return .mostLooped(row)
}
