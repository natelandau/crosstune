import GRDB

/// The part of a recording's row that decides whether it plays. An edit that cannot change what
/// plays, such as a label, leaves it equal.
public struct RecordingLimitRow: Sendable, Equatable {
    let id: String
    let createdAt: Timestamp
    let isDeleted: Bool
    /// Whether the server has accepted the recording.
    let isAccepted: Bool
    /// A split piece the server has not accepted.
    let isHeldPiece: Bool
    /// A failed recording with no playback file.
    let isFailedWithoutPlayback: Bool

    public init(_ recording: Recording) {
        self.init(
            id: recording.id, createdAt: recording.createdAt, deletedAt: recording.deletedAt,
            serverSeq: recording.serverSeq, state: recording.state, playbackBytes: recording.playbackBytes,
            splitFromID: recording.splitFromID)
    }

    private init(
        id: String, createdAt: Timestamp, deletedAt: Timestamp?, serverSeq: Int64, state: String,
        playbackBytes: Int64?, splitFromID: String?
    ) {
        self.id = id
        self.createdAt = createdAt
        isDeleted = deletedAt != nil
        isAccepted = serverSeq > 0
        isHeldPiece = splitFromID != nil && serverSeq == 0
        isFailedWithoutPlayback = state == "failed" && playbackBytes == nil
    }

    /// Whether the recording takes a place under the limit.
    var counts: Bool { !isDeleted && !isHeldPiece && !isFailedWithoutPlayback }

    /// Whether the recording is in the playing set without taking a place, so that a failed import
    /// keeps its row, page, and retry at any limit.
    public var playsWithoutPlace: Bool { !isDeleted && !isHeldPiece && isFailedWithoutPlayback }

    /// Accepted recordings take places first, so every device plays the same ones.
    static func takesPlaceBefore(_ first: RecordingLimitRow, _ second: RecordingLimitRow) -> Bool {
        if first.isAccepted != second.isAccepted { return first.isAccepted }
        return isCreatedBefore(first, second)
    }

    /// Oldest first, with the id breaking ties so every device agrees.
    static func isCreatedBefore(_ first: RecordingLimitRow, _ second: RecordingLimitRow) -> Bool {
        (first.createdAt, first.id) < (second.createdAt, second.id)
    }
}

extension RecordingLimitRow: FetchableRecord {
    public init(row: Row) {
        self.init(
            id: row[Recording.CodingKeys.id.rawValue], createdAt: row[Recording.CodingKeys.createdAt.rawValue],
            deletedAt: row[Recording.CodingKeys.deletedAt.rawValue],
            serverSeq: row[Recording.CodingKeys.serverSeq.rawValue], state: row[Recording.CodingKeys.state.rawValue],
            playbackBytes: row[Recording.CodingKeys.playbackBytes.rawValue],
            splitFromID: row[Recording.CodingKeys.splitFromID.rawValue])
    }

    /// Reads every recording, deleted ones included, with only the columns the limit needs.
    public static func fetchAllRecordings(_ db: Database) throws -> [RecordingLimitRow] {
        try Recording.select(
            Recording.CodingKeys.id, Recording.CodingKeys.createdAt, Recording.CodingKeys.deletedAt,
            Recording.CodingKeys.serverSeq, Recording.CodingKeys.state, Recording.CodingKeys.playbackBytes,
            Recording.CodingKeys.splitFromID
        ).asRequest(of: RecordingLimitRow.self).fetchAll(db)
    }
}
