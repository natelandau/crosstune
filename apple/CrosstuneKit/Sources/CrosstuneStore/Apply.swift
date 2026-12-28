import Foundation
import GRDB

/// The server's answer to one pushed change.
public struct PushResult: Sendable {
    public enum Status: String, Sendable {
        case applied
        case stale
        case invalid
    }

    public var table: SyncTable
    public var id: String
    public var status: Status
    public var reason: String?
    public var row: JSONObject?
    /// On a tune result: the applied upsert brought back a deleted tune, so the client sends
    /// its copies of the tune's rows again. It can arrive more than once for one revival.
    public var revived: Bool
    /// On a stale user tune result: the deleted tune this edit is newer than, which the client
    /// can bring back by sending its copy of the tune again.
    public var revivableTuneID: String?

    public init(
        table: SyncTable, id: String, status: Status, reason: String? = nil, row: JSONObject? = nil,
        revived: Bool = false, revivableTuneID: String? = nil
    ) {
        self.table = table
        self.id = id
        self.status = status
        self.reason = reason
        self.row = row
        self.revived = revived
        self.revivableTuneID = revivableTuneID
    }
}

/// What applying one push batch's results did, for the push loop to report and to decide
/// whether to send another batch.
public struct PushResultsOutcome: Sendable {
    /// Upserts the server refused, so the local edit never reaches it.
    public var invalid: [InvalidChange]
    /// How many queued entries the results settled.
    public var settled: Int
    /// The recordings and scans the batch kept local, and each recording a waiting row is kept for.
    public var keptLocal: [String]
    /// The results queued changes, or released edits held back, that this push must still send.
    public var moreToSend: Bool
    /// What the push has done so far to bring back tunes, for its next batch.
    public var revivalPush: RevivalPushState
}

/// The reason a push result gives for a recording or scan a free account may not add. The
/// change stays queued, kept local until there is room or the account is Premium.
public let premiumRequiredReason = "premium required"
/// The reason a push result gives for a row whose recording the server does not have, as for
/// a loop on a recording kept local.
public let missingRecordingReason = "recording_id does not reference one of your recordings"

/// A push the server refused, so the local edit will never reach it.
public struct InvalidChange: Hashable, Sendable {
    public var table: SyncTable
    public var id: String
    public var reason: String?
}

extension StoreWriter {
    struct RowKey: Hashable {
        var table: SyncTable
        var id: String
    }

    /// What an apply needs of a queued change, without decoding its row data.
    struct PendingEntry: Decodable, FetchableRecord {
        var seq: Int64?
        var tableName: SyncTable
        var rowID: String
        var op: OutboxEntry.Operation
        var updatedAt: Timestamp
        var cascaded: [RowRef]?
        var isRevivalResend: Bool

        enum CodingKeys: String, CodingKey {
            case seq
            case tableName = "table_name"
            case rowID = "row_id"
            case op
            case updatedAt = "updated_at"
            case cascaded
            case isRevivalResend = "is_revival_resend"
        }
    }

    /// The whole outbox keyed by row. Read once per apply, inside the transaction it acts in.
    func pendingByRow() throws -> [RowKey: PendingEntry] {
        let entries = try PendingEntry.fetchAll(
            db, sql: "SELECT seq, table_name, row_id, op, updated_at, cascaded, is_revival_resend FROM outbox")
        return Dictionary(uniqueKeysWithValues: entries.map { (RowKey(table: $0.tableName, id: $0.rowID), $0) })
    }

