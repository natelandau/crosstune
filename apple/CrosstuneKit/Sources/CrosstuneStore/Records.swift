import CrosstuneVocabulary
import Foundation
import GRDB

/// The tables sync carries, named as on the wire: the synced tables, the entitlements row the
/// server writes and the client only pulls, then the insert-only event tables, whose rows the
/// sync pull never carries.
public enum SyncTable: String, CaseIterable, Codable, Sendable {
    case tunes
    case userTunes = "user_tunes"
    case lists
    case listItems = "list_items"
    case recordingLinks = "recording_links"
    case places
    case recordings
    case scans
    case recordingLoops = "recording_loops"
    case userSettings = "user_settings"
    case entitlements
    case playEvents = "play_events"
    case practiceSessions = "practice_sessions"
    case scanViews = "scan_views"

    /// Whether this is an insert-only event table. A queued event row never schedules a sync,
    /// and sign-out drops one still unsent.
    public var isEvent: Bool {
        switch self {
        case .playEvents, .practiceSessions, .scanViews: true
        case .tunes, .userTunes, .lists, .listItems, .recordingLinks, .places, .recordings, .scans,
            .recordingLoops, .userSettings, .entitlements:
            false
        }
    }

    public static let eventTables = allCases.filter(\.isEvent)

    /// The record type that stores this table's rows, for code that reads or writes a row named
    /// only by its table. Nil for an event table, whose rows are never edited or deleted.
    public var recordType: (any SyncedRecord.Type)? {
        switch self {
        case .tunes: Tune.self
        case .userTunes: UserTune.self
        case .lists: TuneList.self
        case .listItems: ListItem.self
        case .recordingLinks: RecordingLink.self
        case .places: SavedPlace.self
        case .recordings: Recording.self
        case .scans: ScanRecord.self
        case .recordingLoops: RecordingLoop.self
        case .userSettings: UserSettings.self
        case .entitlements: Entitlement.self
        case .playEvents, .practiceSessions, .scanViews: nil
        }
    }

    /// The tables whose rows each hold a file, and whose new rows the server can refuse with
    /// ``premiumRequiredReason``. Such an upsert stays queued and its row stays on this device,
    /// rather than being reported.
    public static let fileTables: Set<SyncTable> = [.recordings, .scans]

    /// The tables whose rows name a recording in `recording_id`, which the server refuses while
    /// it does not have that recording.
    public static let recordingDependents: [SyncTable] = [.recordingLoops, .playEvents, .practiceSessions]
}

/// A local copy of a server row, without its ownership keys, which the server sets from the
/// token.
///
/// Vocabulary fields are plain strings, because a pulled row may carry a value from an API
/// newer than this build. `extra` holds every field of the server row this build does not
/// know, so an edit sends it back unchanged.
public protocol SyncedRecord: Codable, Sendable, Identifiable, FetchableRecord, PersistableRecord
where ID == String {
    associatedtype CodingKeys: CodingKey, CaseIterable
    static var table: SyncTable { get }
    /// The value a field takes when the server's row omits it, keyed by wire name. Covers only
    /// fields the API contract itself declares a default for; every other absent field is
    /// simply optional and decodes to `nil`.
    static var wireDefaults: JSONObject { get }
    /// Columns a pulled row may replace but never clear: a row that leaves one null keeps the
    /// stored value.
    static var stickyColumns: [String] { get }
    /// Fields a push holds only when the person changed them here since the last push, keyed by wire
    /// name. The server keeps its own value for a missing field, so a value that this device only
    /// pulled never replaces a newer one. Every other field is always pushed.
    static var pushedOnlyWhenChanged: Set<String> { get }
    var id: String { get }
    var updatedAt: Timestamp { get set }
    var deletedAt: Timestamp? { get set }
    var extra: JSONObject { get set }
}

extension SyncedRecord {
    public static var databaseTableName: String { table.rawValue }
    public static var wireDefaults: JSONObject { [:] }
    public static var stickyColumns: [String] { [] }
    public static var pushedOnlyWhenChanged: Set<String> { [] }

