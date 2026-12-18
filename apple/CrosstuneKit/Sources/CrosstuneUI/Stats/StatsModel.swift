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
    /// The rows the stats were computed from, for the lines that look up a row.
    public var input: StatsInput
    /// The rows read once in the musician's zone, which every period computes from.
    public var prepared: PreparedStatsInput
    /// The years and boundaries every period shares.
    public var overview: StatsOverview { prepared.overview }
    /// The current year's stats, computed with the rest so the page opens without computing it.
    public var openingPeriod: PeriodStats
    /// The current year's play stats, computed with `openingPeriod`.
    public var openingPlay: PlayStats
    /// The How you play tiles of `openingPlay`, built with it off the main actor.
    private(set) var openingTiles: [PlayTile] = []
    /// The local date the stats were computed for, `YYYY-MM-DD`.
    public var today: String
    /// Every tune's title, deleted ones included, for the lines that name a tune.
    public var tuneTitles: [String: String]
    /// What a recording line calls a recording: its tune's title, else its label, else nil.
    public var recordingTitles: [String: String?]
    /// Names the read the stats were computed from, so a cache of what was computed from it knows
    /// when the rows changed. Left out of equality.
    let readID: UUID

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

    /// The key chip of each tune in `tuneIDs`, read in one pass over the catalog, for the lists
    /// that show a key beside a tune.
    nonisolated func keyTexts(of tuneIDs: [String]) -> [String: KeyModeText] {
        let listed = Set(tuneIDs)
        var keys: [String: KeyModeText] = [:]
        for tune in input.tunes where listed.contains(tune.id) {
            keys[tune.id] = KeyModeText(key: tune.key, modes: tune.modes)
        }
        return keys
    }

    /// Computes the stats of `read`: the catalog's, and the current year's, so the page opens
    /// without computing it. Slow over a long history, so it runs off the main actor.
    nonisolated init(_ read: StatsRead) {
        let prepared = prepareStatsInput(read.input)
        let opening = Period.year(calendarYear(read.today))
        let openingPlay = computePlayStats(prepared, period: opening)
        self.init(
            stats: computeStats(read.input), input: read.input, prepared: prepared,
            openingPeriod: computePeriodStats(prepared, period: opening, play: openingPlay),
            openingPlay: openingPlay, today: read.today,
            tuneTitles: read.tuneTitles, recordingTitles: read.recordingTitles, readID: read.readID)
    }

    private nonisolated init(
        stats: Stats, input: StatsInput, prepared: PreparedStatsInput, openingPeriod: PeriodStats,
        openingPlay: PlayStats, today: String, tuneTitles: [String: String], recordingTitles: [String: String?],
        readID: UUID
    ) {
        self.stats = stats
        self.input = input
        self.prepared = prepared
        self.openingPeriod = openingPeriod
        self.openingPlay = openingPlay
        self.today = today
        self.tuneTitles = tuneTitles
        self.recordingTitles = recordingTitles
        self.readID = readID
        openingTiles = PlayTile.tiles(openingPlay, view: self)
    }

    /// Reads every row stats needs and computes them.
    nonisolated static func fetch(
        _ db: Database, settingsRow: String, today: String, timeZone: TimeZone
    ) throws -> StatsView {
        StatsView(try StatsRead.fetch(db, settingsRow: settingsRow, today: today, timeZone: timeZone))
    }
}

/// The rows stats read, with the names the lines need, before anything is computed from them.
struct StatsRead: Equatable, Sendable {
    var input: StatsInput
    /// The local date the rows were read for, `YYYY-MM-DD`.
    var today: String
    var tuneTitles: [String: String]
    var recordingTitles: [String: String?]
    /// Names this read. Left out of equality: a read whose rows match the last one keeps what was
    /// computed from the last one.
    let readID = UUID()

    static func == (lhs: StatsRead, rhs: StatsRead) -> Bool {
        lhs.today == rhs.today && lhs.input == rhs.input && lhs.tuneTitles == rhs.tuneTitles
            && lhs.recordingTitles == rhs.recordingTitles
    }

