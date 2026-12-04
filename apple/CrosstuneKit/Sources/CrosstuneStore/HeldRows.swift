import Foundation
import GRDB

/// The held recordings and scans, by whether a push started now sends them. Compare two reads to
/// learn whether a change to the plan or the rows lets a waiting one go.
public struct HeldRows: Sendable {
    /// Every held scan, and the held recordings that fit.
    public let sendable: Set<String>
    /// The held recordings without room.
    public let waiting: Set<String>

    /// Reads the plan and the held rows in one transaction, and judges them at `now`.
    public static func fetch(_ db: Database, now: Date, isDevice: Bool = false) throws -> HeldRows {
        try read(db, recordingLimit: Plan.read(db, isDevice: isDevice, now: now).recordingLimit)
    }

    /// Reads the held rows and judges them against the plan's `recordingLimit`, nil without one. Call
    /// inside the transaction that reads the batch it bounds.
    static func read(_ db: Database, recordingLimit: Int?) throws -> HeldRows {
        let held = try StoreWriter.localOnlyRows(in: db)
        let waiting = try recordingsWithoutRoom(in: db, held: held, recordingLimit: recordingLimit)
        return HeldRows(sendable: held.subtracting(waiting), waiting: waiting)
    }

    /// The recordings in `held` that a push leaves unsent: on a free plan, all but the oldest that fit
    /// beside the server's recordings, and none when `recordingLimit` is nil. A split piece, and a
    /// recording with a `splitID`, wait for Premium and use no room.
    private static func recordingsWithoutRoom(
        in db: Database, held: Set<String>, recordingLimit: Int?
    ) throws -> Set<String> {
        guard let recordingLimit else { return [] }
        // A held scan has no recordings row, so it is never left out.
        let recordings = try Recording.fetchAll(db, keys: held)
        // The room reads every recording, and most pushes hold none.
        if recordings.isEmpty { return [] }
        let room = try PlayingRecordings.sendingRoom(db, limit: recordingLimit)
        let sendable = recordings.filter { $0.splitFromID == nil && $0.splitID == nil }
            .map { RecordingLimitRow($0) }
            .sorted(by: RecordingLimitRow.isCreatedBefore)
        return Set(recordings.map(\.id)).subtracting(sendable.prefix(room).map(\.id))
    }
}