    public static func databaseJSONEncoder(for column: String) -> JSONEncoder {
        let encoder = JSONEncoder()
        // Stable JSON text, so an unchanged value never looks like a change to observers.
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    /// Builds a record from a decoded server row object: drops the ownership the server sets
    /// from the token, fills a field the row omits with the contract's declared default, and
    /// keeps every field this build does not model in `extra`.
    public init(wire row: JSONObject) throws {
        var fields = row
        for key in ownershipKeys { fields.removeValue(forKey: key) }

        let known = Set(Self.CodingKeys.allCases.map(\.stringValue))
        var extra: JSONObject = [:]
        for (key, value) in fields where !known.contains(key) {
            extra[key] = value
        }

        for (key, value) in Self.wireDefaults where fields[key] == nil {
            fields[key] = value
        }
        fields["extra"] = .object(extra)

        self = try JSONDecoder().decode(Self.self, from: JSONEncoder().encode(fields))
    }
}

/// Ownership the server sets from the token: a pulled row never keeps it locally, and an edit
/// never sends it back.
let ownershipKeys: Set<String> = ["owner_user_id", "user_id", "added_by_user_id"]

/// Keys a change never carries: bookkeeping the server owns, ownership, and the fields the
/// recording and scan upload pipelines compute. The web client's `toChangeData` strips the
/// same list.
let keysNotInChanges: Set<String> = ownershipKeys.union([
    "id", "updated_at", "deleted_at", "server_seq",
    "state", "duration_ms", "playback_mime", "playback_bytes", "error",
    "source_duration_ms", "playback_start_ms", "playback_end_ms", "playback_rev", "peaks_rev",
    "file_bytes", "split_completed_id",
])

extension SyncedRecord {
    /// The client-editable fields of this row, the only thing a pushed upsert carries: every
    /// known field, null included, merged over `extra`. Of ``pushedOnlyWhenChanged`` it holds only
    /// the ones in `changed`.
    public func changeData(changed: Set<String> = []) throws -> JSONObject {
        var data = extra
        let known = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(self))
        for key in Self.CodingKeys.allCases.map(\.stringValue) where key != "extra" {
            data[key] = known[key] ?? .null
        }
        for key in Self.pushedOnlyWhenChanged where known[key] == nil || !changed.contains(key) { data[key] = nil }
        for key in keysNotInChanges { data[key] = nil }
        return data
    }
}

public struct Tune: SyncedRecord, Hashable {
    public static let table = SyncTable.tunes

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    public var title: String
    public var alternateTitles: [String]
    /// The text kept in step with ``composerNames`` for builds that predate the list. Set both
    /// through ``setComposerNames(_:)``.
    public var composer: String?
    public var composerNames: [String]
    public var genre: String?
    public var tuneType: String?
    public var key: String?
    public var modes: [String]
    public var timeSignature: String?
    public var partStructure: String?
    public var isCrooked: Bool
    public var lyrics: String?
    public var tunings: JSONObject
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case title
        case alternateTitles = "alternate_titles"
        case composer
        case composerNames = "composer_names"
        case genre
        case tuneType = "tune_type"
        case key, modes
        case timeSignature = "time_signature"
        case partStructure = "part_structure"
        case isCrooked = "is_crooked"
        case lyrics, tunings, extra
    }

    public static var wireDefaults: JSONObject {
        [
            "alternate_titles": .array([]), "composer_names": .array([]), "is_crooked": .bool(false),
            "tunings": .object([:]),
        ]
    }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, title: String, alternateTitles: [String] = [],
        composer: String? = nil, composerNames: [String] = [], genre: String? = nil, tuneType: String? = nil,
        key: String? = nil, modes: [String] = [], timeSignature: String? = nil, partStructure: String? = nil,
        isCrooked: Bool = false, lyrics: String? = nil, tunings: JSONObject = [:], extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.title = title
        self.alternateTitles = alternateTitles
        self.composer = composer
        self.composerNames = composerNames
        self.genre = genre
        self.tuneType = tuneType
        self.key = key
        self.modes = modes
        self.timeSignature = timeSignature
        self.partStructure = partStructure
        self.isCrooked = isCrooked
        self.lyrics = lyrics
        self.tunings = tunings
        self.extra = extra
    }

    /// Stores the composers, tidied, with the text column holding as many as fit, so a build
    /// that reads only the text shows the same names.
    public mutating func setComposerNames(_ names: [String]) {
        composerNames = Names.tidy(names)
        composer = Names.text(composerNames, limit: Vocabulary.Limits.Tune.composer)
    }
}

