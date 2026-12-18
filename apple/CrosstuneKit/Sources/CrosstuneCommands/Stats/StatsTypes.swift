import CrosstuneStore

// Keys are snake_case so the shared fixtures in fixtures/stats decode as they do on the web. Each
// row type names only the fields stats reads.

extension KeyedDecodingContainer {
    /// A stored name list, with a missing or null one read as no names, as a row written before
    /// name lists holds.
    fileprivate func decodeNames(forKey key: Key) throws -> [String] {
        try decodeIfPresent([String].self, forKey: key) ?? []
    }
}

/// Everything stats reads: the device's local day and zone, and the local rows.
public struct StatsInput: Codable, Equatable, Sendable {
    /// The device's local date, `YYYY-MM-DD`.
    public var today: String
    /// An IANA zone; every instant is read as a local date in it.
    public var timeZone: String
    /// The instruments the musician plays, in the order their tunings show.
    public var instruments: [String]
    public var tunes: [Tune]
    public var userTunes: [UserTune]
    public var recordings: [Recording]
    public var recordingLinks: [Row]
    public var lists: [Row]
    public var scans: [Scan]
    public var scanViews: [ScanView]
    public var playEvents: [PlayEvent]
    public var practiceSessions: [PracticeSession]
    public var statusChanges: [StatusChange]
    public var places: [Place]
    public var recordingLoops: [RecordingLoop]

    enum CodingKeys: String, CodingKey {
        case today, instruments, tunes, recordings, lists, scans, places
        case timeZone = "time_zone"
        case userTunes = "user_tunes"
        case recordingLinks = "recording_links"
        case scanViews = "scan_views"
        case playEvents = "play_events"
        case practiceSessions = "practice_sessions"
        case statusChanges = "status_changes"
        case recordingLoops = "recording_loops"
    }

    public init(
        today: String, timeZone: String, instruments: [String], tunes: [Tune], userTunes: [UserTune],
        recordings: [Recording], recordingLinks: [Row], lists: [Row], scans: [Scan], scanViews: [ScanView],
        playEvents: [PlayEvent], practiceSessions: [PracticeSession], statusChanges: [StatusChange],
        places: [Place] = [], recordingLoops: [RecordingLoop] = []
    ) {
        self.today = today
        self.timeZone = timeZone
        self.instruments = instruments
        self.tunes = tunes
        self.userTunes = userTunes
        self.recordings = recordings
        self.recordingLinks = recordingLinks
        self.lists = lists
        self.scans = scans
        self.scanViews = scanViews
        self.playEvents = playEvents
        self.practiceSessions = practiceSessions
        self.statusChanges = statusChanges
        self.places = places
        self.recordingLoops = recordingLoops
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        today = try container.decode(String.self, forKey: .today)
        timeZone = try container.decode(String.self, forKey: .timeZone)
        instruments = try container.decode([String].self, forKey: .instruments)
        tunes = try container.decode([Tune].self, forKey: .tunes)
        userTunes = try container.decode([UserTune].self, forKey: .userTunes)
        recordings = try container.decode([Recording].self, forKey: .recordings)
        recordingLinks = try container.decode([Row].self, forKey: .recordingLinks)
        lists = try container.decode([Row].self, forKey: .lists)
        scans = try container.decode([Scan].self, forKey: .scans)
        scanViews = try container.decode([ScanView].self, forKey: .scanViews)
        playEvents = try container.decode([PlayEvent].self, forKey: .playEvents)
        practiceSessions = try container.decode([PracticeSession].self, forKey: .practiceSessions)
        statusChanges = try container.decode([StatusChange].self, forKey: .statusChanges)
        places = try container.decode([Place].self, forKey: .places)
        recordingLoops = try container.decodeIfPresent([RecordingLoop].self, forKey: .recordingLoops) ?? []
    }

    public struct Tune: Codable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var key: String?
        /// One per part; the first is the tune's mode.
        public var modes: [String]
        public var tuneType: String?
        public var genre: String?
        public var timeSignature: String?
        public var composerNames: [String]
        public var tunings: JSONValue?
        public var deletedAt: String?

        enum CodingKeys: String, CodingKey {
            case id, title, key, modes, genre, tunings
            case tuneType = "tune_type"
            case timeSignature = "time_signature"
            case composerNames = "composer_names"
            case deletedAt = "deleted_at"
        }

