import CrosstuneVocabulary
import GRDB

/// A tune this device keeps live through pulls while a queued edit that brings it back waits,
/// with the rows pulls kept for it. Stored under ``MetaKey/revivalHolds``.
struct RevivalHold: Codable, Hashable {
    var tuneID: String
    var keptRows: [RevivalKeptRow]

    enum CodingKeys: String, CodingKey {
        case tuneID = "tune_id"
        case keptRows = "kept_rows"
    }

    /// Keeps each of `rows` in place of any row of the same table and id kept before. Call when a
    /// pull or a push result keeps a newer copy of a held tune's row.
    mutating func merge(_ rows: [RevivalKeptRow]) {
        for kept in rows {
            keptRows.removeAll { $0.table == kept.table && $0.id == kept.id }
            keptRows.append(kept)
        }
    }
}

/// A row a pull kept for a held tune instead of storing what it pulled. Releasing the hold
/// without a revival stores `pulled`, the server's state, but only while the local row still
/// carries `keptUpdatedAt`: a newer pulled or local write since then wins.
struct RevivalKeptRow: Codable, Hashable {
    var table: SyncTable
    var id: String
    var keptUpdatedAt: Timestamp
    var pulled: JSONObject

    enum CodingKeys: String, CodingKey {
        case table, id, pulled
        case keptUpdatedAt = "kept_updated_at"
    }
}

/// What one push, across its batches, has done to bring back tunes from user tune edits: the
/// tunes it queued again, the user tune edits it holds back, by tune, until that tune's result
/// arrives, and the held tunes the server refused. Holding them back sends the tune first even
/// when a batch limit splits them, and queuing each tune at most once per push keeps a refused
/// tune from looping.
public struct RevivalPushState: Sendable {
    var requeuedTuneIDs: Set<String> = []
    var heldBackUserTuneIDs: [String: Set<String>] = [:]
    /// Held tunes a result of this push refused and no later result brought back. The refusal
    /// can come back a batch ahead of the result that settles the last reviving edit, and the
    /// tune is deleted only once that edit settles.
    var refusedTuneIDs: Set<String> = []

    public init() {}

    /// The user tune edits to leave out of the push's next batches.
    public var heldBackRows: Set<RowRef> {
        Set(heldBackUserTuneIDs.values.joined().map { RowRef(table: .userTunes, id: $0) })
    }
}

/// A tune result brought a tune back with no row, and the batch it answers sent no change of
/// that tune to take the revival's time from.
struct RevivedTuneChangeMissing: Error, CustomStringConvertible {
    let tuneID: String

    var description: String {
        "expected a sent change of tune \(tuneID) to match its revived result, found none"
    }
}

/// What acting on a push's revival signals did before the results settle.
struct RevivalResultsOutcome {
    /// The rows whose queued entries stay queued instead of settling.
    var keepQueued: Set<StoreWriter.RowKey>
    /// Whether it queued changes, or released held-back edits, that the push must still send.
    var moreToSend: Bool
    /// The tunes queued again because a queued user tune edit can bring them back, so their
    /// refusal in this batch does not count.
    var tunesRequeuedForQueuedUserTuneEdits: Set<String>
    /// The rows these results return unfiled, and no newer than the local ones, from a tune held
    /// after them, with that tune. Each is stored filed and kept, as a pull keeps it.
    var rowsKeptFiled: [StoreWriter.RowKey: String]
}

/// The rows the server returns live and unfiled while the local copy is filed under a tune.
private struct RowsReturnedUnfiled {
    /// Those no newer than the local copy, with its tune. Each stays filed under that tune while
    /// the tune is held, or goes again when it comes back.
    var keepingFiling: [StoreWriter.RowKey: String] = [:]
    /// Those newer than the local copy. Each is stored as returned and never goes again with a
    /// revived tune.
    var byNewerWrite: Set<StoreWriter.RowKey> = []
}

/// What a pull does with one pulled row of a held tune: skip it, or store `refiledRow` in its
/// place.
struct RevivalKeep {
    var tuneID: String
    var row: RevivalKeptRow
    /// The pulled row with the held tune's id in place of a cleared `tune_id`, or nil to skip the
    /// row.
    var refiledRow: JSONObject?
}

extension StoreWriter {
    /// The tunes held live through pulls. Call to learn which tunes a pull page or a push
    /// result must treat as waiting for a revival.
    static func revivalHeldTuneIDs(in db: Database) throws -> Set<String> {
        Set(try revivalHolds(in: db).map(\.tuneID))
    }

