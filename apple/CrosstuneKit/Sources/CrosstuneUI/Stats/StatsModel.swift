import CrosstuneCommands
import CrosstuneStore
import CrosstuneSync
import CrosstuneVocabulary
import Foundation
import GRDB
import Observation

/// The stats for the rows on the device, with the names the lines need.
public struct StatsView: Equatable, Sendable {
    public var stats: Stats
    /// The rows the stats were computed from, for computing one period of the page at a time.
    public var input: StatsInput
    /// The years and boundaries every period shares.
    public var overview: StatsOverview
    /// The current year's stats, computed with the rest so the page opens without computing it.
    public var openingPeriod: PeriodStats
    /// The local date the stats were computed for, `YYYY-MM-DD`.
    public var today: String
    /// Every tune's title, deleted ones included, for the lines that name a tune.
    public var tuneTitles: [String: String]
    /// What a recording line calls a recording: its tune's title, else its label, else nil.
    public var recordingTitles: [String: String?]
    /// Names this read, so a cache of what was computed from it knows when the rows changed. Left
    /// out of equality: a read whose rows match the last one keeps the last one's caches.
    let readID = UUID()

    public static func == (lhs: StatsView, rhs: StatsView) -> Bool {
        lhs.today == rhs.today && lhs.input == rhs.input && lhs.stats == rhs.stats
            && lhs.tuneTitles == rhs.tuneTitles && lhs.recordingTitles == rhs.recordingTitles
    }

    /// The title an on-this-day line names, from the tune or the recording it is about.
    public func title(for line: Stats.OnThisDay) -> String? {
        switch line.kind {
        case .firstRecording, .recording: recordingTitles[line.id] ?? nil
        case .firstTune, .tuneAdded, .learned: tuneTitles[line.id]
        }
    }