    /// Reads every row stats needs.
    nonisolated static func fetch(
        _ db: Database, settingsRow: String, today: String, timeZone: TimeZone
    ) throws -> StatsRead {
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
        let loops = try StatsRows.Loop.fetchAll(db)
        let views = try StatsRows.View.fetchAll(db)
        let changes = try StatsRows.Change.fetchAll(db)
        let played = Set(settings?.instruments ?? [])
        let input = StatsInput(
            today: today, timeZone: timeZone.identifier,
            instruments: Vocabulary.instruments.filter(played.contains),
            tunes: tunes.map {
                StatsInput.Tune(
                    id: $0.id, title: $0.title, key: $0.key, modes: $0.modes, tuneType: $0.tuneType, genre: $0.genre,
                    timeSignature: $0.timeSignature, composerNames: $0.composerNames, tunings: .object($0.tunings),
                    deletedAt: $0.deletedAt?.iso)
            },
            userTunes: userTunes.map {
                StatsInput.UserTune(
                    id: $0.id, tuneID: $0.tuneID, status: $0.status, learnedFromNames: $0.learnedFromNames,
                    learnedOn: $0.learnedOn, archivedAt: $0.archivedAt?.iso, createdAt: $0.createdAt.iso,
                    deletedAt: $0.deletedAt?.iso)
            },
            // A recording's stats date is when it was added, the one date every recording has.
            recordings: recordings.map {
                StatsInput.Recording(
                    id: $0.id, tuneID: $0.tuneID, recordedAt: $0.addedAt.iso,
                    durationMs: $0.durationMs.map(Int.init),
                    trimStartMs: Int($0.trimStartMs), trimEndMs: $0.trimEndMs.map(Int.init),
                    deletedAt: $0.deletedAt?.iso, playerNames: $0.playerNames, placeID: $0.placeID,
                    placeName: $0.placeName, placeLat: $0.placeLat, placeLon: $0.placeLon)
            },
            recordingLinks: links.map { StatsInput.Row(id: $0.id, deletedAt: $0.deletedAt?.iso) },
            lists: lists.map { StatsInput.Row(id: $0.id, deletedAt: $0.deletedAt?.iso) },
            scans: scans.map { StatsInput.Scan(id: $0.id, tuneID: $0.tuneID, deletedAt: $0.deletedAt?.iso) },
            scanViews: views.map { StatsInput.ScanView(id: $0.id, startedAt: $0.startedAt.iso) },
            playEvents: plays.map {
                StatsInput.PlayEvent(
                    id: $0.id, startedAt: $0.startedAt.iso, listenedMs: Int($0.listenedMs), tuneID: $0.tuneID,
                    recordingID: $0.recordingID, linkID: $0.linkID, timed: $0.timed, service: $0.service,
                    openedExternally: $0.openedExternally, skipped: $0.skipped, repeated: $0.repeated,
                    context: $0.context)
            },
            practiceSessions: sessions.map {
                StatsInput.PracticeSession(
                    id: $0.id, startedAt: $0.startedAt.iso, durationMs: Int($0.durationMs), tuneID: $0.tuneID,
                    recordingID: $0.recordingID, loopIDs: $0.loopIDs, speedPercent: $0.speedPercent,
                    pitchCents: $0.pitchCents, isolate: $0.isolate)
            },
            statusChanges: changes.map {
                StatsInput.StatusChange(
                    id: $0.id, userTuneID: $0.userTuneID, fromStatus: $0.fromStatus, toStatus: $0.toStatus,
                    changedAt: $0.changedAt.iso)
            },
            places: places.map {
                StatsInput.Place(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon, deletedAt: $0.deletedAt?.iso)
            },
            recordingLoops: loops.map {
                StatsInput.RecordingLoop(
                    id: $0.id, recordingID: $0.recordingID, label: $0.label, startMs: Int($0.startMs),
                    endMs: Int($0.endMs), deletedAt: $0.deletedAt?.iso)
            })
        let tuneTitles = Dictionary(tunes.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let recordingTitles = Dictionary(
            recordings.map { recording in
                (recording.id, recording.tuneID.flatMap { tuneTitles[$0] } ?? recording.label)
            },
            uniquingKeysWith: { first, _ in first })
        return StatsRead(input: input, today: today, tuneTitles: tuneTitles, recordingTitles: recordingTitles)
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
        var composerNames: [String]
        var tunings: JSONObject
        var deletedAt: Timestamp?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id, title, key, modes, genre, tunings
            case composerNames = "composer_names"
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
        var learnedFromNames: [String]
        var learnedOn: String?
        var archivedAt: Timestamp?
        var createdAt: Timestamp
        var deletedAt: Timestamp?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id, status
            case tuneID = "tune_id"
            case learnedFromNames = "learned_from_names"
            case learnedOn = "learned_on"
            case archivedAt = "archived_at"
            case createdAt = "created_at"
            case deletedAt = "deleted_at"
        }
    }