    /// Decodes a server row for `table`, without saving it: a caller decides first whether a
    /// local write outranks it, then calls the returned closure to store it. An event row's
    /// creation time substitutes for `updated_at`, as it does on its queued insert.
    func decodeWireRow(table: SyncTable, _ row: JSONObject) throws -> (
        id: String, updatedAt: Timestamp, save: () throws -> Void
    ) {
        func decoded<Record: SyncedRecord>(
            _: Record.Type
        ) throws -> (id: String, updatedAt: Timestamp, save: () throws -> Void) {
            let record = try Record(wire: row)
            return (record.id, record.updatedAt, { try record.upsertKeepingSticky(db) })
        }
        func decodedEvent<Event: EventRecord>(_: Event.Type) throws -> (
            id: String, updatedAt: Timestamp, save: () throws -> Void
        ) {
            let event = try Event(wire: row)
            return (event.id, event.createdAt, { try event.upsert(db) })
        }
        switch table {
        case .tunes: return try decoded(Tune.self)
        case .userTunes: return try decoded(UserTune.self)
        case .lists: return try decoded(TuneList.self)
        case .listItems: return try decoded(ListItem.self)
        case .recordingLinks: return try decoded(RecordingLink.self)
        case .places: return try decoded(SavedPlace.self)
        case .recordings: return try decoded(Recording.self)
        case .scans: return try decoded(ScanRecord.self)
        case .recordingLoops: return try decoded(RecordingLoop.self)
        case .userSettings:
            let record = try UserSettings(wire: row)
            return (
                record.id, record.updatedAt,
                {
                    try record.upsertKeepingSticky(db)
                    // The person allowed it on another device.
                    if record.aiPhotosAllowed == true || record.aiTextAllowed == true {
                        try Meta.set(db, .aiReadingTurnedOff, to: false)
                    }
                }
            )
        case .entitlements: return try decoded(Entitlement.self)
        case .playEvents: return try decodedEvent(PlayEvent.self)
        case .practiceSessions: return try decodedEvent(PracticeSession.self)
        case .scanViews: return try decodedEvent(ScanView.self)
        }
    }