public struct UserTune: SyncedRecord, Hashable {
    public static let table = SyncTable.userTunes

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    public var tuneID: String
    public var status: String
    /// The text kept in step with ``learnedFromNames`` for builds that predate the list. Set
    /// both through ``setLearnedFromNames(_:)``.
    public var learnedFrom: String?
    public var learnedFromNames: [String]
    /// A calendar date, `YYYY-MM-DD`, with no time or zone.
    public var learnedOn: String?
    public var notes: String?
    public var archivedAt: Timestamp?
    /// The recording that plays first in a list. At most one of the two pins is set. A pin
    /// counts only while its row exists under this tune.
    public var playRecordingID: String?
    public var playLinkID: String?
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case tuneID = "tune_id"
        case status
        case learnedFrom = "learned_from"
        case learnedFromNames = "learned_from_names"
        case learnedOn = "learned_on"
        case notes
        case archivedAt = "archived_at"
        case playRecordingID = "play_recording_id"
        case playLinkID = "play_link_id"
        case extra
    }

    public static var wireDefaults: JSONObject { ["learned_from_names": .array([])] }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, tuneID: String, status: String,
        learnedFrom: String? = nil, learnedFromNames: [String] = [], learnedOn: String? = nil, notes: String? = nil,
        archivedAt: Timestamp? = nil, playRecordingID: String? = nil, playLinkID: String? = nil,
        extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.tuneID = tuneID
        self.status = status
        self.learnedFrom = learnedFrom
        self.learnedFromNames = learnedFromNames
        self.learnedOn = learnedOn
        self.notes = notes
        self.archivedAt = archivedAt
        self.playRecordingID = playRecordingID
        self.playLinkID = playLinkID
        self.extra = extra
    }

    /// Stores who the tune was learned from, tidied, with the text column holding as many as
    /// fit, so a build that reads only the text shows the same names.
    public mutating func setLearnedFromNames(_ names: [String]) {
        learnedFromNames = Names.tidy(names)
        learnedFrom = Names.text(learnedFromNames, limit: Vocabulary.Limits.Tune.learnedFrom)
    }
}

public struct TuneList: SyncedRecord, Hashable {
    public static let table = SyncTable.lists

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    public var name: String
    public var position: Int
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case name, position, extra
    }

    public static var wireDefaults: JSONObject { ["position": .integer(0)] }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, name: String, position: Int = 0,
        extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.name = name
        self.position = position
        self.extra = extra
    }
}

public struct ListItem: SyncedRecord, Hashable {
    public static let table = SyncTable.listItems

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    public var listID: String
    public var userTuneID: String
    public var position: Int
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case listID = "list_id"
        case userTuneID = "user_tune_id"
        case position, extra
    }

    public static var wireDefaults: JSONObject { ["position": .integer(0)] }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, listID: String, userTuneID: String,
        position: Int = 0, extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.listID = listID
        self.userTuneID = userTuneID
        self.position = position
        self.extra = extra
    }
}

public struct RecordingLink: SyncedRecord, Hashable {
    public static let table = SyncTable.recordingLinks

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    public var tuneID: String
    public var url: String
    public var provider: String
    public var providerRef: String?
    public var title: String?
    public var artworkURL: String?
    /// The linked recording's key, with a tune's key values.
    public var key: String?
    /// The key's one mode, a ``Vocabulary/Mode`` raw value. A value newer than this build is kept
    /// as it is.
    public var mode: String?
    /// Each instrument's tuning and capo, in the shape of ``Tune/tunings``.
    public var tunings: JSONObject
    public var position: Int
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case tuneID = "tune_id"
        case url, provider
        case providerRef = "provider_ref"
        case title
        case artworkURL = "artwork_url"
        case key, mode, tunings, position, extra
    }

    public static var wireDefaults: JSONObject { ["position": .integer(0), "tunings": .object([:])] }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, tuneID: String, url: String, provider: String,
        providerRef: String? = nil, title: String? = nil, artworkURL: String? = nil, key: String? = nil,
        mode: String? = nil, tunings: JSONObject = [:], position: Int = 0, extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.tuneID = tuneID
        self.url = url
        self.provider = provider
        self.providerRef = providerRef
        self.title = title
        self.artworkURL = artworkURL
        self.key = key
        self.mode = mode
        self.tunings = tunings
        self.position = position
        self.extra = extra
    }
}

/// A stretch of a recording's audio the player repeats, in milliseconds on the source timeline.
public struct RecordingLoop: SyncedRecord, Hashable {
    public static let table = SyncTable.recordingLoops

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    public var recordingID: String
    public var label: String?
    public var startMs: Int64
    public var endMs: Int64
    public var color: Int
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case recordingID = "recording_id"
        case label
        case startMs = "start_ms"
        case endMs = "end_ms"
        case color, extra
    }

    public static var wireDefaults: JSONObject { [:] }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, recordingID: String, label: String? = nil,
        startMs: Int64, endMs: Int64, color: Int, extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.recordingID = recordingID
        self.label = label
        self.startMs = startMs
        self.endMs = endMs
        self.color = color
        self.extra = extra
    }
}