    struct Recording: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = SyncTable.recordings.rawValue
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }
        /// Only recordings made in Crosstune: an uploaded file or an imported track is not the
        /// user's playing, so it counts in no stat.
        static func fetchAll(_ db: Database) throws -> [Self] {
            try all().filter(Column("source") == StatsSummary.madeInCrosstune).order(Column.rowID).fetchAll(db)
        }

        var id: String
        var tuneID: String?
        var label: String?
        var addedAt: Timestamp
        var durationMs: Int64?
        var trimStartMs: Int64
        var trimEndMs: Int64?
        var deletedAt: Timestamp?
        var playerNames: [String]
        var placeID: String?
        var placeName: String?
        var placeLat: Double?
        var placeLon: Double?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id, label
            case tuneID = "tune_id"
            case playerNames = "player_names"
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
        var timed: Bool
        var service: String?
        var openedExternally: Bool
        var skipped: Bool
        var repeated: Bool
        var context: String

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id, timed, service, skipped, repeated, context
            case startedAt = "started_at"
            case listenedMs = "listened_ms"
            case tuneID = "tune_id"
            case recordingID = "recording_id"
            case linkID = "link_id"
            case openedExternally = "opened_externally"
        }
    }

    struct Session: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = PracticeSession.databaseTableName
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }

        var id: String
        var startedAt: Timestamp
        var durationMs: Int64
        var tuneID: String?
        var recordingID: String
        var loopIDs: [String]
        var speedPercent: Int
        var pitchCents: Int
        var isolate: String?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id, isolate
            case startedAt = "started_at"
            case durationMs = "duration_ms"
            case tuneID = "tune_id"
            case recordingID = "recording_id"
            case loopIDs = "loop_ids"
            case speedPercent = "speed_percent"
            case pitchCents = "pitch_cents"
        }
    }

    struct Loop: Decodable, FetchableRecord, TableRecord {
        static let databaseTableName = SyncTable.recordingLoops.rawValue
        static var databaseSelection: [any SQLSelectable] { CodingKeys.allCases }
        static func fetchAll(_ db: Database) throws -> [Self] { try all().order(Column.rowID).fetchAll(db) }

        var id: String
        var recordingID: String
        var label: String?
        var startMs: Int64
        var endMs: Int64
        var deletedAt: Timestamp?

        enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
            case id, label
            case recordingID = "recording_id"
            case startMs = "start_ms"
            case endMs = "end_ms"
            case deletedAt = "deleted_at"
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

    /// The measure's value in a span: nil for time playing before tracking started, and in the
    /// span a year compares with, nil before the measure's first year.
    func value(_ values: some StatsMeasureValues) -> Int? {
        switch self {
        case .tunesAdded: values.tunesAdded.measureValue
        case .tunesLearned: values.tunesLearned.measureValue
        case .recordings: values.recordings.measureValue
        case .timePlaying: values.timePlayingMs
        }
    }
}

/// A span's value of each measure, so one lookup reads a measure from a period's values and from
/// the values it compares with.
protocol StatsMeasureValues {
    associatedtype Count: StatsMeasureCount
    var tunesAdded: Count { get }
    var tunesLearned: Count { get }
    var recordings: Count { get }
    var timePlayingMs: Int? { get }
}