    /// Applies the server's answer to a batch of pushed changes: an invalid upsert is reported,
    /// an invalid event is deleted without a report, an applied or stale row overwrites the local
    /// one with the server's own (no re-enqueue, no re-stamping), and every entry that has not
    /// changed since it was sent leaves the outbox. A write queued after the batch left, or
    /// replaced meanwhile, or one that names other `cascaded` rows than the sent one, keeps its
    /// entry for the next push.
    ///
    /// A recording or scan refused with ``premiumRequiredReason`` is neither reported nor settled: its
    /// entry stays and its id is kept local until a later result for it settles. A row refused because its
    /// recording is local-only stays queued the same way, to go out with it. `keptLocal` names
    /// the recordings and scans this batch kept local, and each recording such a row waits on.
    ///
    /// A row copied from the device catalog that the server refuses with
    /// ``ownedByAnotherAccountReason`` takes a new ID and goes out again with every row below it
    /// (see ``moveCopiedRowsOwnedElsewhere(_:sent:pending:)``).
    ///
    /// A tune the results bring back sends its rows again, and a user tune edit that can bring
    /// back its tune, or that is still queued behind its tune's stale tombstone, queues the tune
    /// and stays queued (see ``applyRevivalResults(_:sent:pending:holds:push:)``). `revivalPush` carries what earlier batches of the same
    /// push did, and the outcome returns it for the next batch. Deleting a refused tune's
    /// dependents can drop scan files, so call it inside `writeDroppingFiles`.
    @discardableResult
    public func applyPushResults(
        sent: [OutboxEntry], results: [PushResult], at time: Timestamp = .now,
        revivalPush: RevivalPushState = RevivalPushState()
    ) throws -> PushResultsOutcome {
        var revivalPush = revivalPush
        var pending = try pendingByRow()
        var holds = try Self.revivalHolds(in: db)
        // Before the in-flight check below: a revival acts even when its entry changed.
        let revival = try applyRevivalResults(
            results, sent: sent, pending: &pending, holds: &holds, push: &revivalPush)
        // Before the in-flight check too: a moved row's dependents are queued again, and their own
        // refusals in this batch must not settle them.
        let moved = try moveCopiedRowsOwnedElsewhere(results, sent: sent, pending: pending)
        if moved > 0 { pending = try pendingByRow() }
        // A duplicate result for one row keeps the last, as the web's Map construction does.
        let byKey = Dictionary(
            results.map { (RowKey(table: $0.table, id: $0.id), $0) }, uniquingKeysWith: { _, latest in latest })
        var invalid: [InvalidChange] = []
        var settledSeqs: [Int64] = []
        var settled = moved
        var keptLocal: [String] = []
        var released: [String] = []
        var orphans: [(entry: OutboxEntry, result: PushResult, recordingID: String)] = []
        var keptFiled: [String: [RevivalKeptRow]] = [:]

        func settle(_ entry: OutboxEntry, _ result: PushResult) throws {
            if result.status == .invalid {
                // A refused row copied from the device catalog keeps the device catalog: its copy
                // there is the one to keep.
                let isCopied =
                    try entry.op != .delete
                    && recordCopiedRowRefused(entry.tableName, id: entry.rowID, reason: result.reason)
                if entry.tableName.isEvent {
                    // A refused event is not stored for this user, so its local copy would only
                    // ever count on this device. No edit of the musician's was lost, so it is not
                    // reported.
                    if !isCopied {
                        try db.execute(
                            sql: "DELETE FROM \(entry.tableName.rawValue) WHERE id = ?", arguments: [entry.rowID])
                    }
                } else if entry.op != .delete && !entry.isRevivalResend {
                    // The server refuses a delete only for a row it never stored, which is what a
                    // row created and deleted between pushes looks like: nothing was lost either side.
                    // A refused re-send is no edit of the musician's either.
                    invalid.append(InvalidChange(table: entry.tableName, id: entry.rowID, reason: result.reason))
                }
            }
            // A settled delete clears a refusal whatever its result: the person deleted the row on
            // purpose, and the server answers a delete of a row it never stored with `invalid`.
            if result.status != .invalid || entry.op == .delete {
                try clearCopiedRowRefusal(entry.tableName, id: entry.rowID)
            }
            if result.status != .invalid, let row = result.row {
                if let tuneID = revival.rowsKeptFiled[RowKey(table: entry.tableName, id: entry.rowID)] {
                    // Kept filed as a pull keeps it, and dropped to the server's row if the tune
                    // stays deleted.
                    let stored = try decodeWireRow(
                        table: entry.tableName, Self.refiled(row, table: entry.tableName, under: tuneID))
                    try stored.save()
                    let kept = RevivalKeptRow(
                        table: entry.tableName, id: entry.rowID, keptUpdatedAt: stored.updatedAt, pulled: row)
                    keptFiled[tuneID, default: []].append(kept)
                } else {
                    try decodeWireRow(table: entry.tableName, row).save()
                }
            }
            if let seq = entry.seq { settledSeqs.append(seq) }
            settled += 1
        }

        for entry in sent {
            let key = RowKey(table: entry.tableName, id: entry.rowID)
            guard let result = byKey[key], !revival.keepQueued.contains(key) else { continue }
            let current = pending[key]
            // Refs named after the batch left change the entry without moving its updated_at.
            // For this in-flight check alone an absent list and an empty one count as the same,
            // since no write turns one into the other at the same updated_at.
            let unchanged =
                current?.seq == entry.seq && current?.updatedAt == entry.updatedAt
                && Set(current?.cascaded ?? []) == Set(entry.cascaded ?? [])
            guard unchanged else {
                if entry.tableName == .userSettings, result.status != .invalid, let row = result.row {
                    try takeAIAnswers(from: row, answering: entry)
                }
                try advanceServerSeqIfStoredAsSent(entry, result)
                continue
            }

            if result.status == .invalid, SyncTable.fileTables.contains(entry.tableName), entry.op != .delete,
                result.reason == premiumRequiredReason
            {
                // The entry carries the row in a later push. Not counted as settled, since it
                // stays in the outbox.
                keptLocal.append(entry.rowID)
                continue
            }
            if result.status == .invalid, entry.op != .delete, result.reason == missingRecordingReason,
                let recordingID = entry.recordingID
            {
                // Judged once the whole batch is read, since its recording's result may come later.
                orphans.append((entry, result, recordingID))
                continue
            }
            if SyncTable.fileTables.contains(entry.tableName) { released.append(entry.rowID) }
            try settle(entry, result)
        }

        let stillLocalOnly = try Self.localOnlyRows(in: db).union(keptLocal).subtracting(released)
        // A recording a waiting row is held for is reported too, so the push skips its rows.
        var reportedKeptLocal = keptLocal
        var reportedIDs = Set(keptLocal)
        for orphan in orphans {
            if stillLocalOnly.contains(orphan.recordingID) {
                if reportedIDs.insert(orphan.recordingID).inserted { reportedKeptLocal.append(orphan.recordingID) }
            } else {
                try settle(orphan.entry, orphan.result)
            }
        }

        try OutboxEntry.deleteAll(db, keys: settledSeqs)
        try releaseLocalOnlyRows(released)
        try addLocalOnlyRows(keptLocal)
        if !invalid.isEmpty {
            let priorCount = try meta(.invalidChanges, as: Int.self) ?? 0
            try setMeta(.invalidChanges, to: priorCount + invalid.count)
        }
        // A tune queued again to come back is not refused by its older edit's stale result.
        let unrefusedResults = results.filter {
            !($0.table == .tunes && revival.tunesRequeuedForQueuedUserTuneEdits.contains($0.id))
        }
        let settledSeqSet = Set(settledSeqs)
        let pendingAfterSettle = pending.filter { entry in entry.value.seq.map { !settledSeqSet.contains($0) } ?? true }
        try settleRevivalHolds(
            after: unrefusedResults, keptFiled: keptFiled, at: time, pending: pendingAfterSettle, holds: holds,
            push: &revivalPush)
        return PushResultsOutcome(
            invalid: invalid, settled: settled, keptLocal: reportedKeptLocal,
            moreToSend: revival.moreToSend || moved > 0,
            revivalPush: revivalPush)
    }