    /// Holds `tuneIDs` live through pulls, with no rows kept yet. Call when a queued edit is known
    /// to bring back a tune the server deleted, so pulls keep its rows until the edit's result.
    func holdForRevival(_ tuneIDs: some Sequence<String>) throws {
        let holds = try Self.revivalHolds(in: db)
        let next = Self.holds(holds, adding: tuneIDs)
        if next != holds { try setRevivalHolds(next) }
    }

    /// Stops holding `tuneIDs` and forgets the rows kept for them, leaving every row as it is.
    /// Call when the hold no longer matters, such as when this device deletes the tune.
    public func clearRevivalHolds(_ tuneIDs: some Sequence<String>) throws {
        let cleared = Set(tuneIDs)
        guard !cleared.isEmpty else { return }
        let holds = try Self.revivalHolds(in: db)
        let left = holds.filter { !cleared.contains($0.tuneID) }
        if left.count != holds.count { try setRevivalHolds(left) }
    }

    /// `holds` with a hold, keeping no rows yet, for each of `tuneIDs` not held, sorted by tune
    /// when any is added.
    private static func holds(_ holds: [RevivalHold], adding tuneIDs: some Sequence<String>) -> [RevivalHold] {
        let held = Set(holds.map(\.tuneID))
        let added = Set(tuneIDs).subtracting(held).sorted().map { RevivalHold(tuneID: $0, keptRows: []) }
        return added.isEmpty ? holds : (holds + added).sorted { $0.tuneID < $1.tuneID }
    }

    /// Acts on the revival signals in one push batch's results, before they settle. A tune the
    /// server brought back, or a held tune whose result leaves it live, sends its rows again,
    /// stamped with the time it came back (see ``revivalStamp(of:sent:)``);
    /// a user tune edit that can bring back its tune queues the local tune once per push,
    /// stamped with the edit's time, and holds the tune, as does a tune refused with its
    /// tombstone while such an edit is still queued (see
    /// ``reviveForQueuedUserTuneEdits(_:pending:push:)``). Runs whether or not a row's queued
    /// change changed while the push was in flight, since the server acted on what was sent.
    /// Call inside the push results' transaction, before the entries settle, then
    /// ``settleRevivalHolds(after:keptFiled:at:pending:holds:push:)`` once they have.
    ///
    /// `pending` is the outbox as the results find it, and is read again when this queues a
    /// change. `holds` are the stored holds, and come back as this leaves them.
    ///
    /// - Throws: ``RevivedTuneChangeMissing`` when a revived tune's result carries no row and
    ///   `sent` holds no change of the tune.
    func applyRevivalResults(
        _ results: [PushResult], sent: [OutboxEntry], pending: inout [RowKey: PendingEntry],
        holds: inout [RevivalHold], push: inout RevivalPushState
    ) throws -> RevivalResultsOutcome {
        var outcome = RevivalResultsOutcome(
            keepQueued: [], moreToSend: false, tunesRequeuedForQueuedUserTuneEdits: [], rowsKeptFiled: [:])
        var queuedChanges = false
        let held = Set(holds.map(\.tuneID))
        // An unfiled row is kept filed only under a tune held or revived here, which takes a held
        // tune, a tune result, or a stale user tune edit that can bring back its tune.
        let canHold =
            !held.isEmpty
            || results.contains { result in
                result.table == .tunes
                    || (result.table == .userTunes && result.status == .stale && result.revivableTuneID != nil)
            }
        // Read before any result applies, since the order of results is not fixed.
        var unfiled =
            canHold
            ? try rowsReturnedUnfiled(
                results.compactMap { result in result.row.map { (result.table, result.id, $0) } })
            : RowsReturnedUnfiled()
        // A duplicate result for one row keeps the last, as the settle does.
        var tuneResults: [String: PushResult] = [:]
        var tuneIDsInOrder: [String] = []
        for result in results where result.table == .tunes {
            if tuneResults.updateValue(result, forKey: result.id) == nil { tuneIDsInOrder.append(result.id) }
            if push.heldBackUserTuneIDs.removeValue(forKey: result.id) != nil { outcome.moreToSend = true }
        }

        var revived: [String] = []
        for tuneID in tuneIDsInOrder {
            guard let result = tuneResults[tuneID], result.bringsBackTune(held: held.contains(tuneID)) else { continue }
            // A row this batch unfiled from the tune goes again although its own entry is queued,
            // since the server already answered that entry; a newer edit stays queued.
            let refiled = unfiled.keepingFiling.filter { $0.value == tuneID }.map(\.key)
            for key in refiled { unfiled.keepingFiling.removeValue(forKey: key) }
            let answered = try Set(refiled.filter { try isStillTheSentEntry($0.table, id: $0.id, sent: sent) })
            if try Tune.fetchOne(db, key: tuneID)?.deletedAt == nil,
                try resendDependents(
                    of: .tunes, id: tuneID, at: try revivalStamp(of: result, sent: sent), answered: answered,
                    leavingOut: unfiled.byNewerWrite) > 0
            {
                outcome.moreToSend = true
                queuedChanges = true
            }
            revived.append(tuneID)
        }

        // `pending` predates the re-sends above, which is safe: the checks below read only tune
        // and user tune entries, and a re-send never replaces one that is the musician's own.
        var newlyHeld: [String] = []
        for tuneID in tuneIDsInOrder {
            guard let result = tuneResults[tuneID],
                try reviveForQueuedUserTuneEdits(result, pending: pending, push: &push)
            else { continue }
            outcome.tunesRequeuedForQueuedUserTuneEdits.insert(tuneID)
            outcome.keepQueued.insert(RowKey(table: .tunes, id: tuneID))
            outcome.moreToSend = true
            queuedChanges = true
            newlyHeld.append(tuneID)
        }

        for result in results where result.table == .userTunes && result.status == .stale {
            let key = RowKey(table: .userTunes, id: result.id)
            // A revival's re-send never starts another revival: it settles stale as refused.
            guard let tuneID = result.revivableTuneID, isRevivingUpsert(pending[key], newerThan: nil) else {
                continue
            }
            if outcome.tunesRequeuedForQueuedUserTuneEdits.contains(tuneID) {
                outcome.keepQueued.insert(key)
                continue
            }
            if let tuneResult = tuneResults[tuneID] {
                // The tune went in the same batch: back on the server, the edit goes out again
                // behind it; refused, the tune cannot come back and the edit settles stale.
                if tuneResult.leavesTuneLive { outcome.keepQueued.insert(key) }
                continue
            }
            guard let tune = try Tune.fetchOne(db, key: tuneID), tune.deletedAt == nil else { continue }
            let requeued = push.requeuedTuneIDs.contains(tuneID)
            // Queued again and answered earlier in this push without coming back: the edit settles.
            if requeued && push.heldBackUserTuneIDs[tuneID] == nil { continue }
            if !requeued {
                let edits = try revivingUserTuneEdits(of: tuneID, in: pending, newerThan: nil)
                guard let stamp = newestOwnUserTuneEditStamp(of: edits, in: pending) else { continue }
                try put(tune, at: stamp)
                push.requeuedTuneIDs.insert(tuneID)
                outcome.moreToSend = true
                queuedChanges = true
                newlyHeld.append(tuneID)
            }
            push.heldBackUserTuneIDs[tuneID, default: []].insert(result.id)
            outcome.keepQueued.insert(key)
        }

        let revivedIDs = Set(revived)
        let next = Self.holds(holds.filter { !revivedIDs.contains($0.tuneID) }, adding: newlyHeld)
        if next != holds {
            try setRevivalHolds(next)
            holds = next
        }
        let heldNow = Set(holds.map(\.tuneID))
        outcome.rowsKeptFiled = unfiled.keepingFiling.filter { heldNow.contains($0.value) }
        if queuedChanges { pending = try pendingByRow() }
        return outcome
    }