        public init(
            id: String, title: String, key: String?, modes: [String], tuneType: String?, genre: String?,
            timeSignature: String?, composerNames: [String], tunings: JSONValue?, deletedAt: String?
        ) {
            self.id = id
            self.title = title
            self.key = key
            self.modes = modes
            self.tuneType = tuneType
            self.genre = genre
            self.timeSignature = timeSignature
            self.composerNames = composerNames
            self.tunings = tunings
            self.deletedAt = deletedAt
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            title = try container.decode(String.self, forKey: .title)
            key = try container.decodeIfPresent(String.self, forKey: .key)
            modes = try container.decode([String].self, forKey: .modes)
            tuneType = try container.decodeIfPresent(String.self, forKey: .tuneType)
            genre = try container.decodeIfPresent(String.self, forKey: .genre)
            timeSignature = try container.decodeIfPresent(String.self, forKey: .timeSignature)
            composerNames = try container.decodeNames(forKey: .composerNames)
            tunings = try container.decodeIfPresent(JSONValue.self, forKey: .tunings)
            deletedAt = try container.decodeIfPresent(String.self, forKey: .deletedAt)
        }
    }

    public struct UserTune: Codable, Equatable, Sendable {
        public var id: String
        public var tuneID: String
        public var status: String
        public var learnedFromNames: [String]
        /// A plain `YYYY-MM-DD`, not an instant.
        public var learnedOn: String?
        public var archivedAt: String?
        public var createdAt: String
        public var deletedAt: String?

        enum CodingKeys: String, CodingKey {
            case id, status
            case tuneID = "tune_id"
            case learnedFromNames = "learned_from_names"
            case learnedOn = "learned_on"
            case archivedAt = "archived_at"
            case createdAt = "created_at"
            case deletedAt = "deleted_at"
        }

        public init(
            id: String, tuneID: String, status: String, learnedFromNames: [String], learnedOn: String?,
            archivedAt: String?, createdAt: String, deletedAt: String?
        ) {
            self.id = id
            self.tuneID = tuneID
            self.status = status
            self.learnedFromNames = learnedFromNames
            self.learnedOn = learnedOn
            self.archivedAt = archivedAt
            self.createdAt = createdAt
            self.deletedAt = deletedAt
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            tuneID = try container.decode(String.self, forKey: .tuneID)
            status = try container.decode(String.self, forKey: .status)
            learnedFromNames = try container.decodeNames(forKey: .learnedFromNames)
            learnedOn = try container.decodeIfPresent(String.self, forKey: .learnedOn)
            archivedAt = try container.decodeIfPresent(String.self, forKey: .archivedAt)
            createdAt = try container.decode(String.self, forKey: .createdAt)
            deletedAt = try container.decodeIfPresent(String.self, forKey: .deletedAt)
        }
    }

    public struct Recording: Codable, Equatable, Sendable {
        public var id: String
        public var tuneID: String?
        public var recordedAt: String
        public var durationMs: Int?
        public var trimStartMs: Int
        public var trimEndMs: Int?
        public var deletedAt: String?
        /// Who played, as stored.
        public var playerNames: [String]
        public var placeID: String?
        public var placeName: String?
        public var placeLat: Double?
        public var placeLon: Double?

        enum CodingKeys: String, CodingKey {
            case id
            case tuneID = "tune_id"
            case recordedAt = "recorded_at"
            case playerNames = "player_names"
            case durationMs = "duration_ms"
            case trimStartMs = "trim_start_ms"
            case trimEndMs = "trim_end_ms"
            case deletedAt = "deleted_at"
            case placeID = "place_id"
            case placeName = "place_name"
            case placeLat = "place_lat"
            case placeLon = "place_lon"
        }

        public init(
            id: String, tuneID: String?, recordedAt: String, durationMs: Int?, trimStartMs: Int, trimEndMs: Int?,
            deletedAt: String?, playerNames: [String] = [], placeID: String? = nil, placeName: String? = nil,
            placeLat: Double? = nil, placeLon: Double? = nil
        ) {
            self.id = id
            self.tuneID = tuneID
            self.recordedAt = recordedAt
            self.durationMs = durationMs
            self.trimStartMs = trimStartMs
            self.trimEndMs = trimEndMs
            self.deletedAt = deletedAt
            self.playerNames = playerNames
            self.placeID = placeID
            self.placeName = placeName
            self.placeLat = placeLat
            self.placeLon = placeLon
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            tuneID = try container.decodeIfPresent(String.self, forKey: .tuneID)
            recordedAt = try container.decode(String.self, forKey: .recordedAt)
            durationMs = try container.decodeIfPresent(Int.self, forKey: .durationMs)
            trimStartMs = try container.decode(Int.self, forKey: .trimStartMs)
            trimEndMs = try container.decodeIfPresent(Int.self, forKey: .trimEndMs)
            deletedAt = try container.decodeIfPresent(String.self, forKey: .deletedAt)
            playerNames = try container.decodeNames(forKey: .playerNames)
            placeID = try container.decodeIfPresent(String.self, forKey: .placeID)
            placeName = try container.decodeIfPresent(String.self, forKey: .placeName)
            placeLat = try container.decodeIfPresent(Double.self, forKey: .placeLat)
            placeLon = try container.decodeIfPresent(Double.self, forKey: .placeLon)
        }
    }

    /// A list or a recording link, which stats only counts.
    public struct Row: Codable, Equatable, Sendable {
        public var id: String
        public var deletedAt: String?

        enum CodingKeys: String, CodingKey {
            case id
            case deletedAt = "deleted_at"
        }

        public init(id: String, deletedAt: String?) {
            self.id = id
            self.deletedAt = deletedAt
        }
    }

    public struct Scan: Codable, Equatable, Sendable {
        public var id: String
        public var tuneID: String
        public var deletedAt: String?

        enum CodingKeys: String, CodingKey {
            case id
            case tuneID = "tune_id"
            case deletedAt = "deleted_at"
        }

        public init(id: String, tuneID: String, deletedAt: String?) {
            self.id = id
            self.tuneID = tuneID
            self.deletedAt = deletedAt
        }
    }

    public struct ScanView: Codable, Equatable, Sendable {
        public var id: String
        public var startedAt: String

        enum CodingKeys: String, CodingKey {
            case id
            case startedAt = "started_at"
        }

        public init(id: String, startedAt: String) {
            self.id = id
            self.startedAt = startedAt
        }
    }

    // A row written before the player recorded a field reads as that field's default, so the
    // player fields decode absent or null as their defaults.

    public struct PlayEvent: Codable, Equatable, Sendable {
        public var id: String
        public var startedAt: String
        public var listenedMs: Int
        public var tuneID: String?
        public var recordingID: String?
        public var linkID: String?
        /// False for a link the app cannot time.
        public var timed: Bool
        /// A link's service; nil for a recording.
        public var service: String?
        public var openedExternally: Bool
        public var skipped: Bool
        /// The play restarts the item that played just before it.
        public var repeated: Bool
        /// Where the play started: `row`, `list`, `dock`, `recording_screen`, or `tune`.
        public var context: String

        enum CodingKeys: String, CodingKey {
            case id, timed, service, skipped, repeated, context
            case startedAt = "started_at"
            case listenedMs = "listened_ms"
            case tuneID = "tune_id"
            case recordingID = "recording_id"
            case linkID = "link_id"
            case openedExternally = "opened_externally"
        }

        public init(
            id: String, startedAt: String, listenedMs: Int, tuneID: String? = nil, recordingID: String? = nil,
            linkID: String? = nil, timed: Bool = true, service: String? = nil, openedExternally: Bool = false,
            skipped: Bool = false, repeated: Bool = false, context: String = "row"
        ) {
            self.id = id
            self.startedAt = startedAt
            self.listenedMs = listenedMs
            self.tuneID = tuneID
            self.recordingID = recordingID
            self.linkID = linkID
            self.timed = timed
            self.service = service
            self.openedExternally = openedExternally
            self.skipped = skipped
            self.repeated = repeated
            self.context = context
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            startedAt = try container.decode(String.self, forKey: .startedAt)
            listenedMs = try container.decode(Int.self, forKey: .listenedMs)
            tuneID = try container.decodeIfPresent(String.self, forKey: .tuneID)
            recordingID = try container.decodeIfPresent(String.self, forKey: .recordingID)
            linkID = try container.decodeIfPresent(String.self, forKey: .linkID)
            timed = try container.decodeIfPresent(Bool.self, forKey: .timed) ?? true
            service = try container.decodeIfPresent(String.self, forKey: .service)
            openedExternally = try container.decodeIfPresent(Bool.self, forKey: .openedExternally) ?? false
            skipped = try container.decodeIfPresent(Bool.self, forKey: .skipped) ?? false
            repeated = try container.decodeIfPresent(Bool.self, forKey: .repeated) ?? false
            context = try container.decodeIfPresent(String.self, forKey: .context) ?? "row"
        }
    }

    public struct PracticeSession: Codable, Equatable, Sendable {
        public var id: String
        public var startedAt: String
        public var durationMs: Int
        public var tuneID: String?
        public var recordingID: String?
        public var loopIDs: [String]
        public var speedPercent: Int
        public var pitchCents: Int
        /// `solo` or `mute` when Isolate was on.
        public var isolate: String?

        enum CodingKeys: String, CodingKey {
            case id, isolate
            case startedAt = "started_at"
            case durationMs = "duration_ms"
            case tuneID = "tune_id"
            case recordingID = "recording_id"
            case loopIDs = "loop_ids"
            case speedPercent = "speed_percent"
            case pitchCents = "pitch_cents"
        }

        public init(
            id: String, startedAt: String, durationMs: Int, tuneID: String? = nil, recordingID: String? = nil,
            loopIDs: [String] = [], speedPercent: Int = 100, pitchCents: Int = 0, isolate: String? = nil
        ) {
            self.id = id
            self.startedAt = startedAt
            self.durationMs = durationMs
            self.tuneID = tuneID
            self.recordingID = recordingID
            self.loopIDs = loopIDs
            self.speedPercent = speedPercent
            self.pitchCents = pitchCents
            self.isolate = isolate
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            startedAt = try container.decode(String.self, forKey: .startedAt)
            durationMs = try container.decode(Int.self, forKey: .durationMs)
            tuneID = try container.decodeIfPresent(String.self, forKey: .tuneID)
            recordingID = try container.decodeIfPresent(String.self, forKey: .recordingID)
            loopIDs = try container.decodeIfPresent([String].self, forKey: .loopIDs) ?? []
            speedPercent = try container.decodeIfPresent(Int.self, forKey: .speedPercent) ?? 100
            pitchCents = try container.decodeIfPresent(Int.self, forKey: .pitchCents) ?? 0
            isolate = try container.decodeIfPresent(String.self, forKey: .isolate)
        }
    }

    /// A saved stretch of a recording that the player repeats.
    public struct RecordingLoop: Codable, Equatable, Sendable {
        public var id: String
        public var recordingID: String
        public var label: String?
        public var startMs: Int
        public var endMs: Int
        public var deletedAt: String?

        enum CodingKeys: String, CodingKey {
            case id, label
            case recordingID = "recording_id"
            case startMs = "start_ms"
            case endMs = "end_ms"
            case deletedAt = "deleted_at"
        }

        public init(id: String, recordingID: String, label: String?, startMs: Int, endMs: Int, deletedAt: String?) {
            self.id = id
            self.recordingID = recordingID
            self.label = label
            self.startMs = startMs
            self.endMs = endMs
            self.deletedAt = deletedAt
        }
    }

    public struct StatusChange: Codable, Equatable, Sendable {
        public var id: String
        public var userTuneID: String?
        public var fromStatus: String?
        public var toStatus: String?
        public var changedAt: String

        enum CodingKeys: String, CodingKey {
            case id
            case userTuneID = "user_tune_id"
            case fromStatus = "from_status"
            case toStatus = "to_status"
            case changedAt = "changed_at"
        }

        public init(
            id: String, userTuneID: String? = nil, fromStatus: String?, toStatus: String? = nil, changedAt: String
        ) {
            self.id = id
            self.userTuneID = userTuneID
            self.fromStatus = fromStatus
            self.toStatus = toStatus
            self.changedAt = changedAt
        }
    }

    /// A saved place a recording can name.
    public struct Place: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var lat: Double?
        public var lon: Double?
        public var deletedAt: String?

        enum CodingKeys: String, CodingKey {
            case id, name, lat, lon
            case deletedAt = "deleted_at"
        }

        public init(id: String, name: String, lat: Double?, lon: Double?, deletedAt: String?) {
            self.id = id
            self.name = name
            self.lat = lat
            self.lon = lon
            self.deletedAt = deletedAt
        }
    }
}