    /// Takes the server's `server_seq` for a row edited again while its change was in flight,
    /// when the server stored exactly what was sent, at the time it was sent. The newer local
    /// edit and its queued change stay. Without this, the next push names a version older than
    /// the one the musician saw, and the server keeps a value that edit clears.
    private func advanceServerSeqIfStoredAsSent(_ entry: OutboxEntry, _ result: PushResult) throws {
        guard result.status == .applied, entry.op == .upsert, let sent = entry.data, let row = result.row,
            case .integer(let serverSeq) = row["server_seq"],
            case .string(let storedUpdatedAt) = row["updated_at"], Timestamp(iso: storedUpdatedAt) == entry.updatedAt,
            sent.allSatisfy({ key, value in row[key].map { Self.sameStoredValue(value, $0) } ?? false })
        else { return }
        // A pull during the push may already have brought a newer version.
        try db.execute(
            sql: """
                UPDATE \(entry.tableName.rawValue) SET server_seq = ?
                WHERE id = ? AND (server_seq IS NULL OR server_seq < ?)
                """,
            arguments: [serverSeq, entry.rowID, serverSeq])
    }

    /// Takes the answers about AI from the server's settings row while a newer change of the row
    /// waits here. That change holds only the answers the person gave here since, so any other one
    /// is the server's to say. Without this, a no from another device stays unknown here.
    ///
    /// - Parameter sent: The pushed change that the row answers. An answer it carried is settled, so
    ///   the change that waits no longer holds it unless the person gave another one meanwhile.
    private func takeAIAnswers(from wire: JSONObject, answering sent: OutboxEntry? = nil) throws {
        let server = try UserSettings(wire: wire)
        // A pull during the push may already have brought a newer version.
        guard var stored = try UserSettings.fetchOne(db, key: server.id), server.serverSeq >= stored.serverSeq
        else { return }
        if let sentAnswers = sent?.data {
            let waiting = try Outbox.entry(db, table: .userSettings, rowID: server.id)?.data
            let settled = UserSettings.pushedOnlyWhenChanged.filter { field in
                sentAnswers[field] != nil && waiting?[field] == sentAnswers[field]
            }
            try leaveOutOfPush(settled, of: UserSettings.self, id: server.id)
        }
        let waiting = try waitingChanges(of: UserSettings.self, id: server.id)
        let taken = UserSettings.aiAnswers.filter { !waiting.contains($0.rawValue) && wire[$0.rawValue] != nil }
        if taken.contains(.aiPhotosAllowed) { stored.aiPhotosAllowed = server.aiPhotosAllowed }
        if taken.contains(.aiTextAllowed) { stored.aiTextAllowed = server.aiTextAllowed }
        try stored.update(db, columns: taken)
        if taken.contains(where: { wire[$0.rawValue] == .bool(true) }) {
            try Meta.set(db, .aiReadingTurnedOff, to: false)
        }
    }

    /// Whether the server's copy of a field holds the value sent. The server writes timestamps
    /// with more digits and may write a whole number as a decimal, so those compare by value.
    static func sameStoredValue(_ sent: JSONValue, _ stored: JSONValue) -> Bool {
        switch (sent, stored) {
        case (.string(let a), .string(let b)):
            if a == b { return true }
            guard let sentAt = Timestamp(iso: a), let storedAt = Timestamp(iso: b) else { return false }
            return sentAt == storedAt
        case (.integer(let a), .number(let b)), (.number(let b), .integer(let a)):
            return Double(a) == b
        case (.array(let a), .array(let b)):
            return a.count == b.count && zip(a, b).allSatisfy { sameStoredValue($0, $1) }
        case (.object(let a), .object(let b)):
            return a.count == b.count
                && a.allSatisfy { key, value in b[key].map { sameStoredValue(value, $0) } ?? false }
        default:
            return sent == stored
        }
    }