    /// The column that files a row under a tune, by table, for each table whose rows a tune's
    /// delete unfiles instead of deleting.
    static let tuneFilingColumns: [SyncTable: String] = Dictionary(
        uniqueKeysWithValues: Vocabulary.cascadeEdges.compactMap { edge in
            guard edge.parent == SyncTable.tunes.rawValue, edge.action == .unfile,
                let table = SyncTable(rawValue: edge.child)
            else { return nil }
            return (table, edge.column)
        })

    /// Finds each of `rows` that a tune's delete unfiles and that comes back live and unfiled
    /// while the local copy is filed under a tune, and decides whether it keeps that filing. Call
    /// before the rows are stored, for a pulled row or a batch of push results.
    ///
    /// A tune's delete unfiles a row without moving its `updated_at`, so a row no newer than the
    /// local copy keeps the filing. A newer one is a later write, whatever it changed.
    private func rowsReturnedUnfiled(
        _ rows: [(table: SyncTable, id: String, row: JSONObject)]
    ) throws -> RowsReturnedUnfiled {
        var returnedByTable: [SyncTable: (column: String, rows: [String: JSONObject])] = [:]
        for (table, id, row) in rows {
            guard let column = Self.tuneFilingColumns[table], row.isLive, row[column] ?? .null == .null else {
                continue
            }
            returnedByTable[table, default: (column, [:])].rows[id] = row
        }
        var unfiled = RowsReturnedUnfiled()
        for (table, returned) in returnedByTable {
            let filings = try storedFilings(
                Self.cascadeRecordType(table), column: returned.column, ids: Set(returned.rows.keys))
            for (id, filing) in filings {
                guard let row = returned.rows[id] else { continue }
                let key = RowKey(table: table, id: id)
                if try decodeWireRow(table: table, row).updatedAt > filing.updatedAt {
                    unfiled.byNewerWrite.insert(key)
                } else {
                    unfiled.keepingFiling[key] = filing.tuneID
                }
            }
        }
        return unfiled
    }