/// The stats that read the same in every period.
public struct Stats: Codable, Equatable, Sendable {
    public var counts: Counts
    public var breakdowns: Breakdowns

    public init(counts: Counts, breakdowns: Breakdowns) {
        self.counts = counts
        self.breakdowns = breakdowns
    }

    public struct Counts: Codable, Equatable, Sendable {
        public var known: Int
        public var learning: Int
        public var wantToLearn: Int
        public var tunes: Int
        public var archived: Int
        public var lists: Int
        public var recordings: Int
        public var links: Int
        /// Live scans on live, non-archived tunes.
        public var scans: Int
        /// The distinct tunes holding the counted scans.
        public var scanTunes: Int
        /// The trimmed length of every live recording.
        public var recordedMs: Int

        enum CodingKeys: String, CodingKey {
            case known, learning, tunes, archived, lists, recordings, links, scans
            case wantToLearn = "want_to_learn"
            case scanTunes = "scan_tunes"
            case recordedMs = "recorded_ms"
        }

        public init(
            known: Int, learning: Int, wantToLearn: Int, tunes: Int, archived: Int, lists: Int, recordings: Int,
            links: Int, scans: Int, scanTunes: Int, recordedMs: Int
        ) {
            self.known = known
            self.learning = learning
            self.wantToLearn = wantToLearn
            self.tunes = tunes
            self.archived = archived
            self.lists = lists
            self.recordings = recordings
            self.links = links
            self.scans = scans
            self.scanTunes = scanTunes
            self.recordedMs = recordedMs
        }
    }