/// A location the user saved: a name for a point, which recordings can link to. A recording keeps its own
/// coordinates, so a saved place's point moving never moves a recording.
public struct SavedPlace: SyncedRecord, Hashable {
    public static let table = SyncTable.places

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    public var name: String
    public var lat: Double
    public var lon: Double
    /// The street address or town line shown under the name.
    public var address: String?
    /// The identifier Apple Maps gave the place, kept so it can be opened there again.
    public var applePlaceID: String?
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case name, lat, lon, address
        case applePlaceID = "apple_place_id"
        case extra
    }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, name: String, lat: Double, lon: Double,
        address: String? = nil, applePlaceID: String? = nil, extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.name = name
        self.lat = lat
        self.lon = lon
        self.address = address
        self.applePlaceID = applePlaceID
        self.extra = extra
    }
}

public struct Recording: SyncedRecord, Hashable {
    public static let table = SyncTable.recordings
    /// A pull without the mono measurement never erases the one made on this device.
    public static let stickyColumns = ["is_mono"]

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    public var tuneID: String?
    public var source: String
    /// Where the recording came from: `own`, or the import source's name.
    public var origin: String
    /// The page an imported recording came from.
    public var originURL: String?
    /// When the recording was added to the library. Fixed once the server has the row.
    public var addedAt: Timestamp
    /// When the music was played, nil when unknown. Set exactly when `recordedPrecision` is.
    public var recordedAt: Timestamp?
    /// How much of `recordedAt` is known, as a ``RecordingPrecision`` raw value.
    public var recordedPrecision: String?
    public var label: String?
    public var position: Int
    /// The upload pipeline's fields: read here, never sent in a change.
    public var state: String
    public var durationMs: Int64?
    public var playbackMime: String?
    public var playbackBytes: Int64?
    public var error: String?
    /// The trim and re-encode pipeline's fields: read here, never sent in a change.
    public var sourceDurationMs: Int64?
    public var playbackStartMs: Int64?
    public var playbackEndMs: Int64?
    public var playbackRev: String?
    public var peaksRev: String?
    public var trimStartMs: Int64
    public var trimEndMs: Int64?
    public var speedPercent: Int
    public var pitchCents: Int
    /// The isolate choice, held as flat columns; see ``isolate``.
    /// An ``Vocabulary/IsolateEffect`` raw value; a value newer than this build reads as solo.
    public var isolateEffect: String
    public var isolatePanStart: Int
    public var isolatePanEnd: Int
    public var isolateLowHz: Int
    public var isolateHighHz: Int
    /// Whether the audio is effectively mono, nil until measured. A pull never clears it.
    public var isMono: Bool?
    public var notes: String?
    /// The text kept in step with ``playerNames`` for builds that predate the list. Set both
    /// through ``setPlayerNames(_:)``.
    public var players: String?
    public var playerNames: [String]
    /// Where the audio came from, such as a website or an album, named by the musician.
    public var sourceName: String?
    /// The web page of ``sourceName``. Any text: never checked as an address.
    public var sourceURL: String?
    /// The recording's own key, with a tune's key values, independent of its tune's key.
    public var key: String?
    /// The key's one mode, a ``Vocabulary/Mode`` raw value. A value newer than this build is kept
    /// as it is.
    public var mode: String?
    /// Each instrument's tuning and capo, in the shape of ``Tune/tunings``, independent of its
    /// tune's tunings.
    public var tunings: JSONObject
    /// Where it was played. The coordinates are set together; `placeAccuracyM` only for a
    /// captured fix. See ``place``.
    public var placeName: String?
    public var placeLat: Double?
    public var placeLon: Double?
    public var placeAccuracyM: Int?
    /// The saved location the recording is linked to, if any. The link never changes how the
    /// coordinates were obtained, which `placeOrigin` records.
    public var placeID: String?
    /// How the coordinates were obtained, as a ``PlaceOrigin`` raw value; nil exactly when
    /// there are no coordinates.
    public var placeOrigin: String?
    /// The parent recording a piece was cut from.
    public var splitFromID: String?
    /// On a parent recording, the latest split it is parent of; `splitSize` is that split's piece count.
    public var splitID: String?
    public var splitSize: Int?
    /// The split that created a piece. Set once, never changed.
    public var createdBySplitID: String?
    /// The server's mark that every piece of `splitID` exists: read here, never sent in a change.
    public var splitCompletedID: String?
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case tuneID = "tune_id"
        case source, origin
        case originURL = "origin_url"
        case addedAt = "added_at"
        case recordedAt = "recorded_at"
        case recordedPrecision = "recorded_precision"
        case label, position, state
        case durationMs = "duration_ms"
        case playbackMime = "playback_mime"
        case playbackBytes = "playback_bytes"
        case error
        case sourceDurationMs = "source_duration_ms"
        case playbackStartMs = "playback_start_ms"
        case playbackEndMs = "playback_end_ms"
        case playbackRev = "playback_rev"
        case peaksRev = "peaks_rev"
        case trimStartMs = "trim_start_ms"
        case trimEndMs = "trim_end_ms"
        case speedPercent = "speed_percent"
        case pitchCents = "pitch_cents"
        case isolateEffect = "isolate_effect"
        case isolatePanStart = "isolate_pan_start"
        case isolatePanEnd = "isolate_pan_end"
        case isolateLowHz = "isolate_low_hz"
        case isolateHighHz = "isolate_high_hz"
        case isMono = "is_mono"
        case notes, players
        case playerNames = "player_names"
        case sourceName = "source_name"
        case sourceURL = "source_url"
        case key, mode, tunings
        case placeName = "place_name"
        case placeLat = "place_lat"
        case placeLon = "place_lon"
        case placeAccuracyM = "place_accuracy_m"
        case placeID = "place_id"
        case placeOrigin = "place_origin"
        case splitFromID = "split_from_id"
        case splitID = "split_id"
        case splitSize = "split_size"
        case createdBySplitID = "created_by_split_id"
        case splitCompletedID = "split_completed_id"
        case extra
    }

    public static var wireDefaults: JSONObject {
        [
            "origin": .string("own"), "position": .integer(0), "trim_start_ms": .integer(0),
            "trim_end_ms": .null, "speed_percent": .integer(100), "pitch_cents": .integer(0),
            "isolate_effect": .string(IsolateSetting.standard.effect.rawValue),
            "isolate_pan_start": .integer(Int64(IsolateSetting.standard.panStart)),
            "isolate_pan_end": .integer(Int64(IsolateSetting.standard.panEnd)),
            "isolate_low_hz": .integer(Int64(IsolateSetting.standard.lowHz)),
            "isolate_high_hz": .integer(Int64(IsolateSetting.standard.highHz)),
            "player_names": .array([]), "tunings": .object([:]),
        ]
    }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, tuneID: String?, source: String,
        origin: String = "own", originURL: String? = nil, addedAt: Timestamp? = nil,
        recordedAt: Timestamp? = nil, recordedPrecision: String? = nil, label: String? = nil,
        position: Int = 0, state: String = "pending_upload",
        durationMs: Int64? = nil, playbackMime: String? = nil, playbackBytes: Int64? = nil,
        error: String? = nil, sourceDurationMs: Int64? = nil, playbackStartMs: Int64? = nil,
        playbackEndMs: Int64? = nil, playbackRev: String? = nil, peaksRev: String? = nil,
        trimStartMs: Int64 = 0, trimEndMs: Int64? = nil, speedPercent: Int = 100, pitchCents: Int = 0,
        isolate: IsolateSetting = .standard, isMono: Bool? = nil,
        notes: String? = nil, players: String? = nil, playerNames: [String] = [], sourceName: String? = nil,
        sourceURL: String? = nil, key: String? = nil, mode: String? = nil, tunings: JSONObject = [:],
        placeName: String? = nil, placeLat: Double? = nil, placeLon: Double? = nil, placeAccuracyM: Int? = nil,
        placeID: String? = nil, placeOrigin: String? = nil,
        splitFromID: String? = nil, splitID: String? = nil, splitSize: Int? = nil,
        createdBySplitID: String? = nil, splitCompletedID: String? = nil,
        extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.tuneID = tuneID
        self.source = source
        self.origin = origin
        self.originURL = originURL
        self.addedAt = addedAt ?? createdAt
        self.recordedAt = recordedAt
        self.recordedPrecision = recordedPrecision
        self.label = label
        self.position = position
        self.state = state
        self.durationMs = durationMs
        self.playbackMime = playbackMime
        self.playbackBytes = playbackBytes
        self.error = error
        self.sourceDurationMs = sourceDurationMs
        self.playbackStartMs = playbackStartMs
        self.playbackEndMs = playbackEndMs
        self.playbackRev = playbackRev
        self.peaksRev = peaksRev
        self.trimStartMs = trimStartMs
        self.trimEndMs = trimEndMs
        self.speedPercent = speedPercent
        self.pitchCents = pitchCents
        isolateEffect = isolate.effect.rawValue
        isolatePanStart = isolate.panStart
        isolatePanEnd = isolate.panEnd
        isolateLowHz = isolate.lowHz
        isolateHighHz = isolate.highHz
        self.isMono = isMono
        self.notes = notes
        self.players = players
        self.playerNames = playerNames
        self.sourceName = sourceName
        self.sourceURL = sourceURL
        self.key = key
        self.mode = mode
        self.tunings = tunings
        self.placeName = placeName
        self.placeLat = placeLat
        self.placeLon = placeLon
        self.placeAccuracyM = placeAccuracyM
        self.placeID = placeID
        self.placeOrigin = placeOrigin
        self.splitFromID = splitFromID
        self.splitID = splitID
        self.splitSize = splitSize
        self.createdBySplitID = createdBySplitID
        self.splitCompletedID = splitCompletedID
        self.extra = extra
    }

    /// Stores the players, tidied, with the text column holding as many as fit, so a build that
    /// reads only the text shows the same names.
    public mutating func setPlayerNames(_ names: [String]) {
        playerNames = Names.tidy(names)
        players = Names.text(playerNames, limit: Vocabulary.Limits.Recording.players)
    }

    public var isolate: IsolateSetting {
        get {
            IsolateSetting(
                effect: Vocabulary.IsolateEffect(rawValue: isolateEffect) ?? IsolateSetting.standard.effect,
                panStart: isolatePanStart, panEnd: isolatePanEnd, lowHz: isolateLowHz,
                highHz: isolateHighHz)
        }
        set {
            isolateEffect = newValue.effect.rawValue
            isolatePanStart = newValue.panStart
            isolatePanEnd = newValue.panEnd
            isolateLowHz = newValue.lowHz
            isolateHighHz = newValue.highHz
        }
    }

    /// Takes `other`'s isolate setting column by column, so an effect newer than this build,
    /// which ``isolate`` reads as solo, carries over unchanged.
    public mutating func copyIsolate(from other: Recording) {
        isolateEffect = other.isolateEffect
        isolatePanStart = other.isolatePanStart
        isolatePanEnd = other.isolatePanEnd
        isolateLowHz = other.isolateLowHz
        isolateHighHz = other.isolateHighHz
    }

    /// The named place, nil unless the name and both coordinates are set. A coordinate alone,
    /// as a capture stores it, is not shown.
    public var place: RecordingPlace? {
        guard let placeName, let placePoint else { return nil }
        return RecordingPlace(name: placeName, coordinate: placePoint)
    }

    /// The recording's point with its accuracy, named or not; nil with no coordinates.
    public var placePoint: Coordinate? {
        guard let placeLat, let placeLon else { return nil }
        return Coordinate(lat: placeLat, lon: placeLon, accuracyM: placeAccuracyM)
    }

    /// The precision of `recordedAt`, nil when the date is unknown or carries a precision newer
    /// than this build.
    public var precision: RecordingPrecision? { recordedPrecision.flatMap(RecordingPrecision.init) }

    /// When the music was played and how much of it is known, nil when unknown. A precision newer
    /// than this build reads as unknown, so sorting and display agree on which dates they trust.
    public var knownRecordedDate: (at: Timestamp, precision: RecordingPrecision)? {
        guard let recordedAt, let precision else { return nil }
        return (recordedAt, precision)
    }
}