    /// `row` filed under `tuneID` again, for a row of a table in ``tuneFilingColumns``.
    static func refiled(_ row: JSONObject, table: SyncTable, under tuneID: String) -> JSONObject {
        guard let column = tuneFilingColumns[table] else { return row }
        var refiled = row
        refiled[column] = .string(tuneID)
        return refiled
    }

    /// Whether the row's queued entry is still the one `sent` carried, unchanged in flight.
    private func isStillTheSentEntry(_ table: SyncTable, id: String, sent: [OutboxEntry]) throws -> Bool {
        guard let current = try Outbox.entry(db, table: table, rowID: id) else { return false }
        return sent.contains { entry in
            entry.tableName == table && entry.rowID == id && entry.seq == current.seq
                && entry.updatedAt == current.updatedAt
        }
    }

    /// Queues the local tune again when its own older edit came back stale with the server's
    /// tombstone while a user tune edit newer than that delete is still queued, stamped with
    /// the newest such edit's time so a newer tune delete from another device still wins. That
    /// edit makes the server name the tune as one this device can bring back, in whichever batch
    /// of the push it goes, so the tombstone is never stored. Runs before the result settles,
    /// so the local tune is still the copy from before the push. Holds back the tune's queued
    /// user tune edits until the tune's next result, so the tune goes first. Returns whether it
    /// queued the tune.
    private func reviveForQueuedUserTuneEdits(
        _ result: PushResult, pending: [RowKey: PendingEntry], push: inout RevivalPushState
    ) throws -> Bool {
        guard result.status == .stale, let row = result.row, !row.isLive,
            !push.requeuedTuneIDs.contains(result.id),
            let tune = try Tune.fetchOne(db, key: result.id), tune.deletedAt == nil
        else { return false }
        let deletedAt = try Tune(wire: row).updatedAt
        let edits = try revivingUserTuneEdits(of: result.id, in: pending, newerThan: deletedAt)
        guard let stamp = newestOwnUserTuneEditStamp(of: edits, in: pending) else { return false }
        try put(tune, at: stamp)
        push.requeuedTuneIDs.insert(result.id)
        push.refusedTuneIDs.remove(result.id)
        push.heldBackUserTuneIDs[result.id] = Set(edits)
        return true
    }

    /// Finishes the holds once a push batch's results are stored. A row a result confirms live
    /// on the server is no longer a kept copy. A held tune with no reviving edit left is
    /// released: refused in this push, the tune and its dependents are deleted and its
    /// recordings unfiled locally at `time`, as the server's cascade left them; otherwise, such as when
    /// the tune was already live, its unconfirmed kept rows drop to the server's state. Call
    /// inside the push results' transaction, after their entries settle, which can drop files,
    /// so inside `writeDroppingFiles`.
    ///
    /// `keptFiled` holds, by tune, the rows the batch stored filed instead of as returned. Each
    /// is a kept copy although its own result confirms it. `pending` is the outbox once the
    /// entries settle, and `holds` the stored holds.
    func settleRevivalHolds(
        after results: [PushResult], keptFiled: [String: [RevivalKeptRow]], at time: Timestamp,
        pending: [RowKey: PendingEntry], holds: [RevivalHold], push: inout RevivalPushState
    ) throws {
        let stored = holds
        guard !stored.isEmpty else { return }
        let confirmed = try rowsConfirmedLive(by: results)
        let heldIDs = Set(stored.map(\.tuneID))
        for result in results where result.table == .tunes && heldIDs.contains(result.id) {
            if result.status == .invalid || (result.status != .applied && !result.returnsLiveRow) {
                push.refusedTuneIDs.insert(result.id)
            }
        }
        push.refusedTuneIDs.subtract(confirmed.filter { $0.table == .tunes }.map(\.id))
        var left: [RevivalHold] = []
        var deletedRefusedTune = false
        for var hold in stored {
            hold.keptRows.removeAll { confirmed.contains(RowKey(table: $0.table, id: $0.id)) }
            hold.merge(keptFiled[hold.tuneID] ?? [])
            if push.refusedTuneIDs.contains(hold.tuneID),
                try !hasRevivingUpsert(of: hold.tuneID, in: pending, newerThan: nil)
            {
                // A hold seeded from a user tune result keeps no rows, so the dependents go by the
                // cascade graph, as the server's cascade deleted them, not by the kept rows.
                // `confirmed` can be ignored: the server refuses a dependent's upsert under a
                // deleted tune, so no dependent in this batch came back live. A row with the
                // musician's own queued change keeps it: its own push result settles it.
                let ownChanges = Set(
                    pending.values.filter { !$0.isRevivalResend }.map { RowRef(table: $0.tableName, id: $0.rowID) })
                let dependents = try deleteDependents(
                    of: .tunes, id: hold.tuneID, at: time, keeping: ownChanges)
                try dropLocalState(ofDeleted: dependents.tombstoned)
                try releaseLocalOnlyHolds(of: dependents.deleted)
                // A pull can skip the tune's tombstone behind the refused edit, and an invalid
                // result carries no row, so the tune itself may still be live here.
                try tombstone(Tune.self, id: hold.tuneID, at: time, enqueueDelete: false)
                push.refusedTuneIDs.remove(hold.tuneID)
                deletedRefusedTune = true
            } else {
                left.append(hold)
            }
        }
        if left != stored { try setRevivalHolds(left) }
        try releaseRevivalHoldsWithoutRevivingEdit(
            left, pending: deletedRefusedTune ? try pendingByRow() : pending)
    }