    public enum EquivalenceID: String, Codable, Sendable, CaseIterable {
        case tune
        case lpSide = "lp_side"
        case bostonDublin = "boston_dublin"
        case workWeek = "work_week"
        case crossCountry = "cross_country"
    }

    public struct Equivalence: Codable, Equatable, Sendable {
        public var id: EquivalenceID
        public var n: Int
        /// The tune of a `tune` equivalence.
        public var tuneID: String?

        enum CodingKeys: String, CodingKey {
            case id, n
            case tuneID = "tune_id"
        }

        public init(id: EquivalenceID, n: Int, tuneID: String? = nil) {
            self.id = id
            self.n = n
            self.tuneID = tuneID
        }
    }

    public enum OnThisDayKind: String, Codable, Sendable {
        case firstTune = "first_tune"
        case firstRecording = "first_recording"
        case tuneAdded = "tune_added"
        case recording
        case learned
    }

    public struct OnThisDay: Codable, Equatable, Sendable {
        public var kind: OnThisDayKind
        /// A tune ID for a tune line, a recording ID for a recording line.
        public var id: String
        public var years: Int

        public init(kind: OnThisDayKind, id: String, years: Int) {
            self.kind = kind
            self.id = id
            self.years = years
        }
    }

    public struct Value: Codable, Equatable, Sendable {
        public var value: String
        public var count: Int

        public init(value: String, count: Int) {
            self.value = value
            self.count = count
        }
    }

    public struct KeyRow: Codable, Equatable, Sendable {
        public var key: String
        public var count: Int
        public var modes: [Value]

        public init(key: String, count: Int, modes: [Value]) {
            self.key = key
            self.count = count
            self.modes = modes
        }
    }

    public struct TuningRow: Codable, Equatable, Sendable {
        public var instrument: String
        public var values: [Value]

        public init(instrument: String, values: [Value]) {
            self.instrument = instrument
            self.values = values
        }
    }

    public struct Breakdowns: Codable, Equatable, Sendable {
        public var key: [KeyRow]
        public var tuneType: [Value]
        public var genre: [Value]
        public var timeSignature: [Value]
        public var composer: [Value]
        public var learnedFrom: [Value]
        public var tunings: [TuningRow]

        enum CodingKeys: String, CodingKey {
            case key, genre, composer, tunings
            case tuneType = "tune_type"
            case timeSignature = "time_signature"
            case learnedFrom = "learned_from"
        }

        public init(
            key: [KeyRow], tuneType: [Value], genre: [Value], timeSignature: [Value], composer: [Value],
            learnedFrom: [Value], tunings: [TuningRow]
        ) {
            self.key = key
            self.tuneType = tuneType
            self.genre = genre
            self.timeSignature = timeSignature
            self.composer = composer
            self.learnedFrom = learnedFrom
            self.tunings = tunings
        }
    }

    public enum RarityAttribute: String, Codable, Sendable, CaseIterable {
        // Declared in the order rarities are picked.
        case keyMode = "key_mode"
        case timeSignature = "time_signature"
        case tuning
        case tuneType = "tune_type"
        case genre
    }

    public struct Rarity: Codable, Equatable, Sendable {
        public var attribute: RarityAttribute
        public var value: String
        /// The instrument of a `tuning` rarity.
        public var instrument: String?
        public var tuneID: String

