import Foundation
import GRDB

/// Which of the account's recordings play under its plan, and how many more fit. Ask it before a
/// recording plays or one is added.
public struct PlayingRecordings: Sendable, Equatable {
    /// How many recordings count toward the limit.
    public let counted: Int
    /// How many recordings play, nil when the plan sets no limit.
    public let limit: Int?
    /// How many more recordings fit, nil without a limit.
    public let room: Int?
    /// The recording in the limit's last place, nil while there is room or without a limit.
    public let lastPlaceID: String?
    /// The recordings that play under a limit, empty without one.
    private let playing: Set<String>
    /// The live recordings that do not play under a limit, empty without one.
    private let heldBack: Set<String>
    private let deleted: Set<String>
    /// Whether these are a device's recordings, which have no account to accept them.
    private let isDevice: Bool
    /// The recording the player holds, which keeps playing without a place.
    private var loaded: String?

    /// Plays everything, for a plan or recordings not read yet.
    public static let unknown = from(rows: [], limit: nil)

    /// Plays everything and offers no Split, for a device's plan or recordings not read yet.
    public static let unknownOnDevice = from(rows: [], limit: nil, countsUnaccepted: true)

    /// Judges `rows`, every recording the account holds in any order, against `limit`.
    ///
    /// - Parameter countsUnaccepted: Pass true for a device with no account, where no server accepts
    ///   a recording: every counting recording then takes a place, oldest first, and Split is off.
    public static func from(
        rows: [RecordingLimitRow], limit: Int?, countsUnaccepted: Bool = false
    ) -> PlayingRecordings {
        let counting = rows.filter(\.counts)
        let deleted = Set(rows.filter(\.isDeleted).map(\.id))
        guard let limit else {
            return PlayingRecordings(
                counted: counting.count, limit: nil, room: nil, lastPlaceID: nil, playing: [], heldBack: [],
                deleted: deleted, isDevice: countsUnaccepted)
        }
        // The server sends the limit, and a negative prefix traps.
        let places = max(0, limit)
        let order = countsUnaccepted ? RecordingLimitRow.isCreatedBefore : RecordingLimitRow.takesPlaceBefore
        let placed = counting.sorted(by: order).prefix(places)
        let playing = Set(placed.map(\.id))
            .union(rows.filter(\.playsWithoutPlace).map(\.id))
        return PlayingRecordings(
            counted: counting.count, limit: limit, room: max(0, places - counting.count),
            lastPlaceID: placed.count == places ? placed.last?.id : nil, playing: playing,
            heldBack: Set(rows.map(\.id)).subtracting(playing).subtracting(deleted), deleted: deleted,
            isDevice: countsUnaccepted)
    }

    /// Reads the plan and every recording in one transaction, and judges them at `now`.
    ///
    /// - Parameter countsUnaccepted: Pass true for the device store, which has no entitlements row:
    ///   its plan is ``Plan/forDevice(_:now:)`` and every recording counts.
    public static func fetch(_ db: Database, now: Date, countsUnaccepted: Bool = false) throws -> PlayingRecordings {
        let plan = try Plan.read(db, isDevice: countsUnaccepted, now: now)
        return from(
            rows: try RecordingLimitRow.fetchAllRecordings(db), limit: plan.recordingLimit,
            countsUnaccepted: countsUnaccepted)
    }

    /// How many held recordings a push can send: the places in `limit` that the server's recordings
    /// leave open. Unlike ``room``, the held recordings use none. Call inside the transaction that
    /// reads the batch it bounds.
    static func sendingRoom(_ db: Database, limit: Int) throws -> Int {
        let accepted = try RecordingLimitRow.fetchAllRecordings(db).count { $0.isAccepted && $0.counts }
        return max(0, limit - accepted)
    }

    /// The same recordings, with `id`, which the player holds, playing whether or not it has a place.
    /// The counts stay as they are.
    public func keeping(loaded id: String?) -> PlayingRecordings {
        var kept = self
        kept.loaded = id
        return kept
    }

    /// Whether recording `id` plays. One saved since the rows were read plays while there is room,
    /// so it never shows as held back before the next read.
    public func plays(_ id: String) -> Bool {
        guard !deleted.contains(id) else { return false }
        return id == loaded || playing.contains(id) || (room != 0 && !heldBack.contains(id))
    }

    /// Whether the plan offers to split recordings: only one without a limit does, and never a device
    /// with no account, since Split needs one. Trim goes with each recording that plays.
    public var canSplit: Bool { limit == nil && !isDevice }

    /// Whether the plan is why recording `id` does not play. Ask it before showing Premium for a
    /// recording: a deleted one does not play either, and no plan would play it.
    public func holdsBack(_ id: String) -> Bool {
        !plays(id) && !deleted.contains(id)
    }
}