    /// The rows `results` leave live on the server: every applied row, and any row a result
    /// returns live. A user tune counts for its tune too, since the server keeps a live user
    /// tune only under a live tune.
    private func rowsConfirmedLive(by results: [PushResult]) throws -> Set<RowKey> {
        var confirmed: Set<RowKey> = []
        for result in results {
            guard result.status == .applied || result.returnsLiveRow else { continue }
            confirmed.insert(RowKey(table: result.table, id: result.id))
            guard result.table == .userTunes else { continue }
            let tuneID: String? =
                if case .string(let id)? = result.row?["tune_id"] {
                    id
                } else {
                    try UserTune.fetchOne(db, key: result.id)?.tuneID
                }
            if let tuneID { confirmed.insert(RowKey(table: .tunes, id: tuneID)) }
        }
        return confirmed
    }

    /// The time a tune came back at: its result row's `updated_at`, or else that of the tune
    /// change that was sent, never a newer edit queued while the push was in flight. Re-sends
    /// carry it instead of the current time, so a newer tune delete from a third device wins in
    /// either push order and edits made after the revival are not overwritten.
    ///
    /// - Throws: ``RevivedTuneChangeMissing`` when the result carries no row and `sent` holds no
    ///   change of the tune.
    private func revivalStamp(of result: PushResult, sent: [OutboxEntry]) throws -> Timestamp {
        if let row = result.row { return try Tune(wire: row).updatedAt }
        guard let change = sent.first(where: { $0.tableName == .tunes && $0.rowID == result.id }) else {
            throw RevivedTuneChangeMissing(tuneID: result.id)
        }
        return change.updatedAt
    }

    /// Queues an upsert at `time`, or just past the row's own stamp when that is not earlier,
    /// marked as a revival's re-send, of each live row below `table`'s row `id` that a tune
    /// delete removes or unfiles, in the order the cascade edges list their child tables, a
    /// row's own children right after it, rows of one table by id. Scans are left out: the
    /// server never brings them back with a revived tune. A row with the musician's own change
    /// queued keeps that entry. Returns how many rows it queued.
    /// A row in `answered` goes again even with its own entry queued, and a row in `leftOut` never
    /// does, even with an earlier re-send queued.
    private func resendDependents(
        of table: SyncTable, id: String, at time: Timestamp, answered: Set<RowKey>, leavingOut leftOut: Set<RowKey>
    ) throws -> Int {
        var queued = 0
        for edge in Vocabulary.cascadeEdges
        where edge.parent == table.rawValue && edge.child != SyncTable.scans.rawValue {
            guard let childTable = SyncTable(rawValue: edge.child) else {
                throw CascadeTableUnsupported(table: edge.child)
            }
            let childType = try Self.cascadeRecordType(childTable)
            let children = try putLiveChildren(
                childType, column: edge.column, parentID: id, at: time,
                answered: answered, leavingOut: leftOut)
            queued += children.queued
            // An unfiled row keeps its own dependents, so only a deleted one's are sent again.
            guard edge.action == .delete else { continue }
            for childID in children.ids {
                queued += try resendDependents(
                    of: childTable, id: childID, at: time, answered: answered, leavingOut: leftOut)
            }
        }
        return queued
    }