        enum CodingKeys: String, CodingKey {
            case attribute, value, instrument
            case tuneID = "tune_id"
        }

        public init(attribute: RarityAttribute, value: String, instrument: String? = nil, tuneID: String) {
            self.attribute = attribute
            self.value = value
            self.instrument = instrument
            self.tuneID = tuneID
        }
    }
}

// MARK: - Periods

/// The span the stats page shows: one calendar year, or everything.
public enum Period: Codable, Equatable, Hashable, Sendable {
    case year(Int)
    case allTime

    private enum CodingKeys: String, CodingKey {
        case kind, year
    }

    private enum Kind: String, Codable {
        case year
        case allTime = "all_time"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .year: self = .year(try container.decode(Int.self, forKey: .year))
        case .allTime: self = .allTime
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .year(let year):
            try container.encode(Kind.year, forKey: .kind)
            try container.encode(year, forKey: .year)
        case .allTime:
            try container.encode(Kind.allTime, forKey: .kind)
        }
    }
}

/// The years and boundaries every period of the stats page shares.
public struct StatsOverview: Codable, Equatable, Sendable {
    /// Every year with data, oldest first; always holds the current year.
    public var years: [Int]
    /// The `YYYY-MM` of the oldest item, or nil with no data.
    public var firstMonth: String?
    /// The local date of the oldest play event or practice session.
    public var trackingStart: String?
    public var usesLearning: Bool

    enum CodingKeys: String, CodingKey {
        case years
        case firstMonth = "first_month"
        case trackingStart = "tracking_start"
        case usesLearning = "uses_learning"
    }

    public init(years: [Int], firstMonth: String?, trackingStart: String?, usesLearning: Bool) {
        self.years = years
        self.firstMonth = firstMonth
        self.trackingStart = trackingStart
        self.usesLearning = usesLearning
    }
}

/// One card of the Highlights row.
public enum Highlight: Codable, Equatable, Sendable {
    /// `recordings` and `tunesAdded` are counted as `ActivityDay` counts them, since the day can fall
    /// outside the activity range. `selectable` is whether the day's year shows Activity, so
    /// selecting the day lands on a day shown.
    case busiestDay(date: String, playingMs: Int, recordings: Int, tunesAdded: Int, selectable: Bool)
    /// The longest run of back-to-back plays of one recording or link.
    case onRepeat(tuneID: String, plays: Int)
    /// The tune whose speed rose the most, from its first slowed play to its latest play.
    case speedGain(tuneID: String, fromPercent: Int, toPercent: Int)
    case mostLooped(PlayStats.LoopRow)
    case longestRecording(recordingID: String, lengthMs: Int)
    case mostRecorded(tuneID: String, count: Int)
    case recorded(totalMs: Int, equivalence: Stats.Equivalence?)
    case rarity(Stats.Rarity)
    case onThisDay(Stats.OnThisDay)

    private enum CodingKeys: String, CodingKey {
        case kind, date, count, equivalence, rarity, line, recordings, selectable, plays
        case playingMs = "playing_ms"
        case tunesAdded = "tunes_added"
        case recordingID = "recording_id"
        case lengthMs = "length_ms"
        case tuneID = "tune_id"
        case totalMs = "total_ms"
        case fromPercent = "from_percent"
        case toPercent = "to_percent"
    }

    private enum Kind: String, Codable {
        case busiestDay = "busiest_day"
        case onRepeat = "on_repeat"
        case speedGain = "speed_gain"
        case mostLooped = "most_looped"
        case longestRecording = "longest_recording"
        case mostRecorded = "most_recorded"
        case recorded
        case rarity
        case onThisDay = "on_this_day"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .busiestDay:
            self = .busiestDay(
                date: try container.decode(String.self, forKey: .date),
                playingMs: try container.decode(Int.self, forKey: .playingMs),
                recordings: try container.decode(Int.self, forKey: .recordings),
                tunesAdded: try container.decode(Int.self, forKey: .tunesAdded),
                selectable: try container.decode(Bool.self, forKey: .selectable))
        case .onRepeat:
            self = .onRepeat(
                tuneID: try container.decode(String.self, forKey: .tuneID),
                plays: try container.decode(Int.self, forKey: .plays))
        case .speedGain:
            self = .speedGain(
                tuneID: try container.decode(String.self, forKey: .tuneID),
                fromPercent: try container.decode(Int.self, forKey: .fromPercent),
                toPercent: try container.decode(Int.self, forKey: .toPercent))
        case .mostLooped:
            // The loop's fields sit beside `kind`.
            self = .mostLooped(try PlayStats.LoopRow(from: decoder))
        case .longestRecording:
            self = .longestRecording(
                recordingID: try container.decode(String.self, forKey: .recordingID),
                lengthMs: try container.decode(Int.self, forKey: .lengthMs))
        case .mostRecorded:
            self = .mostRecorded(
                tuneID: try container.decode(String.self, forKey: .tuneID),
                count: try container.decode(Int.self, forKey: .count))
        case .recorded:
            self = .recorded(
                totalMs: try container.decode(Int.self, forKey: .totalMs),
                equivalence: try container.decodeIfPresent(Stats.Equivalence.self, forKey: .equivalence))
        case .rarity:
            self = .rarity(try container.decode(Stats.Rarity.self, forKey: .rarity))
        case .onThisDay:
            self = .onThisDay(try container.decode(Stats.OnThisDay.self, forKey: .line))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .busiestDay(let date, let playingMs, let recordings, let tunesAdded, let selectable):
            try container.encode(Kind.busiestDay, forKey: .kind)
            try container.encode(date, forKey: .date)
            try container.encode(playingMs, forKey: .playingMs)
            try container.encode(recordings, forKey: .recordings)
            try container.encode(tunesAdded, forKey: .tunesAdded)
            try container.encode(selectable, forKey: .selectable)
        case .onRepeat(let tuneID, let plays):
            try container.encode(Kind.onRepeat, forKey: .kind)
            try container.encode(tuneID, forKey: .tuneID)
            try container.encode(plays, forKey: .plays)
        case .speedGain(let tuneID, let fromPercent, let toPercent):
            try container.encode(Kind.speedGain, forKey: .kind)
            try container.encode(tuneID, forKey: .tuneID)
            try container.encode(fromPercent, forKey: .fromPercent)
            try container.encode(toPercent, forKey: .toPercent)
        case .mostLooped(let loop):
            try container.encode(Kind.mostLooped, forKey: .kind)
            try loop.encode(to: encoder)
        case .longestRecording(let recordingID, let lengthMs):
            try container.encode(Kind.longestRecording, forKey: .kind)
            try container.encode(recordingID, forKey: .recordingID)
            try container.encode(lengthMs, forKey: .lengthMs)
        case .mostRecorded(let tuneID, let count):
            try container.encode(Kind.mostRecorded, forKey: .kind)
            try container.encode(tuneID, forKey: .tuneID)
            try container.encode(count, forKey: .count)
        case .recorded(let totalMs, let equivalence):
            try container.encode(Kind.recorded, forKey: .kind)
            try container.encode(totalMs, forKey: .totalMs)
            try container.encode(equivalence, forKey: .equivalence)
        case .rarity(let rarity):
            try container.encode(Kind.rarity, forKey: .kind)
            try container.encode(rarity, forKey: .rarity)
        case .onThisDay(let line):
            try container.encode(Kind.onThisDay, forKey: .kind)
            try container.encode(line, forKey: .line)
        }
    }
}

