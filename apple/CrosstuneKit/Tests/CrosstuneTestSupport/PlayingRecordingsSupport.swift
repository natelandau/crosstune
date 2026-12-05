import CrosstuneStore
import Foundation

/// `count` recordings the server has accepted, oldest first, with the IDs `r1`, `r2`, and on.
public func acceptedRecordings(_ count: Int) -> [Recording] {
    (0..<count).map { index in
        Recording(
            id: "r\(index + 1)", createdAt: Timestamp(noon.date.addingTimeInterval(Double(index))),
            serverSeq: Int64(index + 1), tuneID: nil, source: "microphone", state: "ready")
    }
}

/// `recording`, deleted.
public func deleted(_ recording: Recording) -> Recording {
    var row = recording
    row.deletedAt = noon
    return row
}

/// Stores ``acceptedRecordings(_:)`` as a pull does, with nothing queued.
public func storeAcceptedRecordings(_ store: CrosstuneStore, count: Int) async throws {
    try await store.write { writer in
        for recording in acceptedRecordings(count) { try recording.insert(writer.db) }
    }
}

extension PlayingRecordings {
    /// Plays no recording.
    public static let none = from([], limit: 0)

    /// Judges `recordings`, every one the account holds in any order, against `limit`.
    public static func from(
        _ recordings: [Recording], limit: Int?, countsUnaccepted: Bool = false
    ) -> PlayingRecordings {
        from(rows: recordings.map { RecordingLimitRow($0) }, limit: limit, countsUnaccepted: countsUnaccepted)
    }
}