/// One image attached to a tune: written music, a lyric sheet, or notes. Its file lives on the
/// device as a ``ScanFile``.
public struct ScanRecord: SyncedRecord, Hashable {
    public static let table = SyncTable.scans

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    public var tuneID: String
    public var position: Int
    /// The image's size in pixels, so a scan lays out before its file is on the device.
    public var width: Int
    public var height: Int
    /// The upload pipeline's fields: read here, never sent in a change.
    public var state: String
    public var fileBytes: Int64?
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case tuneID = "tune_id"
        case position, width, height, state
        case fileBytes = "file_bytes"
        case extra
    }

    public static let pendingUpload = "pending_upload"
    public static let ready = "ready"

    public static var wireDefaults: JSONObject { ["position": .integer(0)] }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, tuneID: String, position: Int = 0, width: Int,
        height: Int, state: String = pendingUpload, fileBytes: Int64? = nil, extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.tuneID = tuneID
        self.position = position
        self.width = width
        self.height = height
        self.state = state
        self.fileBytes = fileBytes
        self.extra = extra
    }
}

public struct UserSettings: SyncedRecord, Hashable {
    public static let table = SyncTable.userSettings
    /// The answers about AI. A yes that another device turned to a no must not come back with a
    /// change of another setting. The contract declares a default for these fields, but they stay
    /// out of ``wireDefaults``: nil says that this device does not know the answer.
    static let aiAnswers: [CodingKeys] = [.aiPhotosAllowed, .aiTextAllowed]
    public static let pushedOnlyWhenChanged = Set(aiAnswers.map(\.rawValue))

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    public var audioQuality: String
    public var instruments: [String]
    /// The services a tune's recording search covers. Plain strings, like every vocabulary
    /// field, so a service from a newer API survives this build's writes.
    public var searchProviders: [String]
    /// Which version a list plays when a tune has both and none is pinned. One of
    /// ``Vocabulary/playFirsts``; kept as a plain string like every vocabulary field.
    public var playFirst: String
    /// The genre a new tune starts with; nil starts it with none.
    public var newTuneGenre: String?
    /// The status a new tune starts with. One of ``Vocabulary/statuses``, kept as a plain string
    /// like every vocabulary field.
    public var newTuneStatus: String
    /// The frequency the tuner takes A4 to be, in hertz.
    public var tunerA4Hz: Int
    /// Whether the person agreed to send photos to be read with AI. Nil when this device does not
    /// know the answer, as in a row stored before the field existed.
    public var aiPhotosAllowed: Bool?
    /// As ``aiPhotosAllowed``, for pasted text.
    public var aiTextAllowed: Bool?
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case tunerA4Hz = "tuner_a4_hz"
        case aiPhotosAllowed = "ai_photos_allowed"
        case aiTextAllowed = "ai_text_allowed"
        case audioQuality = "audio_quality"
        case searchProviders = "search_providers"
        case playFirst = "play_first"
        case newTuneGenre = "new_tune_genre"
        case newTuneStatus = "new_tune_status"
        case instruments, extra
    }

    /// Every searchable service, in the order results group: services that play inline, then
    /// search-only ones. What a user who never chose searches.
    public static let defaultSearchProviders = [
        "apple_music", "tidal", "internet_archive", "slippery_hill", "youtube", "spotify", "bandcamp", "soundcloud",
    ]

    public static let playFirstRecordings = "recordings"
    public static let playFirstAppleMusic = "apple_music"
    public static let defaultPlayFirst = playFirstRecordings
    public static let defaultNewTuneStatus = "want_to_learn"
    public static let defaultTunerA4Hz = 440
    public static let defaultAudioQuality = "highest"

    public static var wireDefaults: JSONObject {
        [
            "audio_quality": .string(defaultAudioQuality), "instruments": .array([]),
            "search_providers": .array(defaultSearchProviders.map(JSONValue.string)),
            "play_first": .string(defaultPlayFirst), "new_tune_genre": .null,
            "new_tune_status": .string(defaultNewTuneStatus), "tuner_a4_hz": .integer(Int64(defaultTunerA4Hz)),
        ]
    }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, audioQuality: String = defaultAudioQuality,
        instruments: [String] = [], searchProviders: [String] = defaultSearchProviders,
        playFirst: String = defaultPlayFirst, newTuneGenre: String? = nil,
        newTuneStatus: String = defaultNewTuneStatus, tunerA4Hz: Int = defaultTunerA4Hz,
        aiPhotosAllowed: Bool? = nil, aiTextAllowed: Bool? = nil, extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.audioQuality = audioQuality
        self.instruments = instruments
        self.searchProviders = searchProviders
        self.playFirst = playFirst
        self.newTuneGenre = newTuneGenre
        self.newTuneStatus = newTuneStatus
        self.tunerA4Hz = tunerA4Hz
        self.aiPhotosAllowed = aiPhotosAllowed
        self.aiTextAllowed = aiTextAllowed
        self.extra = extra
    }
}

