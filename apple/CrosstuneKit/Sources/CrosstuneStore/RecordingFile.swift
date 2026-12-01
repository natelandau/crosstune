import Foundation
import GRDB

/// Where a recording's audio file is on this device, mirroring the web's `recording_files`.
public enum LocalFileState: String, Codable, Hashable, Sendable, CaseIterable, DatabaseValueConvertible {
    case capturing
    case captured
    case uploading
    case uploaded
    case blockedQuota = "blocked_quota"
    case failedUpload = "failed_upload"
    case downloading
    case downloaded

    /// States whose blob the server does not have yet, so this device holds the only copy.
    public static let notUploaded: Set<LocalFileState> = [
        .capturing, .captured, .uploading, .blockedQuota, .failedUpload,
    ]

    public var isNotUploaded: Bool { Self.notUploaded.contains(self) }
}

/// A recording's local audio file: never synced, since the server never sees where a device
/// keeps or how it names a file.
public struct RecordingFile: Codable, Hashable, Identifiable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "recording_files"

    /// The recording this file belongs to.
    public var id: String
    public var localState: LocalFileState
    /// Relative to the user's `audio/` folder, nil until the file exists.
    public var fileName: String?
    public var contentType: String?
    public var bytes: Int64?
    /// The file's own length, known before the server reports the recording's.
    public var localDurationMs: Int64?
    /// The recording's `playbackRev` this file's audio matches; a mismatch means the trim,
    /// speed, or pitch changed since this device last downloaded it.
    public var blobRev: String?
    /// Where in the source this file's audio starts, so a playback position maps back to the
    /// source timeline.
    public var blobStartMs: Int64
    /// Relative to the user's `audio/` folder, nil until the peaks file exists.
    public var peaksFileName: String?
    /// The recording's `peaksRev` this file's waveform matches; a mismatch means it is stale.
    public var peaksRev: String?
    public var error: String?
    /// The tune a capture was started for, so a recovered capture is filed under it.
    public var tuneID: String?
    /// When a capture started, so a recovered capture keeps its real start.
    public var recordedAt: Timestamp?
    /// Consecutive transient upload failures since the last success, driving the backoff.
    public var uploadAttempts: Int
    /// Before this, the upload pass skips the file, set by a transient failure's backoff.
    public var nextAttemptAt: Timestamp?
    /// The upload a background worker owns, nil while the app uploads the file itself.
    public var handoff: UploadHandoff?
    public var updatedAt: Timestamp

    public enum CodingKeys: String, CodingKey, ColumnExpression {
        case id
        case localState = "local_state"
        case fileName = "file_name"
        case contentType = "content_type"
        case bytes
        case localDurationMs = "local_duration_ms"
        case blobRev = "blob_rev"
        case blobStartMs = "blob_start_ms"
        case peaksFileName = "peaks_file_name"
        case peaksRev = "peaks_rev"
        case error
        case tuneID = "tune_id"
        case recordedAt = "recorded_at"
        case uploadAttempts = "upload_attempts"
        case nextAttemptAt = "next_attempt_at"
        case handoff
        case updatedAt = "updated_at"
    }

    public init(
        id: String, localState: LocalFileState, fileName: String? = nil, contentType: String? = nil,
        bytes: Int64? = nil, localDurationMs: Int64? = nil, blobRev: String? = nil, blobStartMs: Int64 = 0,
        peaksFileName: String? = nil, peaksRev: String? = nil, error: String? = nil, tuneID: String? = nil,
        recordedAt: Timestamp? = nil, uploadAttempts: Int = 0, nextAttemptAt: Timestamp? = nil,
        handoff: UploadHandoff? = nil, updatedAt: Timestamp = .now
    ) {
        self.id = id
        self.localState = localState
        self.fileName = fileName
        self.contentType = contentType
        self.bytes = bytes
        self.localDurationMs = localDurationMs
        self.blobRev = blobRev
        self.blobStartMs = blobStartMs
        self.peaksFileName = peaksFileName
        self.peaksRev = peaksRev
        self.error = error
        self.tuneID = tuneID
        self.recordedAt = recordedAt
        self.uploadAttempts = uploadAttempts
        self.nextAttemptAt = nextAttemptAt
        self.handoff = handoff
        self.updatedAt = updatedAt
    }
}

extension RecordingFile {
    /// How many bytes of audio this device holds, read inside a transaction or a `LiveQuery`
    /// fetch.
    public static func localAudioBytes(_ db: Database) throws -> Int64 {
        try Int64.fetchOne(
            db, sql: "SELECT COALESCE(SUM(bytes), 0) FROM recording_files WHERE file_name IS NOT NULL") ?? 0
    }
}

extension CrosstuneStore {
    /// How many recordings exist only on this device, their audio not yet on the server.
    public func notUploadedRecordingCount() async throws -> Int {
        try await read { db in try RecordingFile.notUploadedCount(db) }
    }
}

extension RecordingFile {
    /// Every file whose audio the server does not have, but one whose delete the server has
    /// confirmed: the transfer pass drops that one.
    static func notUploadedCount(_ db: Database) throws -> Int {
        let confirmed = try StoreWriter.fileDeleteStates(.recordings, in: db).confirmed
        return try filter(LocalFileState.notUploaded.contains(CodingKeys.localState))
            .filter(!confirmed.contains(CodingKeys.id)).fetchCount(db)
    }
}

extension RecordingFile {
    /// Takes the file out of the upload retry loop in `state`, so a later failure counts its
    /// tries from the start.
    public mutating func leaveRetryLoop(_ state: LocalFileState, error: String? = nil) {
        localState = state
        self.error = error
        uploadAttempts = 0
        nextAttemptAt = nil
    }
}

/// The type without codec parameters, which is what the signed upload is pinned to.
public func baseContentType(_ contentType: String?) -> String {
    let base = contentType?.split(separator: ";", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces)
    guard let base, !base.isEmpty else { return "application/octet-stream" }
    return base.lowercased()
}

/// The extension a playback file of `contentType` takes, so a player can tell the container
/// without sniffing it.
public func playbackFileExtension(_ contentType: String?) -> String {
    switch baseContentType(contentType) {
    case "audio/mpeg": "mp3"
    case "audio/webm": "webm"
    case "audio/ogg": "ogg"
    case "audio/wav", "audio/x-wav": "wav"
    default: "m4a"
    }
}