/// Everything the stats page shows for one period.
public struct PeriodStats: Codable, Equatable, Sendable {
    public var period: Period
    public var totals: MeasureValues
    /// Nil in All time.
    public var previous: PreviousValues?
    public var series: [SeriesPoint]
    public var previousSeries: [SeriesPoint]
    /// A year's days, or in All time the last 12 months.
    public var activity: Activity
    /// 7 rows, Monday first, of 24 local hours, in ms. Nil under 7 active days in the period, when
    /// the period ends before tracking started, or when every cell is 0.
    public var hours: [[Int]]?
    /// Nil when `hours` is nil.
    public var busiestTime: BusiestTime?
    /// The top five tunes by time playing, empty before tracking started.
    public var mostPlayed: [TunePlayingTime]
    /// The top five names on the period's recordings.
    public var players: [PlayerCount]
    /// Every place of the period's recordings that has coordinates.
    public var places: [Place]
    /// At most six, in a fixed order of kinds.
    public var highlights: [Highlight]

    enum CodingKeys: String, CodingKey {
        case period, totals, previous, series, activity, hours, players, places
        case highlights
        case previousSeries = "previous_series"
        case busiestTime = "busiest_time"
        case mostPlayed = "most_played"
    }

    public init(
        period: Period, totals: MeasureValues, previous: PreviousValues?, series: [SeriesPoint],
        previousSeries: [SeriesPoint], activity: Activity, hours: [[Int]]?, busiestTime: BusiestTime?,
        mostPlayed: [TunePlayingTime], players: [PlayerCount], places: [Place], highlights: [Highlight]
    ) {
        self.period = period
        self.totals = totals
        self.previous = previous
        self.series = series
        self.previousSeries = previousSeries
        self.activity = activity
        self.hours = hours
        self.busiestTime = busiestTime
        self.mostPlayed = mostPlayed
        self.players = players
        self.places = places
        self.highlights = highlights
    }
}

extension PeriodStats {
    /// The four measures of a span.
    public struct MeasureValues: Codable, Equatable, Sendable {
        public var tunesAdded: Int
        public var tunesLearned: Int
        public var recordings: Int
        /// Nil when the span ends before the oldest play event or practice session.
        public var timePlayingMs: Int?

        enum CodingKeys: String, CodingKey {
            case recordings
            case tunesAdded = "tunes_added"
            case tunesLearned = "tunes_learned"
            case timePlayingMs = "time_playing_ms"
        }

        public init(tunesAdded: Int, tunesLearned: Int, recordings: Int, timePlayingMs: Int?) {
            self.tunesAdded = tunesAdded
            self.tunesLearned = tunesLearned
            self.recordings = recordings
            self.timePlayingMs = timePlayingMs
        }
    }

    /// The measures of the span a year compares with; a value is nil when that span comes before
    /// the measure's first year.
    public struct PreviousValues: Codable, Equatable, Sendable {
        public var tunesAdded: Int?
        public var tunesLearned: Int?
        public var recordings: Int?
        public var timePlayingMs: Int?

        enum CodingKeys: String, CodingKey {
            case recordings
            case tunesAdded = "tunes_added"
            case tunesLearned = "tunes_learned"
            case timePlayingMs = "time_playing_ms"
        }

        public init(tunesAdded: Int?, tunesLearned: Int?, recordings: Int?, timePlayingMs: Int?) {
            self.tunesAdded = tunesAdded
            self.tunesLearned = tunesLearned
            self.recordings = recordings
            self.timePlayingMs = timePlayingMs
        }
    }