    /// Queues a re-send of each live child of `parentID`, but for a child with the musician's
    /// own change queued and not in `answered`, and for a child in `leftOut`. Returns every live
    /// child's id and how many it queued.
    private func putLiveChildren<Record: SyncedRecord>(
        _: Record.Type, column: String, parentID: String, at time: Timestamp, answered: Set<RowKey>,
        leavingOut leftOut: Set<RowKey>
    ) throws -> (ids: [String], queued: Int) {
        let children = try Record.filter(Column(column) == parentID && Column("deleted_at") == nil)
            .order(Column("id")).fetchAll(db)
        var queued = 0
        for child in children {
            let key = RowKey(table: Record.table, id: child.id)
            // A new re-send would replace the entry the server answered, and its result would not
            // be stored.
            if leftOut.contains(key) { continue }
            // The musician's own queued change keeps its entry and its own stamp. The server's
            // cascade keeps each dependent's own updated_at, so the edit still applies once its
            // parent is back, and a user tune's edit is what can bring the tune back.
            if !answered.contains(key), let entry = try Outbox.entry(db, table: Record.table, rowID: child.id),
                !entry.isRevivalResend
            {
                continue
            }
            try put(child, at: time, isRevivalResend: true)
            queued += 1
        }
        return (children.map(\.id), queued)
    }

    /// Finds the tunes a pull page must keep live: those already held, plus each tune whose
    /// pulled tombstone is older than a queued upsert of the tune or of one of its user tunes.
    /// That upsert brings the tune back on the server, so the dependents the delete removed must
    /// survive until the client sends them again. A held tune whose pulled tombstone is newer
    /// than every such upsert is left out: no queued edit can bring it back. Call inside the pull
    /// page's transaction, with its outbox.
    func heldTuneIDsForPull(
        _ rows: [(SyncTable, JSONObject)], pending: [RowKey: PendingEntry], holds: [RevivalHold]
    ) throws -> Set<String> {
        var held = Set(holds.map(\.tuneID))
        for (table, wire) in rows where table == .tunes && !wire.isLive {
            let tune = try Tune(wire: wire)
            if try hasRevivingUpsert(of: tune.id, in: pending, newerThan: tune.updatedAt) {
                held.insert(tune.id)
            } else {
                held.remove(tune.id)
            }
        }
        return held
    }

    /// Decides what a pull does with a row of a `held` tune, or returns nil to store the row as
    /// pulled. A held tune keeps its tune, user tunes, links, and list entries live, and its live
    /// unfiled rows, such as recordings, stay filed under it unless the pulled row is newer than
    /// the local one. A scan's or a recording's tombstone applies, since a revival never brings
    /// either back.
    func rowKeptForRevival(
        _ table: SyncTable, id: String, _ wire: JSONObject, pulledUpdatedAt: Timestamp, held: Set<String>
    ) throws -> RevivalKeep? {
        if Self.tuneFilingColumns[table] != nil {
            let unfiled = try rowsReturnedUnfiled([(table, id, wire)])
            guard let tuneID = unfiled.keepingFiling[RowKey(table: table, id: id)], held.contains(tuneID) else {
                return nil
            }
            let kept = RevivalKeptRow(table: table, id: id, keptUpdatedAt: pulledUpdatedAt, pulled: wire)
            return RevivalKeep(
                tuneID: tuneID, row: kept, refiledRow: Self.refiled(wire, table: table, under: tuneID))
        }
        guard !wire.isLive, let tuneID = try localTuneID(of: table, id: id), held.contains(tuneID),
            let localUpdatedAt = try storedValue(
                Self.cascadeRecordType(table), column: "updated_at", id: id, as: Timestamp.self)
        else { return nil }
        let kept = RevivalKeptRow(table: table, id: id, keptUpdatedAt: localUpdatedAt, pulled: wire)
        return RevivalKeep(tuneID: tuneID, row: kept, refiledRow: nil)
    }

    /// Stores the holds a pull page leaves: `held` with the rows the page kept for each, merged
    /// with the rows earlier pages kept. A stored hold the page left out of `held` is released,
    /// then every hold with no reviving edit left is released too. Call inside the pull page's
    /// transaction, after its rows and outbox are written, with that outbox as `pending` and the
    /// holds stored before the page.
    func storePullRevivalHolds(
        held: Set<String>, keptRows: [String: [RevivalKeptRow]], pending: [RowKey: PendingEntry],
        holds stored: [RevivalHold]
    ) throws {
        guard !stored.isEmpty || !held.isEmpty else { return }
        let storedByTune = Dictionary(uniqueKeysWithValues: stored.map { ($0.tuneID, $0.keptRows) })
        let next = held.sorted().map { tuneID in
            var hold = RevivalHold(tuneID: tuneID, keptRows: storedByTune[tuneID] ?? [])
            hold.merge(keptRows[tuneID] ?? [])
            return hold
        }
        let removedQueuedEntry = try dropKeptRows(of: stored.filter { !held.contains($0.tuneID) })
        if next != stored { try setRevivalHolds(next) }
        try releaseRevivalHoldsWithoutRevivingEdit(next, pending: removedQueuedEntry ? try pendingByRow() : pending)
    }