    /// Reads every row stats needs and computes them.
    nonisolated static func fetch(
        _ db: Database, settingsRow: String, today: String, timeZone: TimeZone
    ) throws -> StatsView {
        let tunes = try StatsRows.Tune.fetchAll(db)
        let userTunes = try StatsRows.UserTune.fetchAll(db)
        let recordings = try StatsRows.Recording.fetchAll(db)
        let links = try StatsRows.Live.fetchAll(db, sql: StatsRows.Live.sql(RecordingLink.databaseTableName))
        let lists = try StatsRows.Live.fetchAll(db, sql: StatsRows.Live.sql(TuneList.databaseTableName))
        let scans = try StatsRows.Scan.fetchAll(db)
        let places = try StatsRows.Place.fetchAll(db)
        let settings = try UserSettings.fetchOne(db, key: settingsRow).flatMap { $0.deletedAt == nil ? $0 : nil }
        // Every period reads the whole history: All time and past years reach back to the oldest row.
        let plays = try StatsRows.Play.fetchAll(db)
        let sessions = try StatsRows.Session.fetchAll(db)
        let views = try StatsRows.View.fetchAll(db)
        let changes = try StatsRows.Change.fetchAll(db)
        let played = Set(settings?.instruments ?? [])
        let input = StatsInput(
            today: today, timeZone: timeZone.identifier,
            instruments: Vocabulary.instruments.filter(played.contains),
            tunes: tunes.map {
                StatsInput.Tune(
                    id: $0.id, title: $0.title, key: $0.key, modes: $0.modes, tuneType: $0.tuneType, genre: $0.genre,
                    timeSignature: $0.timeSignature, composer: $0.composer, tunings: .object($0.tunings),
                    deletedAt: $0.deletedAt?.iso)
            },
            userTunes: userTunes.map {
                StatsInput.UserTune(
                    id: $0.id, tuneID: $0.tuneID, status: $0.status, learnedFrom: $0.learnedFrom,
                    learnedOn: $0.learnedOn, archivedAt: $0.archivedAt?.iso, createdAt: $0.createdAt.iso,
                    deletedAt: $0.deletedAt?.iso)
            },
            // A recording's stats date is when it was added, the one date every recording has.
            recordings: recordings.map {
                StatsInput.Recording(
                    id: $0.id, tuneID: $0.tuneID, recordedAt: $0.addedAt.iso,
                    durationMs: $0.durationMs.map(Int.init),
                    trimStartMs: Int($0.trimStartMs), trimEndMs: $0.trimEndMs.map(Int.init),
                    deletedAt: $0.deletedAt?.iso, players: $0.players, placeID: $0.placeID,
                    placeName: $0.placeName, placeLat: $0.placeLat, placeLon: $0.placeLon)
            },
            recordingLinks: links.map { StatsInput.Row(id: $0.id, deletedAt: $0.deletedAt?.iso) },
            lists: lists.map { StatsInput.Row(id: $0.id, deletedAt: $0.deletedAt?.iso) },
            scans: scans.map { StatsInput.Scan(id: $0.id, tuneID: $0.tuneID, deletedAt: $0.deletedAt?.iso) },
            scanViews: views.map { StatsInput.ScanView(id: $0.id, startedAt: $0.startedAt.iso) },
            playEvents: plays.map {
                StatsInput.PlayEvent(
                    id: $0.id, startedAt: $0.startedAt.iso, listenedMs: Int($0.listenedMs), tuneID: $0.tuneID,
                    recordingID: $0.recordingID, linkID: $0.linkID)
            },
            practiceSessions: sessions.map {
                StatsInput.PracticeSession(
                    id: $0.id, startedAt: $0.startedAt.iso, durationMs: Int($0.durationMs), tuneID: $0.tuneID)
            },
            statusChanges: changes.map {
                StatsInput.StatusChange(
                    id: $0.id, userTuneID: $0.userTuneID, fromStatus: $0.fromStatus, toStatus: $0.toStatus,
                    changedAt: $0.changedAt.iso)
            },
            places: places.map {
                StatsInput.Place(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon, deletedAt: $0.deletedAt?.iso)
            })
        let tuneTitles = Dictionary(tunes.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let recordingTitles = Dictionary(
            recordings.map { recording in
                (recording.id, recording.tuneID.flatMap { tuneTitles[$0] } ?? recording.label)
            },
            uniquingKeysWith: { first, _ in first })
        return StatsView(
            stats: computeStats(input), input: input, overview: computeStatsOverview(input),
            openingPeriod: computePeriodStats(input, period: .year(calendarYear(today))), today: today,
            tuneTitles: tuneTitles, recordingTitles: recordingTitles)
    }
}

/// The columns of each table stats read, so a write to any other column leaves the stats alone.
/// The catalog tables read in row order, as a whole-row read does, for the ties the stats keep in
/// the order rows come.
private enum StatsRows {
    struct Tune: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = SyncTable.tunes.rawValue
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }
        static func fetchAll(_ db: Database) throws -> [Self] { try all().order(Column.rowID).fetchAll(db) }