    public struct SeriesPoint: Codable, Equatable, Sendable {
        /// `YYYY-MM` for a month, `YYYY` for a year.
        public var label: String
        public var values: MeasureValues

        public init(label: String, values: MeasureValues) {
            self.label = label
            self.values = values
        }
    }

    public struct ActivityDay: Codable, Equatable, Sendable {
        /// `YYYY-MM-DD`.
        public var date: String
        /// Play events of a recording, plus sessions, by the date they started.
        public var playingMs: Int
        public var recordings: Int
        public var tunesAdded: Int
        /// Changes from one status to another; the status a tune was created with is not one.
        public var statusChanges: Int
        public var scanViews: Int
        /// `playingMs` plus the trimmed length of the recordings made that day.
        public var weightMs: Int
        /// 1 through 4 by quartile of weight.
        public var level: Int

        enum CodingKeys: String, CodingKey {
            case date, recordings, level
            case playingMs = "playing_ms"
            case tunesAdded = "tunes_added"
            case statusChanges = "status_changes"
            case scanViews = "scan_views"
            case weightMs = "weight_ms"
        }

        public init(
            date: String, playingMs: Int, recordings: Int, tunesAdded: Int, statusChanges: Int, scanViews: Int,
            weightMs: Int, level: Int
        ) {
            self.date = date
            self.playingMs = playingMs
            self.recordings = recordings
            self.tunesAdded = tunesAdded
            self.statusChanges = statusChanges
            self.scanViews = scanViews
            self.weightMs = weightMs
            self.level = level
        }
    }

    public struct Activity: Codable, Equatable, Sendable {
        /// At least 7 active days in the range.
        public var visible: Bool
        public var start: String
        public var end: String
        public var activeDays: Int
        /// Only the active days, oldest first; the page fills in the empty days from start to end.
        public var days: [ActivityDay]

        enum CodingKeys: String, CodingKey {
            case visible, start, end, days
            case activeDays = "active_days"
        }

        public init(visible: Bool, start: String, end: String, activeDays: Int, days: [ActivityDay]) {
            self.visible = visible
            self.start = start
            self.end = end
            self.activeDays = activeDays
            self.days = days
        }
    }

    public enum PartOfDay: String, Codable, Sendable, CaseIterable {
        // Declared in tie order: an earlier part wins a tie.
        case morning, afternoon, evening, night
    }

    public struct BusiestTime: Codable, Equatable, Sendable {
        /// 0 for Monday through 6 for Sunday.
        public var weekday: Int
        public var part: PartOfDay

        public init(weekday: Int, part: PartOfDay) {
            self.weekday = weekday
            self.part = part
        }
    }

    public struct TunePlayingTime: Codable, Equatable, Sendable {
        public var tuneID: String
        public var ms: Int

        enum CodingKeys: String, CodingKey {
            case ms
            case tuneID = "tune_id"
        }

        public init(tuneID: String, ms: Int) {
            self.tuneID = tuneID
            self.ms = ms
        }
    }

    /// A name read from recordings' players, and how many recordings name it.
    public struct PlayerCount: Codable, Equatable, Sendable {
        public var name: String
        public var count: Int

        public init(name: String, count: Int) {
            self.name = name
            self.count = count
        }
    }

    /// The recordings made at one place, pinned at the mean of their coordinates.
    public struct Place: Codable, Equatable, Sendable {
        /// `id:<place_id>`, `name:<folded name>`, or `at:<lat>,<lon>` in thousandths of a degree.
        public var key: String
        /// Nil for a place known only by its coordinates.
        public var name: String?
        public var lat: Double
        public var lon: Double
        public var count: Int

        public init(key: String, name: String?, lat: Double, lon: Double, count: Int) {
            self.key = key
            self.name = name
            self.lat = lat
            self.lon = lon
            self.count = count
        }
    }
}

/// How the musician uses the player in one period. A tile's value is nil when the period holds
/// nothing for it, so a tool the musician never used shows nothing.
public struct PlayStats: Codable, Equatable, Sendable {
    /// The top five tunes by plays.
    public var mostPlayedByPlays: [TunePlays]
    public var speed: Speed?
    public var loops: Loops?
    public var keys: Keys?
    public var isolate: Isolate?
    public var links: Links?
    public var skipped: Skipped?

    enum CodingKeys: String, CodingKey {
        case speed, loops, keys, isolate, links, skipped
        case mostPlayedByPlays = "most_played_by_plays"
    }

    public init(
        mostPlayedByPlays: [TunePlays], speed: Speed?, loops: Loops?, keys: Keys?, isolate: Isolate?, links: Links?,
        skipped: Skipped?
    ) {
        self.mostPlayedByPlays = mostPlayedByPlays
        self.speed = speed
        self.loops = loops
        self.keys = keys
        self.isolate = isolate
        self.links = links
        self.skipped = skipped
    }
}

extension PlayStats {
    public struct TunePlays: Codable, Equatable, Sendable {
        public var tuneID: String
        public var plays: Int

        enum CodingKeys: String, CodingKey {
            case plays
            case tuneID = "tune_id"
        }

        public init(tuneID: String, plays: Int) {
            self.tuneID = tuneID
            self.plays = plays
        }
    }

    /// A tune slowed down in the period: its first slowed speed and its latest speed.
    public struct SpeedRow: Codable, Equatable, Sendable {
        public var tuneID: String
        public var firstPercent: Int
        /// Capped at 100.
        public var latestPercent: Int

        enum CodingKeys: String, CodingKey {
            case tuneID = "tune_id"
            case firstPercent = "first_percent"
            case latestPercent = "latest_percent"
        }