    /// Releases every hold with no queued upsert of its tune or of one of the tune's user tunes
    /// left, and drops the rows kept for it to the server's state. A kept row this device no
    /// longer holds unchanged stays as it is: a newer pulled row, such as another device's revival
    /// of the tune, or a newer local edit replaced it. Call after a write that can settle or drop
    /// a reviving edit, such as a pull page or a push's results, in that write's transaction.
    func releaseRevivalHoldsWithoutRevivingEdit() throws {
        let holds = try Self.revivalHolds(in: db)
        guard !holds.isEmpty else { return }
        try releaseRevivalHoldsWithoutRevivingEdit(holds, pending: try pendingByRow())
    }

    /// Releases each of the stored `holds` as ``releaseRevivalHoldsWithoutRevivingEdit()`` does,
    /// judged against `pending`, the current outbox.
    private func releaseRevivalHoldsWithoutRevivingEdit(
        _ holds: [RevivalHold], pending: [RowKey: PendingEntry]
    ) throws {
        guard !holds.isEmpty else { return }
        var left: [RevivalHold] = []
        var released: [RevivalHold] = []
        for hold in holds {
            if try hasRevivingUpsert(of: hold.tuneID, in: pending, newerThan: nil) {
                left.append(hold)
            } else {
                released.append(hold)
            }
        }
        guard !released.isEmpty else { return }
        try dropKeptRows(of: released)
        try setRevivalHolds(left)
    }

    /// Whether `pending` holds an upsert of the tune or of one of its user tunes, newer than
    /// `deletedAt` when one is given: an edit that brings the tune back on the server.
    private func hasRevivingUpsert(
        of tuneID: String, in pending: [RowKey: PendingEntry], newerThan deletedAt: Timestamp?
    ) throws -> Bool {
        if isRevivingUpsert(pending[RowKey(table: .tunes, id: tuneID)], newerThan: deletedAt) { return true }
        return try !revivingUserTuneEdits(of: tuneID, in: pending, newerThan: deletedAt).isEmpty
    }

    /// The newest `updated_at` of the queued upserts of `userTuneIDs` in `pending`, or nil when
    /// none is queued. A tune queued to come back from a user tune edit carries it instead of
    /// the current time, so a newer tune delete from another device still wins in either push
    /// order.
    private func newestOwnUserTuneEditStamp(
        of userTuneIDs: [String], in pending: [RowKey: PendingEntry]
    ) -> Timestamp? {
        userTuneIDs.compactMap { pending[RowKey(table: .userTunes, id: $0)]?.updatedAt }.max()
    }

    /// The ids of the tune's user tunes with an upsert in `pending`, newer than `deletedAt` when
    /// one is given.
    private func revivingUserTuneEdits(
        of tuneID: String, in pending: [RowKey: PendingEntry], newerThan deletedAt: Timestamp?
    ) throws -> [String] {
        let userTuneIDs = try String.fetchAll(
            db, sql: "SELECT id FROM user_tunes WHERE tune_id = ?", arguments: [tuneID])
        return userTuneIDs.filter { isRevivingUpsert(pending[RowKey(table: .userTunes, id: $0)], newerThan: deletedAt) }
    }

    /// The tables whose rows a hold keeps: every table a tune delete reaches by `delete` edges,
    /// but scans, which a revival never brings back.
    private static let tablesKeptForRevival: Set<String> = {
        var tables: Set<String> = []
        var parents = [SyncTable.tunes.rawValue]
        while let parent = parents.popLast() {
            for edge in Vocabulary.cascadeEdges
            where edge.parent == parent && edge.action == .delete && edge.child != SyncTable.scans.rawValue {
                if tables.insert(edge.child).inserted { parents.append(edge.child) }
            }
        }
        return tables
    }()

    /// The tune a local row of `table` belongs to, or nil for a table a hold never keeps or a row
    /// not stored here. Follows the row's `delete` edge up toward the tune, one parent at a time.
    ///
    /// - Throws: ``CascadeTableUnsupported`` when the edge's parent is not a synced table.
    private func localTuneID(of table: SyncTable, id: String) throws -> String? {
        if table == .tunes { return id }
        guard Self.tablesKeptForRevival.contains(table.rawValue),
            let edge = Vocabulary.cascadeEdges.first(where: { edge in
                edge.child == table.rawValue && edge.action == .delete
                    && (edge.parent == SyncTable.tunes.rawValue || Self.tablesKeptForRevival.contains(edge.parent))
            })
        else { return nil }
        guard let parentTable = SyncTable(rawValue: edge.parent) else {
            throw CascadeTableUnsupported(table: edge.parent)
        }
        guard
            let parentID = try storedValue(
                Self.cascadeRecordType(table), column: edge.column, id: id, as: String.self)
        else { return nil }
        return try localTuneID(of: parentTable, id: parentID)
    }