/// A count a span always holds, or one it may lack.
protocol StatsMeasureCount {
    var measureValue: Int? { get }
}

extension Int: StatsMeasureCount {
    var measureValue: Int? { self }
}

extension Optional: StatsMeasureCount where Wrapped == Int {
    var measureValue: Int? { self }
}

extension PeriodStats.MeasureValues: StatsMeasureValues {}
extension PeriodStats.PreviousValues: StatsMeasureValues {}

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
    private let live: LiveQuery<StatsRead?>
    @ObservationIgnored private var pulled = false
    /// Whether the history pull is landing pages. Each page changes the rows, so the stats
    /// computed from them wait for the pull to end rather than computing once per page.
    private var isPullingEvents = false
    @ObservationIgnored private var readTask: Task<Void, Never>?
    @ObservationIgnored private var periodTask: Task<Void, Never>?
    /// The year shown, kept while All time is on so leaving it returns there.
    private var shownYear: Int
    private var showsAllTime = false
    /// The measure last chosen, which `measure` shows while the page offers it.
    private var chosenMeasure: StatsMeasure = .tunesAdded
    /// The ranking Most played shows. Not saved: each period shown opens on Plays.
    private(set) var mostPlayedMeasure: MostPlayedMeasure = .plays
    /// One entry per period shown since the rows last changed, so stepping back to a year does
    /// not compute it again.
    @ObservationIgnored private var periodCache = PeriodCache()

    /// The stats of the rows on the device. Nil until the rows have been read and computed.
    public private(set) var view: StatsView?
    /// The shown period's stats. Nil until the rows have been read. While a period computes it
    /// keeps the last one shown, so the page never empties between periods.
    public private(set) var periodStats: PeriodStats?
    /// Names `periodStats`, so a view built from them can tell new stats from the ones it last
    /// drew without comparing them.
    private(set) var periodStatsID: PeriodStatsID?
    /// The shown period's play stats, published with `periodStats` so the two always name the
    /// same period.
    public private(set) var playStats: PlayStats?
    /// The How you play tiles of `playStats`, built off the main actor with them.
    private(set) var playTiles: [PlayTile] = []
    /// The day selected in Activity, `YYYY-MM-DD`, or nil.
    public var selectedDate: String?

    /// - Parameters:
    ///   - engine: Pulls the history once the screen appears. Nil where there is no account.
    ///   - now: The moment the screen opened. Its local date stays put while the screen is up,
    ///     even past midnight.
    public init(store: CrosstuneStore, engine: SyncEngine?, now: Date = Date(), timeZone: TimeZone = .current) {
        self.engine = engine
        let settingsRow = settingsID(clerkUserID: store.userID)
        let today = localDate(Timestamp(now), in: timeZone) ?? ""
        shownYear = calendarYear(today)
        live = LiveQuery(store, initial: nil) { db in
            try StatsRead.fetch(db, settingsRow: settingsRow, today: today, timeZone: timeZone)
        }
        let reads = Observations { [weak self] in
            self.map { ReadKey(read: $0.live.value?.readID, isHeld: $0.isPullingEvents && $0.view != nil) }
        }
        readTask = Task { [weak self] in
            for await key in reads {
                guard let key, let self else { return }
                await self.showRead(key)
            }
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
        readTask?.cancel()
        periodTask?.cancel()
    }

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

    /// Shows the `measure` ranking in Most played until the period changes.
    func select(mostPlayed measure: MostPlayedMeasure) {
        mostPlayedMeasure = measure
    }

    private func resetCacheIfStale(_ view: StatsView) {
        if periodCache.read != view.readID {
            let opening = PeriodValues(stats: view.openingPeriod, play: view.openingPlay, tiles: view.openingTiles)
            periodCache = PeriodCache(read: view.readID, entries: [opening.stats.period: opening])
        }
    }

    /// Shows `measure` in Over time. A measure the page does not offer is ignored.
    public func select(measure: StatsMeasure) {
        guard measures.contains(measure) else { return }
        chosenMeasure = measure
    }

    /// The year `delta` steps away through the years with data, or nil past either end or in All
    /// time. The shown year need not have data itself, such as one whose rows were deleted, so the
    /// arrows still lead back to a year that has.
    private func yearAfterStep(_ delta: Int) -> Int? {
        guard !showsAllTime, delta != 0, let years = overview?.years else { return nil }
        if delta > 0 {
            let later = years.filter { $0 > shownYear }
            return later.indices.contains(delta - 1) ? later[delta - 1] : nil
        }
        let earlier = years.filter { $0 < shownYear }
        return earlier.indices.contains(earlier.count + delta) ? earlier[earlier.count + delta] : nil
    }

    /// Publishes the stats computed off the main actor from the latest read, unless a pull holds
    /// them. A result for a read no longer the latest is dropped once the page shows stats, since a
    /// newer key follows it.
    private func showRead(_ key: ReadKey) async {
        guard !key.isHeld, let read = live.value, read.readID == key.read, read.readID != view?.readID else {
            return
        }
        let computed = await Self.computeView(read)
        guard view == nil || computed.readID == live.value?.readID else { return }
        view = computed
    }

    @concurrent private nonisolated static func computeView(_ read: StatsRead) async -> StatsView {
        StatsView(read)
    }

    /// Publishes the stats of `key`'s period, from the cache or computed off the main actor. A
    /// result for rows or a period no longer shown is dropped, since a newer key follows it.
    private func showPeriod(_ key: PeriodKey) async {
        guard let view, view.readID == key.read else { return }
        resetCacheIfStale(view)
        if let cached = periodCache.entries[key.period] {
            show(cached, read: view.readID)
            return
        }
        let computed = await Self.compute(view, period: key.period)
        guard view.readID == self.view?.readID else { return }
        periodCache.entries[key.period] = computed
        if period == key.period { show(computed, read: view.readID) }
    }

    private func show(_ values: PeriodValues, read: UUID) {
        // Reset with the new period's stats, not the period change, so the card on screen never
        // flips to Plays while the new period still computes.
        if let shown = periodStats?.period, shown != values.stats.period { mostPlayedMeasure = .plays }
        periodStats = values.stats
        playStats = values.play
        playTiles = values.tiles
        periodStatsID = PeriodStatsID(read: read, period: values.stats.period)
    }

    @concurrent private nonisolated static func compute(_ view: StatsView, period: Period) async -> PeriodValues {
        let play = computePlayStats(view.prepared, period: period)
        return PeriodValues(
            stats: computePeriodStats(view.prepared, period: period, play: play), play: play,
            tiles: PlayTile.tiles(play, view: view))
    }

    /// Starts the history pull, once per model. The screen keeps drawing from what is stored and
    /// redraws once the pull ends; a failure leaves the screen as it was.
    /// Returns the pull, or nil when there is none to start.
    @discardableResult
    public func appeared() -> Task<Void, Never>? {
        guard !pulled, let engine else { return nil }
        pulled = true
        isPullingEvents = true
        return Task { [weak self] in
            await engine.pullEvents()
            self?.isPullingEvents = false
        }
    }
}

/// The latest read of the rows, and whether a pull holds the stats computed from it.
private struct ReadKey: Equatable, Sendable {
    var read: UUID?
    var isHeld: Bool
}

/// Names one period's stats computed from one read of the rows.
struct PeriodStatsID: Hashable, Sendable {
    let read: UUID
    let period: Period
}

/// The rows read and the period shown, which together decide the period stats on screen.
private struct PeriodKey: Equatable, Sendable {
    var read: UUID?
    var period: Period
}

/// One period's stats and play stats, computed and shown together.
private struct PeriodValues: Sendable {
    let stats: PeriodStats
    let play: PlayStats
    /// The How you play tiles of `play`.
    let tiles: [PlayTile]
}

/// Period stats computed from one read of the rows.
private struct PeriodCache {
    var read: UUID?
    var entries: [Period: PeriodValues] = [:]
}