        public init(tuneID: String, firstPercent: Int, latestPercent: Int) {
            self.tuneID = tuneID
            self.firstPercent = firstPercent
            self.latestPercent = latestPercent
        }
    }

    public struct Speed: Codable, Equatable, Sendable {
        /// The tunes whose latest speed is 100%.
        public var reachedFull: Int
        /// Every tune slowed down in the period.
        public var belowFull: Int
        /// By rise, largest first.
        public var rows: [SpeedRow]

        enum CodingKeys: String, CodingKey {
            case rows
            case reachedFull = "reached_full"
            case belowFull = "below_full"
        }

        public init(reachedFull: Int, belowFull: Int, rows: [SpeedRow]) {
            self.reachedFull = reachedFull
            self.belowFull = belowFull
            self.rows = rows
        }
    }

    /// A loop and the time of the sessions that held it.
    public struct LoopRow: Codable, Equatable, Sendable {
        public var loopID: String
        /// Nil when the loop's recording has no counted tune.
        public var tuneID: String?
        public var label: String?
        public var startMs: Int
        public var endMs: Int
        public var ms: Int

        enum CodingKeys: String, CodingKey {
            case label, ms
            case loopID = "loop_id"
            case tuneID = "tune_id"
            case startMs = "start_ms"
            case endMs = "end_ms"
        }

        public init(loopID: String, tuneID: String?, label: String?, startMs: Int, endMs: Int, ms: Int) {
            self.loopID = loopID
            self.tuneID = tuneID
            self.label = label
            self.startMs = startMs
            self.endMs = endMs
            self.ms = ms
        }
    }

    public struct Loops: Codable, Equatable, Sendable {
        /// The time of the sessions that held a loop, each session once.
        public var totalMs: Int
        public var loopCount: Int
        public var rows: [LoopRow]

        enum CodingKeys: String, CodingKey {
            case rows
            case totalMs = "total_ms"
            case loopCount = "loop_count"
        }

        public init(totalMs: Int, loopCount: Int, rows: [LoopRow]) {
            self.totalMs = totalMs
            self.loopCount = loopCount
            self.rows = rows
        }
    }

    /// The time played in one key, after any pitch shift.
    public struct KeyRow: Codable, Equatable, Sendable {
        public var key: String
        public var ms: Int
        /// The part of `ms` that a pitch shift moved into this key.
        public var shiftedMs: Int

        enum CodingKeys: String, CodingKey {
            case key, ms
            case shiftedMs = "shifted_ms"
        }

        public init(key: String, ms: Int, shiftedMs: Int) {
            self.key = key
            self.ms = ms
            self.shiftedMs = shiftedMs
        }
    }

    public struct Keys: Codable, Equatable, Sendable {
        /// Every key played, before the rows are cut to six.
        public var keyCount: Int
        /// The keys played only by shifting the pitch.
        public var shiftedOnly: Int
        public var rows: [KeyRow]

        enum CodingKeys: String, CodingKey {
            case rows
            case keyCount = "key_count"
            case shiftedOnly = "shifted_only"
        }

        public init(keyCount: Int, shiftedOnly: Int, rows: [KeyRow]) {
            self.keyCount = keyCount
            self.shiftedOnly = shiftedOnly
            self.rows = rows
        }
    }

    public struct TuneSessions: Codable, Equatable, Sendable {
        public var tuneID: String
        public var sessions: Int

        enum CodingKeys: String, CodingKey {
            case sessions
            case tuneID = "tune_id"
        }

        public init(tuneID: String, sessions: Int) {
            self.tuneID = tuneID
            self.sessions = sessions
        }
    }

    public struct Isolate: Codable, Equatable, Sendable {
        /// The sessions with Isolate on.
        public var sessions: Int
        public var solo: Int
        public var mute: Int
        public var rows: [TuneSessions]

        public init(sessions: Int, solo: Int, mute: Int, rows: [TuneSessions]) {
            self.sessions = sessions
            self.solo = solo
            self.mute = mute
            self.rows = rows
        }
    }

    public struct ServicePlays: Codable, Equatable, Sendable {
        public var service: String
        public var plays: Int

        public init(service: String, plays: Int) {
            self.service = service
            self.plays = plays
        }
    }

    public struct Links: Codable, Equatable, Sendable {
        public var plays: Int
        public var openedExternally: Int
        public var rows: [ServicePlays]

        enum CodingKeys: String, CodingKey {
            case plays, rows
            case openedExternally = "opened_externally"
        }

        public init(plays: Int, openedExternally: Int, rows: [ServicePlays]) {
            self.plays = plays
            self.openedExternally = openedExternally
            self.rows = rows
        }
    }

    /// A tune skipped in lists, and how many times it played from one.
    public struct SkippedRow: Codable, Equatable, Sendable {
        public var tuneID: String
        public var skipped: Int
        /// Every play from a list, skipped or not.
        public var plays: Int

        enum CodingKeys: String, CodingKey {
            case skipped, plays
            case tuneID = "tune_id"
        }

        public init(tuneID: String, skipped: Int, plays: Int) {
            self.tuneID = tuneID
            self.skipped = skipped
            self.plays = plays
        }
    }

    public struct Skipped: Codable, Equatable, Sendable {
        /// Every skip of a play started from a list.
        public var skipped: Int
        public var rows: [SkippedRow]

        public init(skipped: Int, rows: [SkippedRow]) {
            self.skipped = skipped
            self.rows = rows
        }
    }
}