        var id: String
        var title: String
        var key: String?
        var modes: [String]
        var tuneType: String?
        var genre: String?
        var timeSignature: String?
        var composer: String?
        var tunings: JSONObject
        var deletedAt: Timestamp?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id, title, key, modes, genre, composer, tunings
            case tuneType = "tune_type"
            case timeSignature = "time_signature"
            case deletedAt = "deleted_at"
        }
    }

    struct UserTune: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = SyncTable.userTunes.rawValue
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }
        static func fetchAll(_ db: Database) throws -> [Self] { try all().order(Column.rowID).fetchAll(db) }

        var id: String
        var tuneID: String
        var status: String
        var learnedFrom: String?
        var learnedOn: String?
        var archivedAt: Timestamp?
        var createdAt: Timestamp
        var deletedAt: Timestamp?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id, status
            case tuneID = "tune_id"
            case learnedFrom = "learned_from"
            case learnedOn = "learned_on"
            case archivedAt = "archived_at"
            case createdAt = "created_at"
            case deletedAt = "deleted_at"
        }
    }

    struct Recording: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = SyncTable.recordings.rawValue
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }
        static func fetchAll(_ db: Database) throws -> [Self] { try all().order(Column.rowID).fetchAll(db) }

        var id: String
        var tuneID: String?
        var label: String?
        var addedAt: Timestamp
        var durationMs: Int64?
        var trimStartMs: Int64
        var trimEndMs: Int64?
        var deletedAt: Timestamp?
        var players: String?
        var placeID: String?
        var placeName: String?
        var placeLat: Double?
        var placeLon: Double?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id, label, players
            case tuneID = "tune_id"
            case addedAt = "added_at"
            case durationMs = "duration_ms"
            case trimStartMs = "trim_start_ms"
            case trimEndMs = "trim_end_ms"
            case deletedAt = "deleted_at"
            case placeID = "place_id"
            case placeName = "place_name"
            case placeLat = "place_lat"
            case placeLon = "place_lon"
        }
    }

    struct Place: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = SyncTable.places.rawValue
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }
        static func fetchAll(_ db: Database) throws -> [Self] { try all().order(Column.rowID).fetchAll(db) }

        var id: String
        var name: String
        var lat: Double
        var lon: Double
        var deletedAt: Timestamp?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id, name, lat, lon
            case deletedAt = "deleted_at"
        }
    }

    /// A link or a list, which stats only count.
    struct Live: Decodable, FetchableRecord {
        var id: String
        var deletedAt: Timestamp?

        enum CodingKeys: String, CodingKey {
            case id
            case deletedAt = "deleted_at"
        }

        static func sql(_ table: String) -> String { "SELECT id, deleted_at FROM \(table) ORDER BY rowid" }
    }

    struct Scan: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = ScanRecord.databaseTableName
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }
        static func fetchAll(_ db: Database) throws -> [Self] { try all().order(Column.rowID).fetchAll(db) }

        var id: String
        var tuneID: String
        var deletedAt: Timestamp?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id
            case tuneID = "tune_id"
            case deletedAt = "deleted_at"
        }
    }

    struct Play: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = PlayEvent.databaseTableName
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }

        var id: String
        var startedAt: Timestamp
        var listenedMs: Int64
        var tuneID: String?
        var recordingID: String?
        var linkID: String?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id
            case startedAt = "started_at"
            case listenedMs = "listened_ms"
            case tuneID = "tune_id"
            case recordingID = "recording_id"
            case linkID = "link_id"
        }
    }

    struct Session: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = PracticeSession.databaseTableName
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }

        var id: String
        var startedAt: Timestamp
        var durationMs: Int64
        var tuneID: String?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id
            case startedAt = "started_at"
            case durationMs = "duration_ms"
            case tuneID = "tune_id"
        }
    }

    struct View: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = ScanView.databaseTableName
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }

        var id: String
        var startedAt: Timestamp

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id
            case startedAt = "started_at"
        }
    }

    struct Change: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = StatusChange.databaseTableName
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }

        var id: String
        var userTuneID: String
        var fromStatus: String?
        var toStatus: String
        var changedAt: Timestamp

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id
            case userTuneID = "user_tune_id"
            case fromStatus = "from_status"
            case toStatus = "to_status"
            case changedAt = "changed_at"
        }
    }
}

/// One of the four measures the stat tiles, the summary sentence, and Over time show.
public enum StatsMeasure: CaseIterable, Sendable {
    case tunesAdded, tunesLearned, recordings, timePlaying

    /// The measure's value in a span; nil for time playing before tracking started.
    func value(_ values: PeriodStats.MeasureValues) -> Int? {
        switch self {
        case .tunesAdded: values.tunesAdded
        case .tunesLearned: values.tunesLearned
        case .recordings: values.recordings
        case .timePlaying: values.timePlayingMs
        }
    }

    /// The measure's value in the span a year compares with; nil before the measure's first year.
    func value(_ values: PeriodStats.PreviousValues) -> Int? {
        switch self {
        case .tunesAdded: values.tunesAdded
        case .tunesLearned: values.tunesLearned
        case .recordings: values.recordings
        case .timePlaying: values.timePlayingMs
        }
    }
}