    /// Applies one page of pulled rows: a row with no newer local write pending overwrites the
    /// local one with the server's (no re-enqueue, no re-stamping), and the cursor advances to
    /// `nextSince` regardless. A settings row with one still gives its answers about AI (see
    /// ``takeAIAnswers(from:answering:)``). A pending upsert it overwrites is dropped, since the pull carries
    /// what that upsert would have pushed. A pending delete, or a pending upsert that names rows
    /// in `cascaded`, always stays queued for the server to judge: it carries rows tombstoned
    /// locally that only the server's answer to it restores. While a queued edit brings back a
    /// tune the pull deletes, the tune's rows stay live (see ``heldTuneIDsForPull(_:pending:holds:)``),
    /// and the hold is stored with the page, or released once no such edit is left.
    public func applyPullPage(rows: [(SyncTable, JSONObject)], nextSince: Int64) throws {
        var pending = try pendingByRow()
        let holds = try Self.revivalHolds(in: db)
        let held = try heldTuneIDsForPull(rows, pending: pending, holds: holds)
        var keptRows: [String: [RevivalKeptRow]] = [:]
        var supersededSeqs: [Int64] = []
        var supersededHolds: [String] = []

        for (table, wire) in rows {
            var pulled = try decodeWireRow(table: table, wire)
            let key = RowKey(table: table, id: pulled.id)
            if let entry = pending[key], entry.updatedAt > pulled.updatedAt {
                if table == .userSettings { try takeAIAnswers(from: wire) }
                continue
            }
            if !held.isEmpty,
                let kept = try rowKeptForRevival(
                    table, id: pulled.id, wire, pulledUpdatedAt: pulled.updatedAt, held: held)
            {
                keptRows[kept.tuneID, default: []].append(kept.row)
                guard let refiled = kept.refiledRow else { continue }
                pulled = try decodeWireRow(table: table, refiled)
            }
            try pulled.save()
            if let entry = pending[key], entry.op != .delete, entry.cascaded?.isEmpty ?? true, let seq = entry.seq {
                supersededSeqs.append(seq)
                if SyncTable.fileTables.contains(table) { supersededHolds.append(pulled.id) }
                pending.removeValue(forKey: key)
            }
        }

        try OutboxEntry.deleteAll(db, keys: supersededSeqs)
        try releaseLocalOnlyRows(supersededHolds)
        try storePullRevivalHolds(held: held, keptRows: keptRows, pending: pending, holds: holds)
        try setMeta(.pullCursor, to: nextSince)
    }

    /// Applies one page of the history pull: each row overwrites any local copy, since the
    /// server's copy adds only its `server_seq`, and the cursor advances to `nextSince`. A row from a
    /// table this build does not know is skipped, so the cursor still moves past it.
    public func applyEventsPage(rows: [(table: String, row: JSONObject)], nextSince: Int64) throws {
        for (table, row) in rows {
            switch table {
            case SyncTable.playEvents.rawValue: try PlayEvent(wire: row).upsert(db)
            case SyncTable.practiceSessions.rawValue: try PracticeSession(wire: row).upsert(db)
            case SyncTable.scanViews.rawValue: try ScanView(wire: row).upsert(db)
            case StatusChange.databaseTableName: try StatusChange(wire: row).upsert(db)
            default: continue
            }
        }
        try setMeta(.eventsCursor, to: nextSince)
    }
}

extension OutboxEntry {
    /// The recording a queued row of a ``SyncTable/recordingDependents`` table names, if any.
    var recordingID: String? {
        guard SyncTable.recordingDependents.contains(tableName),
            case .string(let id) = data?[RecordingLoop.CodingKeys.recordingID.rawValue]
        else { return nil }
        return id
    }
}

extension SyncedRecord {
    /// Upserts the row, keeping the stored value of each of ``stickyColumns`` it leaves null.
    fileprivate func upsertKeepingSticky(_ db: Database) throws {
        guard !Self.stickyColumns.isEmpty else { return try upsert(db) }
        _ = try upsertAndFetch(db) { excluded in
            Self.stickyColumns.map { name in Column(name).set(to: excluded[Column(name)] ?? Column(name)) }
        }
    }
}