extension UserSettings {
    // Every device derives the same id for a user's single settings row, so offline edits on two
    // devices converge by last-write-wins instead of colliding.
    private static let idNamespace = UUID(uuidString: "5d1c0b8a-3e7f-4a92-9c64-2b8e1f0a7d33")!

    /// The ID of `clerkUserID`'s one settings row, for code below the commands module that must
    /// name it. Everything else calls `settingsID(clerkUserID:)`.
    package static func rowID(clerkUserID: String) -> String {
        derivedID(name: clerkUserID, namespace: idNamespace)
    }
}

/// One store's subscription on the entitlements row, judged against the clock as the reported
/// grant is.
public struct PaidGrant: Codable, Hashable, Sendable {
    /// `apple` or `stripe`.
    public var source: String
    public var expiresAt: Timestamp?
    public var autoRenews: Bool

    public init(source: String, expiresAt: Timestamp? = nil, autoRenews: Bool = false) {
        self.source = source
        self.expiresAt = expiresAt
        self.autoRenews = autoRenews
    }

    enum CodingKeys: String, CodingKey {
        case source
        case expiresAt = "expires_at"
        case autoRenews = "auto_renews"
    }
}

/// What the account's grants allow, as the server resolved them: one row per user, pulled and
/// stored, never written here and never pushed. ``Plan`` judges it against the device clock.
public struct Entitlement: SyncedRecord, Hashable {
    public static let table = SyncTable.entitlements
    public static var wireDefaults: JSONObject {
        [
            "paid_grants": .array([]), "free_recording_limit": .integer(defaultFreeRecordingLimit),
            "free_quota_bytes": .integer(defaultFreeQuotaBytes),
        ]
    }
    public static let defaultFreeRecordingLimit: Int64 = 5
    public static let defaultFreeQuotaBytes: Int64 = 100_000_000