/// The year of a local date, `YYYY-MM-DD`.
nonisolated func calendarYear(_ date: String) -> Int {
    guard let year = Int(date.prefix(4)) else {
        assertionFailure("calendarYear expects a date that starts with a four-digit year")
        return 0
    }
    return year
}

/// The stats screen's state: the stats for the rows on the device, redrawn whenever a table they
/// read changes, and the period and measure the page shows.
@MainActor
@Observable
public final class StatsModel {
    private let engine: SyncEngine?
    private let live: LiveQuery<StatsView?>
    @ObservationIgnored private var pulled = false
    @ObservationIgnored private var periodTask: Task<Void, Never>?
    /// The year shown, kept while All time is on so leaving it returns there.
    private var shownYear: Int
    private var showsAllTime = false
    /// The measure last chosen, which `measure` shows while the page offers it.
    private var chosenMeasure: StatsMeasure = .tunesAdded
    /// One entry per period shown since the rows last changed, so stepping back to a year does
    /// not compute it again.
    @ObservationIgnored private var periodCache = PeriodCache()

    /// The shown period's stats. Nil until the rows have been read. While a period computes it
    /// keeps the last one shown, so the page never empties between periods.
    public private(set) var periodStats: PeriodStats?
    /// The day selected in Activity, `YYYY-MM-DD`, or nil.
    public var selectedDate: String?
    /// Whether each year computed since the rows last changed shows its Activity card, so the
    /// Busiest day highlight in All time knows whether its year has a day to select.
    private var yearsShowingActivity: (read: UUID?, years: [Int: Bool]) = (nil, [:])

    /// - Parameters:
    ///   - engine: Pulls the history once the screen appears. Nil where there is no account.
    ///   - now: The moment the screen opened. Its local date stays put while the screen is up,
    ///     even past midnight.
    public init(store: CrosstuneStore, engine: SyncEngine?, now: Date = Date(), timeZone: TimeZone = .current) {
        self.engine = engine
        let settingsRow = settingsID(clerkUserID: store.userID)
        let today = localDate(Timestamp(now).iso, in: timeZone) ?? ""
        shownYear = calendarYear(today)
        live = LiveQuery(store, initial: nil) { db in
            try StatsView.fetch(db, settingsRow: settingsRow, today: today, timeZone: timeZone)
        }
        let changes = Observations { [weak self] in
            self.map { PeriodKey(read: $0.view?.readID, period: $0.period) }
        }
        periodTask = Task { [weak self] in
            for await key in changes {
                guard let key, let self else { return }
                await self.showPeriod(key)
            }
        }
    }

    isolated deinit {
        periodTask?.cancel()
    }

    /// Nil until the rows have been read.
    public var view: StatsView? { live.value }

    public var stats: Stats? { view?.stats }

    /// The years and boundaries every period shares; nil until the rows have been read.
    public var overview: StatsOverview? { view?.overview }

    /// The period every section follows. The page opens on the current year.
    public var period: Period { showsAllTime ? .allTime : .year(shownYear) }

    /// The measures the page offers: Tunes learned only for a musician who uses learning.
    public var measures: [StatsMeasure] {
        StatsMeasure.allCases.filter { $0 != .tunesLearned || overview?.usesLearning == true }
    }

    /// The measure Over time shows: the one chosen, or Tunes added once the page stops offering it.
    public var measure: StatsMeasure { measures.contains(chosenMeasure) ? chosenMeasure : .tunesAdded }

    /// Whether `stepYear(delta)` would move: false at either end of the years with data and in
    /// All time.
    public func canStepYear(_ delta: Int) -> Bool { yearAfterStep(delta) != nil }

    /// Steps `delta` years through the years with data. Does nothing at either end or in All time.
    public func stepYear(_ delta: Int) {
        guard let year = yearAfterStep(delta) else { return }
        shownYear = year
        selectedDate = nil
    }