    /// Stores the server's row for each row kept for `holds` that this device still holds as it
    /// kept it: unchanged since, and for a row a tune's delete unfiles, still filed under the held
    /// tune. Like a pulled row, the stored row supersedes the row's queued upsert, so a drop leaves
    /// no queued change; a queued delete, or an upsert that names `cascaded` rows, stays for the
    /// server. Returns whether it removed a queued entry.
    @discardableResult
    private func dropKeptRows(of holds: [RevivalHold]) throws -> Bool {
        var removedEntry = false
        for hold in holds {
            for kept in hold.keptRows {
                let local = try Row.fetchOne(
                    db, sql: "SELECT * FROM \(kept.table.rawValue) WHERE id = ?", arguments: [kept.id])
                guard let local, local["updated_at"] as Timestamp? == kept.keptUpdatedAt else { continue }
                if let column = Self.tuneFilingColumns[kept.table], local[column] as String? != hold.tuneID {
                    continue
                }
                try decodeWireRow(table: kept.table, kept.pulled).save()
                if let entry = try Outbox.entry(db, table: kept.table, rowID: kept.id), entry.op != .delete,
                    entry.cascaded?.isEmpty ?? true
                {
                    try entry.delete(db)
                    removedEntry = true
                    if SyncTable.fileTables.contains(kept.table) { try releaseLocalOnlyRows([kept.id]) }
                }
            }
        }
        return removedEntry
    }

    /// The stored value of `column` on the row `id`, or nil when the row is not stored here or the
    /// column is null.
    private func storedValue<Record: SyncedRecord, Value: DatabaseValueConvertible>(
        _: Record.Type, column: String, id: String, as _: Value.Type
    ) throws -> Value? {
        try Record.filter(Column("id") == id).select(Column(column), as: Value.self).fetchOne(db)
    }

    /// The tune in `column` and the `updated_at` of each of the rows `ids` filed under a tune, by
    /// id.
    private func storedFilings<Record: SyncedRecord>(
        _: Record.Type, column: String, ids: Set<String>
    ) throws -> [String: (tuneID: String, updatedAt: Timestamp)] {
        let rows = try Record.filter(ids.contains(Column("id")) && Column(column) != nil)
            .select(Column("id"), Column(column), Column("updated_at")).asRequest(of: Row.self).fetchAll(db)
        return Dictionary(
            uniqueKeysWithValues: rows.map { row in
                (row[0] as String, (tuneID: row[1] as String, updatedAt: row[2] as Timestamp))
            })
    }

    /// The stored holds. Read once per transaction and pass them along, since each read decodes
    /// every kept row.
    static func revivalHolds(in db: Database) throws -> [RevivalHold] {
        try Meta.value(db, .revivalHolds, as: [RevivalHold].self) ?? []
    }

    private func setRevivalHolds(_ holds: [RevivalHold]) throws {
        try Meta.set(db, .revivalHolds, to: holds)
    }
}

/// Whether `entry` is the musician's own queued upsert, newer than `deletedAt` when one is
/// given: an edit that brings back a tune the server deleted then. A revival's re-send never
/// does.
private func isRevivingUpsert(_ entry: StoreWriter.PendingEntry?, newerThan deletedAt: Timestamp?) -> Bool {
    guard let entry, entry.op == .upsert, !entry.isRevivalResend else { return false }
    return deletedAt.map { entry.updatedAt > $0 } ?? true
}

extension PushResult {
    /// Whether the result carries the server's row live, whatever its status.
    var returnsLiveRow: Bool { row?.isLive ?? false }

    /// Whether this tune result leaves the tune live on the server: applied with no row or a
    /// live one, or stale with the server's row live.
    var leavesTuneLive: Bool {
        switch status {
        case .applied: row == nil || returnsLiveRow
        case .stale: returnsLiveRow
        case .invalid: false
        }
    }

    /// Whether this tune result leaves the tune back on the server: the server says it revived
    /// it, or a `held` tune's result is applied or returns it live, as when another device
    /// brought it back first and this device's edit came back stale.
    func bringsBackTune(held: Bool) -> Bool {
        guard status != .invalid else { return false }
        return (status == .applied && revived) || (held && (status == .applied || returnsLiveRow))
    }
}

extension JSONObject {
    /// Whether this server row is live. The API leaves a null field out of a returned row, so a
    /// missing `deleted_at` is live too.
    var isLive: Bool { self["deleted_at"] ?? .null == .null }
}