    public var id: String
    public var createdAt: Timestamp
    public var updatedAt: Timestamp
    public var deletedAt: Timestamp?
    public var serverSeq: Int64
    /// Where the reported Premium grant came from: `trial`, `apple`, `stripe`, or `comp`. It stays
    /// once the grant ends. Nil when the account never had one.
    public var premiumSource: String?
    /// When the reported grant ends, nil when it never does.
    public var premiumExpiresAt: Timestamp?
    public var autoRenews: Bool
    /// Always nil, as is ``trialEndsAt``: there are no trials. Kept for the wire format.
    public var trialStartsAt: Timestamp?
    public var trialEndsAt: Timestamp?
    public var premiumQuotaBytes: Int64
    /// How many recordings a free plan plays.
    public var freeRecordingLimit: Int64
    /// The synced storage of a free plan.
    public var freeQuotaBytes: Int64
    /// Each store's longest live paid grant, which the reported grant alone can hide.
    public var paidGrants: [PaidGrant]
    public var recordingNoticeSeenAt: Timestamp?
    public var trialReminderSeenAt: Timestamp?
    public var trialEndSeenAt: Timestamp?
    public var extra: JSONObject

    public enum CodingKeys: String, CodingKey, CaseIterable, ColumnExpression {
        case id
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case serverSeq = "server_seq"
        case premiumSource = "premium_source"
        case premiumExpiresAt = "premium_expires_at"
        case autoRenews = "auto_renews"
        case trialStartsAt = "trial_starts_at"
        case trialEndsAt = "trial_ends_at"
        case premiumQuotaBytes = "premium_quota_bytes"
        case freeRecordingLimit = "free_recording_limit"
        case freeQuotaBytes = "free_quota_bytes"
        case paidGrants = "paid_grants"
        case recordingNoticeSeenAt = "recording_notice_seen_at"
        case trialReminderSeenAt = "trial_reminder_seen_at"
        case trialEndSeenAt = "trial_end_seen_at"
        case extra
    }