    /// Enters All time, or leaves it for the year shown before it.
    public func toggleAllTime() {
        showsAllTime.toggle()
        selectedDate = nil
    }

    /// Selects the Busiest day highlight's day in Activity. All time covers only the last 12
    /// months there, so it first switches to the day's year.
    public func selectBusiestDay(_ date: String) {
        if showsAllTime {
            showsAllTime = false
            shownYear = calendarYear(date)
        }
        selectedDate = date
    }

    /// Whether selecting `date` as the Busiest day lands on a day the page shows: the period it
    /// selects in, the day's year in All time, shows its Activity card. False in All time until
    /// ``prepareBusiestDay(_:)`` has computed that year.
    public func canSelectBusiestDay(_ date: String) -> Bool {
        guard showsAllTime else { return periodStats?.activity.visible == true }
        guard yearsShowingActivity.read == view?.readID else { return false }
        return yearsShowingActivity.years[calendarYear(date)] == true
    }

    /// Computes the year of the Busiest day `date` in All time, so ``canSelectBusiestDay(_:)``
    /// can answer and the switch to it shows at once.
    public func prepareBusiestDay(_ date: String) async {
        guard showsAllTime, let view else { return }
        let period = Period.year(calendarYear(date))
        resetCacheIfStale(view)
        let stats: PeriodStats
        if let cached = periodCache.entries[period] {
            stats = cached
        } else {
            stats = await Self.compute(view.input, period: period)
            guard view.readID == self.view?.readID else { return }
            periodCache.entries[period] = stats
        }
        record(stats, read: view.readID)
    }

    private func record(_ stats: PeriodStats, read: UUID) {
        guard case .year(let year) = stats.period else { return }
        if yearsShowingActivity.read != read { yearsShowingActivity = (read, [:]) }
        if yearsShowingActivity.years[year] != stats.activity.visible {
            yearsShowingActivity.years[year] = stats.activity.visible
        }
    }

    private func resetCacheIfStale(_ view: StatsView) {
        if periodCache.read != view.readID {
            periodCache = PeriodCache(read: view.readID, entries: [view.openingPeriod.period: view.openingPeriod])
        }
    }

    /// Shows `measure` in Over time. A measure the page does not offer is ignored.
    public func select(measure: StatsMeasure) {
        guard measures.contains(measure) else { return }
        chosenMeasure = measure
    }

    private func yearAfterStep(_ delta: Int) -> Int? {
        guard !showsAllTime, let years = overview?.years, let index = years.firstIndex(of: shownYear) else {
            return nil
        }
        return years.indices.contains(index + delta) ? years[index + delta] : nil
    }

    /// Publishes the stats of `key`'s period, from the cache or computed off the main actor. A
    /// result for rows or a period no longer shown is dropped, since a newer key follows it.
    private func showPeriod(_ key: PeriodKey) async {
        guard let view, view.readID == key.read else { return }
        resetCacheIfStale(view)
        if let cached = periodCache.entries[key.period] {
            periodStats = cached
            return
        }
        let computed = await Self.compute(view.input, period: key.period)
        guard view.readID == self.view?.readID else { return }
        periodCache.entries[key.period] = computed
        if period == key.period { periodStats = computed }
    }

    @concurrent private nonisolated static func compute(_ input: StatsInput, period: Period) async -> PeriodStats {
        computePeriodStats(input, period: period)
    }

    /// Starts the history pull, once per model. The screen keeps drawing from what is stored and
    /// redraws as pages land; a failure leaves the screen as it was.
    /// Returns the pull, or nil when there is none to start.
    @discardableResult
    public func appeared() -> Task<Void, Never>? {
        guard !pulled, let engine else { return nil }
        pulled = true
        return Task { await engine.pullEvents() }
    }
}

/// The rows read and the period shown, which together decide the period stats on screen.
private struct PeriodKey: Equatable, Sendable {
    var read: UUID?
    var period: Period
}

/// Period stats computed from one read of the rows.
private struct PeriodCache {
    var read: UUID?
    var entries: [Period: PeriodStats] = [:]
}