    public init(
        id: String = newID(), createdAt: Timestamp = .now, updatedAt: Timestamp? = nil,
        deletedAt: Timestamp? = nil, serverSeq: Int64 = 0, premiumSource: String? = nil,
        premiumExpiresAt: Timestamp? = nil, autoRenews: Bool = false, trialStartsAt: Timestamp? = nil,
        trialEndsAt: Timestamp? = nil, premiumQuotaBytes: Int64,
        freeRecordingLimit: Int64 = defaultFreeRecordingLimit, freeQuotaBytes: Int64 = defaultFreeQuotaBytes,
        paidGrants: [PaidGrant] = [], recordingNoticeSeenAt: Timestamp? = nil, trialReminderSeenAt: Timestamp? = nil,
        trialEndSeenAt: Timestamp? = nil, extra: JSONObject = [:]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deletedAt = deletedAt
        self.serverSeq = serverSeq
        self.premiumSource = premiumSource
        self.premiumExpiresAt = premiumExpiresAt
        self.autoRenews = autoRenews
        self.trialStartsAt = trialStartsAt
        self.trialEndsAt = trialEndsAt
        self.premiumQuotaBytes = premiumQuotaBytes
        self.freeRecordingLimit = freeRecordingLimit
        self.freeQuotaBytes = freeQuotaBytes
        self.paidGrants = paidGrants
        self.recordingNoticeSeenAt = recordingNoticeSeenAt
        self.trialReminderSeenAt = trialReminderSeenAt
        self.trialEndSeenAt = trialEndSeenAt
        self.extra = extra
    }
}
