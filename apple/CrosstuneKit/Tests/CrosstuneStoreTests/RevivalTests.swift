import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneStore

private let createdAt = "2026-11-01T10:00:00.000Z"
private let beforeDelete = "2026-11-03T07:00:00.000Z"
private let deletedAt = "2026-11-03T08:00:00.000Z"
private let afterDelete = "2026-11-03T09:00:00.000Z"
private let editedInFlightAt = "2026-11-03T10:00:00.000Z"
private let restoredAt = "2026-11-03T11:00:00.000Z"
private let pushedAt = "2026-11-03T12:00:00.000Z"
private let editedAfterResendAt = "2026-11-03T13:00:00.000Z"
private let pushedAgainAt = "2026-11-03T14:00:00.000Z"

/// A wire row of `table` with the bookkeeping every synced row carries, live unless `deleted`.
private func wireRow(
    _ table: SyncTable, id: String, updatedAt: String = createdAt, deleted: String? = nil, serverSeq: Int64 = 1,
    _ fields: JSONObject
) -> (SyncTable, JSONObject) {
    let bookkeeping: JSONObject = [
        "id": .string(id), "created_at": .string(createdAt), "updated_at": .string(updatedAt),
        "deleted_at": deleted.map(JSONValue.string) ?? .null, "server_seq": .integer(serverSeq),
    ]
    return (table, bookkeeping.merging(fields) { _, field in field })
}

private func tuneRow(updatedAt: String = createdAt, deleted: String? = nil, serverSeq: Int64 = 1) -> (
    SyncTable, JSONObject
) {
    wireRow(
        .tunes, id: "tune-1", updatedAt: updatedAt, deleted: deleted, serverSeq: serverSeq,
        [
            "title": .string("Cooley's"), "alternate_titles": .array([]), "composer": .null, "genre": .null,
            "is_crooked": .bool(false), "key": .null, "lyrics": .null, "modes": .array([]),
            "part_structure": .null, "time_signature": .null, "tune_type": .null, "tunings": .object([:]),
        ])
}

private func userTuneRow(
    updatedAt: String = createdAt, deleted: String? = nil, notes: String? = nil, serverSeq: Int64 = 2
) -> (SyncTable, JSONObject) {
    wireRow(
        .userTunes, id: "user-tune-1", updatedAt: updatedAt, deleted: deleted, serverSeq: serverSeq,
        [
            "tune_id": .string("tune-1"), "status": .string("learning"), "archived_at": .null,
            "learned_from": .null, "learned_on": .null, "notes": notes.map(JSONValue.string) ?? .null,
            "play_link_id": .null, "play_recording_id": .null,
        ])
}

private func listRow() -> (SyncTable, JSONObject) {
    wireRow(.lists, id: "list-1", serverSeq: 3, ["name": .string("Reels"), "position": .integer(0)])
}

private func listItemRow(
    updatedAt: String = createdAt, deleted: String? = nil, position: Int64 = 0, serverSeq: Int64 = 4
) -> (SyncTable, JSONObject) {
    wireRow(
        .listItems, id: "item-1", updatedAt: updatedAt, deleted: deleted, serverSeq: serverSeq,
        ["list_id": .string("list-1"), "user_tune_id": .string("user-tune-1"), "position": .integer(position)])
}

private func linkRow(
    updatedAt: String = createdAt, deleted: String? = nil, title: String? = nil, serverSeq: Int64 = 5
) -> (SyncTable, JSONObject) {
    wireRow(
        .recordingLinks, id: "link-1", updatedAt: updatedAt, deleted: deleted, serverSeq: serverSeq,
        [
            "tune_id": .string("tune-1"), "url": .string("https://youtu.be/abc"), "provider": .string("youtube"),
            "provider_ref": .string("abc"), "title": title.map(JSONValue.string) ?? .null, "artwork_url": .null,
            "position": .integer(0),
        ])
}

private func recordingRow(
    tuneID: String?, updatedAt: String = createdAt, deleted: String? = nil, serverSeq: Int64 = 6
) -> (SyncTable, JSONObject) {
    wireRow(
        .recordings, id: "rec-1", updatedAt: updatedAt, deleted: deleted, serverSeq: serverSeq,
        [
            "tune_id": tuneID.map(JSONValue.string) ?? .null, "source": .string("microphone"),
            "added_at": .string(createdAt), "state": .string("ready"), "label": .null, "split_from_id": .null,
            "position": .integer(0),
        ])
}

/// The rows another device's tune delete brings, after the tune's own tombstone. The server
/// unfiles the recording without moving its `updated_at`.
private let dependentTombstones = [
    userTuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 11),
    listItemRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 12),
    linkRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 13),
    recordingRow(tuneID: nil, serverSeq: 14),
]

private func timestamp(_ iso: String) throws -> Timestamp {
    try #require(Timestamp(iso: iso), "ISO timestamp \(iso)")
}

private func insertWireRow<Record: SyncedRecord>(_: Record.Type, _ row: JSONObject, in db: Database) throws {
    try Record(wire: row).insert(db)
}

/// Stores a tune with its user tune, a list entry, a link, and a recording, and queues `queued`.
private func seedTune(
    in store: CrosstuneStore, queued: (table: SyncTable, rowID: String, op: OutboxEntry.Operation, updatedAt: String)
) async throws {
    let queuedAt = try timestamp(queued.updatedAt)
    try await store.write { writer in
        for (table, row) in [
            tuneRow(), userTuneRow(), listRow(), listItemRow(), linkRow(), recordingRow(tuneID: "tune-1"),
        ] {
            let recordType: any SyncedRecord.Type = try #require(table.recordType, "record type of \(table)")
            try insertWireRow(recordType, row, in: writer.db)
        }
        try Outbox.enqueue(
            writer.db, table: queued.table, rowID: queued.rowID, op: queued.op, updatedAt: queuedAt,
            data: queued.op == .delete ? nil : [:])
    }
}

/// A tune seeded with a queued edit of the tune newer than the delete, a queued list entry edit
/// older than it, and a pull that brought the delete, so the tune is held with its rows kept.
private func seedHeldTune(in store: CrosstuneStore) async throws {
    try await seedTune(in: store, queued: (.tunes, "tune-1", .upsert, afterDelete))
    let listItemEditedAt = try timestamp(beforeDelete)
    try await store.write { writer in
        try Outbox.enqueue(
            writer.db, table: .listItems, rowID: "item-1", op: .upsert, updatedAt: listItemEditedAt,
            data: ["position": .integer(1)])
    }
    try await pull(
        [tuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 10)] + dependentTombstones, into: store)
    #expect(try await heldTuneIDs(store) == ["tune-1"])
}

private func pull(_ rows: [(SyncTable, JSONObject)], into store: CrosstuneStore) async throws {
    let nextSince =
        rows.compactMap { row -> Int64? in
            if case .integer(let seq) = row.1["server_seq"] { return seq }
            return nil
        }.max() ?? 0
    try await store.write { writer in try writer.applyPullPage(rows: rows, nextSince: nextSince) }
}

/// A tune seeded with a queued user tune edit newer than the delete, and `extra` queued too,
/// and a pull that brought the delete, so the tune is held through its user tune.
private func seedTuneHeldByAUserTuneEdit(
    in store: CrosstuneStore,
    extra: [(table: SyncTable, rowID: String, updatedAt: String)] = []
) async throws {
    try await seedTune(in: store, queued: (.userTunes, "user-tune-1", .upsert, afterDelete))
    for queued in extra {
        let queuedAt = try timestamp(queued.updatedAt)
        try await store.write { writer in
            try Outbox.enqueue(
                writer.db, table: queued.table, rowID: queued.rowID, op: .upsert, updatedAt: queuedAt, data: [:])
        }
    }
    try await pull(
        [tuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 10)] + dependentTombstones, into: store)
    #expect(try await heldTuneIDs(store) == ["tune-1"])
}

/// Applies one push batch's `results` to `sent`, queuing any change the results ask for at
/// `pushedAt`.
private func applyPush(_ results: [PushResult], sent: [OutboxEntry], to store: CrosstuneStore) async throws {
    let at = try timestamp(pushedAt)
    try await store.write { writer in try writer.applyPushResults(sent: sent, results: results, at: at) }
}

private func queuedEntry(_ store: CrosstuneStore, _ table: SyncTable, _ id: String) async throws -> OutboxEntry? {
    try await store.pendingChanges(limit: 50).first { $0.tableName == table && $0.rowID == id }
}

private func heldTuneIDs(_ store: CrosstuneStore) async throws -> Set<String> {
    try await store.read { db in try StoreWriter.revivalHeldTuneIDs(in: db) }
}

private func stored<Record: SyncedRecord>(_: Record.Type, _ id: String, in store: CrosstuneStore) async throws
    -> Record
{
    let row = try await store.read { db in try Record.fetchOne(db, key: id) }
    return try #require(row, "\(Record.table.rawValue) \(id) must be stored")
}

@Suite(.timeLimit(.minutes(1))) struct RevivalPullTests {
    // periphery:ignore:parameters name - names each case in the test report
    @Test(arguments: [
        ("a tune edit older than the delete", SyncTable.tunes, "tune-1", OutboxEntry.Operation.upsert, beforeDelete),
        ("a user tune edit older than the delete", .userTunes, "user-tune-1", .upsert, beforeDelete),
        ("a newer queued delete of the tune", .tunes, "tune-1", .delete, afterDelete),
    ])
    func appliesTheTuneDeleteAndHoldsNothingFor(
        _ name: String, table: SyncTable, rowID: String, op: OutboxEntry.Operation, updatedAt: String
    ) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (table, rowID, op, updatedAt))

        try await pull(
            [
                tuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 10),
                userTuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 11),
            ], into: store)

        #expect(try await heldTuneIDs(store).isEmpty)
        #expect(try await stored(UserTune.self, "user-tune-1", in: store).deletedAt == timestamp(deletedAt))
    }

    /// A re-sent user tune is no edit of the musician's, so it holds nothing: the pulled
    /// tombstones of the tune and its dependents apply.
    @Test func appliesATuneDeleteOverAQueuedResendOfItsUserTune() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.userTunes, "user-tune-1", .upsert, afterDelete))
        let resentAt = try timestamp(afterDelete)
        try await store.write { writer in
            try Outbox.enqueue(
                writer.db, table: .userTunes, rowID: "user-tune-1", op: .upsert, updatedAt: resentAt, data: [:],
                isRevivalResend: true)
        }

        try await pull(
            [tuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 10)] + dependentTombstones, into: store)

        #expect(try await heldTuneIDs(store).isEmpty)
        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(ListItem.self, "item-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(RecordingLink.self, "link-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == nil)
    }

    @Test func appliesPulledLiveRowsUnderAHeldTune() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.tunes, "tune-1", .upsert, afterDelete))
        try await store.write { writer in try writer.holdForRevival(["tune-1"]) }

        try await pull(
            [
                recordingRow(tuneID: "tune-2", updatedAt: afterDelete, serverSeq: 20),
                userTuneRow(updatedAt: afterDelete, notes: "Pulled", serverSeq: 21),
                linkRow(updatedAt: afterDelete, title: "Pulled", serverSeq: 22),
                listItemRow(updatedAt: afterDelete, position: 3, serverSeq: 23),
            ], into: store)

        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == "tune-2")
        #expect(try await stored(UserTune.self, "user-tune-1", in: store).notes == "Pulled")
        #expect(try await stored(RecordingLink.self, "link-1", in: store).title == "Pulled")
        #expect(try await stored(ListItem.self, "item-1", in: store).position == 3)
    }

    /// A pulled recording unfiled from a held tune keeps the tune, with the rest of the row
    /// stored. The API leaves a null field out of a pulled row, so a row with no `tune_id` is
    /// unfiled too.
    @Test(arguments: [false, true])
    func keepsAPulledRecordingFiledUnderAHeldTune(nullFieldsOmitted: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.tunes, "tune-1", .upsert, afterDelete))
        try await store.write { writer in try writer.holdForRevival(["tune-1"]) }
        var row = recordingRow(tuneID: nil, serverSeq: 20)
        if nullFieldsOmitted { row.1 = row.1.filter { $0.value != .null } }

        try await pull([row], into: store)

        let recording = try await stored(Recording.self, "rec-1", in: store)
        #expect(recording.tuneID == "tune-1" && recording.serverSeq == 20)
    }

    /// A revival never brings back a deleted recording, so its tombstone applies as pulled.
    @Test func appliesAPulledRecordingTombstoneUnderAHeldTune() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.tunes, "tune-1", .upsert, afterDelete))
        try await store.write { writer in try writer.holdForRevival(["tune-1"]) }

        try await pull(
            [recordingRow(tuneID: nil, updatedAt: afterDelete, deleted: afterDelete, serverSeq: 20)], into: store)

        let recording = try await stored(Recording.self, "rec-1", in: store)
        #expect(recording.tuneID == nil)
        #expect(try recording.deletedAt == timestamp(afterDelete))
        let holds = try await store.read { db in try Meta.value(db, .revivalHolds, as: [RevivalHold].self) }
        #expect(holds == [RevivalHold(tuneID: "tune-1", keptRows: [])])
    }
}

@Suite(.timeLimit(.minutes(1))) struct RevivalReleaseTests {
    /// A hold whose only queued upsert is a re-send has no edit of the musician's left to
    /// bring the tune back, so it is released and its kept rows drop to the server's state.
    @Test func releasesAHoldWhoseOnlyQueuedUpsertIsAResend() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTuneHeldByAUserTuneEdit(in: store)
        let resentAt = try timestamp(afterDelete)

        try await store.write { writer in
            try Outbox.enqueue(
                writer.db, table: .userTunes, rowID: "user-tune-1", op: .upsert, updatedAt: resentAt, data: [:],
                isRevivalResend: true)
            try writer.releaseRevivalHoldsWithoutRevivingEdit()
        }

        #expect(try await heldTuneIDs(store).isEmpty)
        #expect(try await stored(ListItem.self, "item-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(RecordingLink.self, "link-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == nil)
    }

    /// Another device brought the tune back first: its newer tune row supersedes the queued edit,
    /// and it restored the link, on the same page or a later one, but not the list entry.
    @Test(arguments: [false, true])
    func dropsTheKeptRowsNoPullRestoredOnceNoRevivingEditIsQueued(linkOnLaterPage: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedHeldTune(in: store)
        let supersedingTune = tuneRow(updatedAt: restoredAt, serverSeq: 20)
        let restoredLink = linkRow(updatedAt: restoredAt, serverSeq: 21)

        if linkOnLaterPage {
            try await pull([supersedingTune], into: store)
            try await pull([restoredLink], into: store)
        } else {
            try await pull([supersedingTune, restoredLink], into: store)
        }

        #expect(try await heldTuneIDs(store).isEmpty)
        #expect(try await store.pendingChanges(limit: 10).isEmpty)
        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt == nil)
        #expect(try await stored(RecordingLink.self, "link-1", in: store).deletedAt == nil)
        #expect(try await stored(ListItem.self, "item-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(UserTune.self, "user-tune-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == nil)
    }

    @Test func appliesATuneDeleteNewerThanEveryRevivingEditAndDropsTheKeptRows() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedHeldTune(in: store)

        try await pull([tuneRow(updatedAt: restoredAt, deleted: restoredAt, serverSeq: 20)], into: store)

        #expect(try await heldTuneIDs(store).isEmpty)
        #expect(try await store.pendingChanges(limit: 10).isEmpty)
        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt == timestamp(restoredAt))
        #expect(try await stored(UserTune.self, "user-tune-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(ListItem.self, "item-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(RecordingLink.self, "link-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == nil)
    }

    @Test func keepsAKeptRowThisDeviceChangedSince() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedHeldTune(in: store)
        try await store.write { writer in
            var recording = try #require(try Recording.fetchOne(writer.db, key: "rec-1"))
            recording.tuneID = "tune-2"
            try writer.put(recording, at: try timestamp(restoredAt))
        }

        try await pull([tuneRow(updatedAt: restoredAt, serverSeq: 20)], into: store)

        #expect(try await heldTuneIDs(store).isEmpty)
        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == "tune-2")
    }

    /// The tune was already live on the server, so the user tune edit is applied and no tune
    /// result follows: the hold goes with the push, and a later tune delete is not kept back.
    @Test func releasesTheHoldWhenAUserTuneEditIsAppliedAndKeepsTheTuneLive() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTuneHeldByAUserTuneEdit(in: store)
        let sent = try await store.pendingChanges(limit: 10)

        try await applyPush([PushResult(table: .userTunes, id: "user-tune-1", status: .applied)], sent: sent, to: store)

        #expect(try await heldTuneIDs(store).isEmpty)
        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt == nil)
        #expect(try await stored(ListItem.self, "item-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(RecordingLink.self, "link-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == nil)

        try await pull([tuneRow(updatedAt: restoredAt, deleted: restoredAt, serverSeq: 20)], into: store)

        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt == timestamp(restoredAt))
    }

    @Test func keepsAKeptRowAPushResultConfirmed() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTuneHeldByAUserTuneEdit(in: store, extra: [(.recordingLinks, "link-1", beforeDelete)])
        let sent = try await store.pendingChanges(limit: 10)

        try await applyPush(
            [
                PushResult(table: .userTunes, id: "user-tune-1", status: .applied),
                PushResult(table: .recordingLinks, id: "link-1", status: .applied),
            ], sent: sent, to: store)

        #expect(try await heldTuneIDs(store).isEmpty)
        #expect(try await stored(RecordingLink.self, "link-1", in: store).deletedAt == nil)
        #expect(try await stored(ListItem.self, "item-1", in: store).deletedAt == timestamp(deletedAt))
    }
}

@Suite(.timeLimit(.minutes(1))) struct RevivalPushTests {
    @Test func aStaleResultKeepsTheHoldWhileANewerEditIsQueued() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedHeldTune(in: store)
        let sent = try await store.pendingChanges(limit: 10).filter { $0.tableName == .tunes }
        let editedAt = try timestamp(editedInFlightAt)
        try await store.write { writer in
            var tune = try #require(try Tune.fetchOne(writer.db, key: "tune-1"))
            tune.title = "Cooley's Reel"
            try writer.put(tune, at: editedAt)
        }

        try await applyPush(
            [
                PushResult(
                    table: .tunes, id: "tune-1", status: .stale,
                    row: tuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 20).1)
            ], sent: sent, to: store)

        #expect(try await heldTuneIDs(store) == ["tune-1"])
        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt == nil)
        #expect(try await stored(UserTune.self, "user-tune-1", in: store).deletedAt == nil)
        #expect(try await stored(ListItem.self, "item-1", in: store).deletedAt == nil)
        #expect(try await stored(RecordingLink.self, "link-1", in: store).deletedAt == nil)
        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == "tune-1")
    }

    /// The pull skipped the tune's tombstone behind the queued tune edit, so a refusal with no
    /// row must delete the tune here too; a queued user tune edit can still bring it back.
    @Test(arguments: [false, true])
    func anInvalidResultDeletesTheTuneUnlessAUserTuneEditCanStillBringItBack(userTuneEditQueued: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedHeldTune(in: store)
        if userTuneEditQueued {
            let editedAt = try timestamp(afterDelete)
            try await store.write { writer in
                try Outbox.enqueue(
                    writer.db, table: .userTunes, rowID: "user-tune-1", op: .upsert, updatedAt: editedAt, data: [:])
            }
        }
        let sent = try await store.pendingChanges(limit: 10).filter { $0.tableName == .tunes }

        try await applyPush(
            [PushResult(table: .tunes, id: "tune-1", status: .invalid, reason: "tune is deleted")], sent: sent,
            to: store)

        #expect(try await queuedEntry(store, .tunes, "tune-1") == nil)
        let tuneDeleted = try await stored(Tune.self, "tune-1", in: store).deletedAt != nil
        let userTuneDeleted = try await stored(UserTune.self, "user-tune-1", in: store).deletedAt != nil
        #expect(tuneDeleted == !userTuneEditQueued)
        #expect(userTuneDeleted == !userTuneEditQueued)
        #expect(try await heldTuneIDs(store) == (userTuneEditQueued ? ["tune-1"] : []))
    }

    /// The tune's refusal and the answer that settles the user tune edit come back in separate
    /// batches of one push: the tune goes once the edit settles.
    @Test func anInvalidResultInAnEarlierBatchDeletesTheTuneOnceTheUserTuneEditSettles() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedHeldTune(in: store)
        let at = try timestamp(pushedAt)
        try await store.write { writer in
            try Outbox.enqueue(
                writer.db, table: .userTunes, rowID: "user-tune-1", op: .upsert, updatedAt: at, data: [:])
        }
        let pending = try await store.pendingChanges(limit: 10)
        let tuneBatch = pending.filter { $0.tableName == .tunes }
        let userTuneBatch = pending.filter { $0.tableName == .userTunes }

        let push = try await store.write { writer in
            try writer.applyPushResults(
                sent: tuneBatch, results: [PushResult(table: .tunes, id: "tune-1", status: .invalid)], at: at
            ).revivalPush
        }
        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt == nil)
        try await store.write { writer in
            try writer.applyPushResults(
                sent: userTuneBatch,
                results: [
                    PushResult(
                        table: .userTunes, id: "user-tune-1", status: .stale,
                        row: userTuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 21).1)
                ], at: at, revivalPush: push)
        }

        #expect(try await heldTuneIDs(store).isEmpty)
        #expect(try await queuedEntry(store, .tunes, "tune-1") == nil)
        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt != nil)
        #expect(try await stored(RecordingLink.self, "link-1", in: store).deletedAt != nil)
    }

    /// Another device brought the tune back with a newer edit, so this device's edit is stale but
    /// the tune is live: its kept rows go out again, stamped with the returned tune's time, but
    /// for the list entry, whose own queued edit keeps its own stamp. The server's cascade kept
    /// the entry's own updated_at, so the edit applies once its user tune is back. The API
    /// leaves a null field out of a returned row, so a row with no `deleted_at` is live too.
    @Test(arguments: [false, true])
    func aStaleResultWithTheTuneLiveSendsTheKeptRowsAgain(nullFieldsOmitted: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedHeldTune(in: store)
        let sent = try await store.pendingChanges(limit: 10).filter { $0.tableName == .tunes }
        var row = tuneRow(updatedAt: restoredAt, serverSeq: 20).1
        if nullFieldsOmitted { row = row.filter { $0.value != .null } }

        try await applyPush(
            [PushResult(table: .tunes, id: "tune-1", status: .stale, row: row)], sent: sent, to: store)

        #expect(try await heldTuneIDs(store).isEmpty)
        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt == nil)
        let resentAt = try timestamp(restoredAt)
        for (table, id) in [
            (SyncTable.userTunes, "user-tune-1"), (.recordingLinks, "link-1"), (.recordings, "rec-1"),
        ] {
            let entry = try await queuedEntry(store, table, id)
            #expect(entry?.op == .upsert && entry?.updatedAt == resentAt, "\(table.rawValue) \(id) re-sent")
        }
        let ownListItemEdit = try await queuedEntry(store, .listItems, "item-1")
        #expect(try ownListItemEdit?.updatedAt == timestamp(beforeDelete) && ownListItemEdit?.isRevivalResend == false)
        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == "tune-1")
    }

    /// The tune's own result in the same batch decides the user tune edit: back on the server
    /// (applied, or stale with the row live), the edit goes out again; invalid, it settles
    /// stale. Either way the tune is not queued again.
    @Test(arguments: [
        ("applied and revived", true),
        ("stale with the tune live", true),
        ("invalid", false),
    ])
    func aUserTuneResultThatCanBringBackATuneAnsweredInTheSameBatchQueuesNothingFor(
        _ tuneOutcome: String, editStaysQueued: Bool
    ) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.userTunes, "user-tune-1", .upsert, afterDelete))
        let queuedAt = try timestamp(afterDelete)
        try await store.write { writer in
            try Outbox.enqueue(writer.db, table: .tunes, rowID: "tune-1", op: .upsert, updatedAt: queuedAt, data: [:])
        }
        let sent = try await store.pendingChanges(limit: 10)
        let tuneResult =
            switch tuneOutcome {
            case "applied and revived":
                PushResult(
                    table: .tunes, id: "tune-1", status: .applied,
                    row: tuneRow(updatedAt: afterDelete, serverSeq: 20).1, revived: true)
            case "stale with the tune live":
                PushResult(
                    table: .tunes, id: "tune-1", status: .stale, row: tuneRow(updatedAt: restoredAt, serverSeq: 20).1)
            default:
                PushResult(table: .tunes, id: "tune-1", status: .invalid, reason: "tune is deleted")
            }

        try await applyPush(
            [
                tuneResult,
                PushResult(
                    table: .userTunes, id: "user-tune-1", status: .stale,
                    row: userTuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 21).1,
                    revivableTuneID: "tune-1"),
            ], sent: sent, to: store)

        #expect(try await queuedEntry(store, .tunes, "tune-1") == nil)
        #expect(try await heldTuneIDs(store).isEmpty)
        let userTuneEditQueued = try await queuedEntry(store, .userTunes, "user-tune-1") != nil
        #expect(userTuneEditQueued == editStaysQueued)
    }

    /// A revival re-sends the user tune, and another device deletes the tune again. Only the
    /// musician's own user tune edit brings the tune back: the re-sent copy, answered as able
    /// to bring it back, settles stale and queues nothing, and the same row edited here since
    /// queues the tune and holds it.
    @Test(arguments: [false, true])
    func onlyAnOwnUserTuneEditBringsBackATuneAfterARevivalResend(editedAfterResend: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.tunes, "tune-1", .upsert, afterDelete))
        try await applyPush(
            [
                PushResult(
                    table: .tunes, id: "tune-1", status: .applied,
                    row: tuneRow(updatedAt: afterDelete, serverSeq: 20).1, revived: true)
            ], sent: try await store.pendingChanges(limit: 10), to: store)
        #expect(try await queuedEntry(store, .userTunes, "user-tune-1") != nil)
        if editedAfterResend {
            let editedAt = try timestamp(editedAfterResendAt)
            try await store.write { writer in
                var userTune = try #require(try UserTune.fetchOne(writer.db, key: "user-tune-1"))
                userTune.notes = "Long B part"
                try writer.put(userTune, at: editedAt)
            }
        }
        let sent = try await store.pendingChanges(limit: 10).filter { $0.tableName == .userTunes }
        let at = try timestamp(pushedAgainAt)
        let userTuneResult = PushResult(
            table: .userTunes, id: "user-tune-1", status: .stale,
            row: userTuneRow(updatedAt: restoredAt, deleted: restoredAt, serverSeq: 21).1, revivableTuneID: "tune-1")

        try await store.write { writer in
            try writer.applyPushResults(sent: sent, results: [userTuneResult], at: at)
        }

        let tuneQueued = try await queuedEntry(store, .tunes, "tune-1") != nil
        #expect(tuneQueued == editedAfterResend)
        #expect(try await heldTuneIDs(store) == (editedAfterResend ? ["tune-1"] : []))
        let userTuneLive = try await stored(UserTune.self, "user-tune-1", in: store).deletedAt == nil
        #expect(userTuneLive == editedAfterResend)
    }

    /// A revival sends the tune's rows again marked as re-sends at the revived tune's time, but
    /// a row with the musician's own change still queued keeps that entry and its own stamp.
    @Test(arguments: [(SyncTable.userTunes, "user-tune-1"), (.recordingLinks, "link-1")])
    func aRevivalKeepsTheMusiciansOwnQueuedEditOf(_ table: SyncTable, id: String) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.tunes, "tune-1", .upsert, afterDelete))
        let ownEditAt = try timestamp(afterDelete)
        try await store.write { writer in
            try Outbox.enqueue(
                writer.db, table: table, rowID: id, op: .upsert, updatedAt: ownEditAt, data: ["own": .bool(true)])
        }
        let sent = try await store.pendingChanges(limit: 10).filter { $0.tableName == .tunes }

        try await applyPush(
            [
                PushResult(
                    table: .tunes, id: "tune-1", status: .applied,
                    row: tuneRow(updatedAt: afterDelete, serverSeq: 20).1, revived: true)
            ], sent: sent, to: store)

        let ownEntry = try #require(try await queuedEntry(store, table, id))
        #expect(ownEntry.updatedAt == ownEditAt && !ownEntry.isRevivalResend)
        #expect(ownEntry.data == ["own": .bool(true)])
        let resentEntry = try #require(try await queuedEntry(store, .recordings, "rec-1"))
        #expect(try resentEntry.updatedAt == timestamp(afterDelete) && resentEntry.isRevivalResend)
    }

    /// A recording queued under a tune another device deleted comes back unfiled. Under a held
    /// tune it is stored filed and kept, though its own applied result confirms it, so a
    /// release without a revival unfiles it to the server's row; under a tune not held it is
    /// stored as returned. The API leaves a null field out of a returned row, so a row with no
    /// `tune_id` is unfiled too.
    @Test(arguments: [true, false], [false, true])
    func aRecordingReturnedUnfiledFromATuneStaysFiledOnlyWhileTheTuneIsHeld(held: Bool, nullFieldsOmitted: Bool)
        async throws
    {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.userTunes, "user-tune-1", .upsert, afterDelete))
        try await store.write { writer in
            if held { try writer.holdForRevival(["tune-1"]) }
            try Outbox.enqueue(
                writer.db, table: .recordings, rowID: "rec-1", op: .upsert, updatedAt: try timestamp(createdAt),
                data: ["tune_id": .string("tune-1")])
        }
        let sent = try await store.pendingChanges(limit: 10).filter { $0.tableName == .recordings }
        var row = recordingRow(tuneID: nil, serverSeq: 12).1
        if nullFieldsOmitted { row = row.filter { $0.value != .null } }

        try await applyPush(
            [PushResult(table: .recordings, id: "rec-1", status: .applied, row: row)], sent: sent, to: store)

        let recording = try await stored(Recording.self, "rec-1", in: store)
        #expect(recording.tuneID == (held ? "tune-1" : nil))
        #expect(recording.serverSeq == 12)
        #expect(try await queuedEntry(store, .recordings, "rec-1") == nil)

        try await store.write { writer in
            try Outbox.entry(writer.db, table: .userTunes, rowID: "user-tune-1")?.delete(writer.db)
            try writer.releaseRevivalHoldsWithoutRevivingEdit()
        }

        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == nil)
    }

    /// A recording edited here while its unfiled result was in flight keeps the newer edit
    /// queued, and the result is not stored.
    @Test func aRecordingReturnedUnfiledWhileEditedInFlightKeepsTheNewerEdit() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.userTunes, "user-tune-1", .upsert, afterDelete))
        try await store.write { writer in
            try writer.holdForRevival(["tune-1"])
            try Outbox.enqueue(
                writer.db, table: .recordings, rowID: "rec-1", op: .upsert, updatedAt: try timestamp(createdAt),
                data: ["tune_id": .string("tune-1")])
        }
        let sent = try await store.pendingChanges(limit: 10).filter { $0.tableName == .recordings }
        let editedAt = try timestamp(editedInFlightAt)
        try await store.write { writer in
            var recording = try #require(try Recording.fetchOne(writer.db, key: "rec-1"))
            recording.label = "Slow"
            try writer.put(recording, at: editedAt)
        }

        try await applyPush(
            [
                PushResult(
                    table: .recordings, id: "rec-1", status: .applied, row: recordingRow(tuneID: nil, serverSeq: 12).1)
            ], sent: sent, to: store)

        let recording = try await stored(Recording.self, "rec-1", in: store)
        #expect(recording.tuneID == "tune-1" && recording.label == "Slow" && recording.serverSeq != 12)
        let entry = try await queuedEntry(store, .recordings, "rec-1")
        #expect(entry?.updatedAt == editedAt && entry?.isRevivalResend == false)
    }

    /// A tune result in the same batch brings the tune back, so a recording returned unfiled
    /// from it goes again as a re-send at the revival's time, filing it again, unless an edit
    /// made while the push was in flight replaced the entry the server answered. That edit stays
    /// queued and filed even when the returned row is newer than it.
    @Test(arguments: [(false, createdAt), (true, createdAt), (true, restoredAt)])
    func aRecordingReturnedUnfiledBesideItsRevivedTuneGoesAgain(editedInFlight: Bool, returnedAt: String)
        async throws
    {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.tunes, "tune-1", .upsert, afterDelete))
        try await store.write { writer in
            try Outbox.enqueue(
                writer.db, table: .recordings, rowID: "rec-1", op: .upsert, updatedAt: try timestamp(createdAt),
                data: ["tune_id": .string("tune-1")])
        }
        let sent = try await store.pendingChanges(limit: 10)
        let editedAt = try timestamp(editedInFlightAt)
        if editedInFlight {
            try await store.write { writer in
                var recording = try #require(try Recording.fetchOne(writer.db, key: "rec-1"))
                recording.label = "Slow"
                try writer.put(recording, at: editedAt)
            }
        }

        try await applyPush(
            [
                PushResult(
                    table: .tunes, id: "tune-1", status: .applied,
                    row: tuneRow(updatedAt: afterDelete, serverSeq: 20).1, revived: true),
                PushResult(
                    table: .recordings, id: "rec-1", status: .applied,
                    row: recordingRow(tuneID: nil, updatedAt: returnedAt, serverSeq: 12).1),
            ], sent: sent, to: store)

        #expect(try await stored(Recording.self, "rec-1", in: store).tuneID == "tune-1")
        let entry = try #require(try await queuedEntry(store, .recordings, "rec-1"))
        #expect(try entry.updatedAt == (editedInFlight ? editedAt : timestamp(afterDelete)))
        #expect(entry.isRevivalResend == !editedInFlight)
    }

    /// A revived result with no row takes the revival's time from the tune change that was
    /// sent, not from an edit of the tune queued while the push was in flight.
    @Test func aRevivedResultWithNoRowStampsReSendsWithTheSentTuneChange() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.tunes, "tune-1", .upsert, afterDelete))
        let sent = try await store.pendingChanges(limit: 10).filter { $0.tableName == .tunes }
        let editedAt = try timestamp(editedInFlightAt)
        try await store.write { writer in
            var tune = try #require(try Tune.fetchOne(writer.db, key: "tune-1"))
            tune.title = "Cooley's Reel"
            try writer.put(tune, at: editedAt)
        }

        try await applyPush(
            [PushResult(table: .tunes, id: "tune-1", status: .applied, revived: true)], sent: sent, to: store)

        let resentEntry = try #require(try await queuedEntry(store, .recordingLinks, "link-1"))
        #expect(try resentEntry.updatedAt == timestamp(afterDelete) && resentEntry.isRevivalResend)
    }

    /// A refused re-send is no edit of the musician's, so it settles without a report; the
    /// musician's own edit of a row under a tune that stays deleted is reported as lost.
    @Test(arguments: [(true, 0), (false, 1)])
    func aRefusedChangeUnderADeletedTuneIsReportedOnlyAsTheMusiciansOwnEdit(
        isRevivalResend: Bool, reported: Int
    ) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.recordingLinks, "link-1", .upsert, afterDelete))
        if isRevivalResend {
            let resentAt = try timestamp(afterDelete)
            try await store.write { writer in
                try Outbox.enqueue(
                    writer.db, table: .recordingLinks, rowID: "link-1", op: .upsert, updatedAt: resentAt, data: [:],
                    isRevivalResend: true)
            }
        }
        let sent = try await store.pendingChanges(limit: 10)

        try await applyPush(
            [PushResult(table: .recordingLinks, id: "link-1", status: .invalid, reason: "tune is deleted")], sent: sent,
            to: store)

        #expect(try await queuedEntry(store, .recordingLinks, "link-1") == nil)
        let invalidChanges = try await store.meta(.invalidChanges, as: Int.self) ?? 0
        #expect(invalidChanges == reported)
    }

    /// A queued user tune edit only as new as the delete cannot bring the tune back, so the
    /// tune's stale tombstone is stored and nothing is queued again.
    @Test func aStaleTuneTombstoneAsNewAsEveryQueuedUserTuneEditIsStored() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.userTunes, "user-tune-1", .upsert, deletedAt))
        let tuneEditedAt = try timestamp(beforeDelete)
        try await store.write { writer in
            try Outbox.enqueue(
                writer.db, table: .tunes, rowID: "tune-1", op: .upsert, updatedAt: tuneEditedAt, data: [:])
        }
        let sent = try await store.pendingChanges(limit: 10).filter { $0.tableName == .tunes }

        try await applyPush(
            [
                PushResult(
                    table: .tunes, id: "tune-1", status: .stale,
                    row: tuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 20).1)
            ], sent: sent, to: store)

        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt == timestamp(deletedAt))
        #expect(try await queuedEntry(store, .tunes, "tune-1") == nil)
        #expect(try await heldTuneIDs(store).isEmpty)
    }

    /// A tune edit older than the delete comes back stale with the tombstone, and a user tune
    /// edit newer than it comes back able to bring the tune back: in one batch, or in two
    /// batches of one push in either order. The tune stays live and goes out again from this
    /// device's copy, stamped with the user tune edit's time so a newer delete still wins,
    /// held, with the user tune edit queued. The edit is held back behind the
    /// tune until a tune result arrives, which the user tune result first order already saw.
    @Test(arguments: [
        ([[SyncTable.tunes, .userTunes]], true),
        ([[SyncTable.tunes], [.userTunes]], true),
        ([[SyncTable.userTunes], [.tunes]], false),
    ])
    func aUserTuneEditBringsBackATuneRefusedInTheSamePush(batches: [[SyncTable]], editHeldBack: Bool)
        async throws
    {
        let root = TemporaryRoot()
        let store = try root.open()
        try await seedTune(in: store, queued: (.userTunes, "user-tune-1", .upsert, afterDelete))
        let tuneEditedAt = try timestamp(beforeDelete)
        try await store.write { writer in
            try Outbox.enqueue(
                writer.db, table: .tunes, rowID: "tune-1", op: .upsert, updatedAt: tuneEditedAt, data: [:])
        }
        let sent = try await store.pendingChanges(limit: 10)
        let results: [SyncTable: PushResult] = [
            .tunes: PushResult(
                table: .tunes, id: "tune-1", status: .stale,
                row: tuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 20).1),
            .userTunes: PushResult(
                table: .userTunes, id: "user-tune-1", status: .stale,
                row: userTuneRow(updatedAt: deletedAt, deleted: deletedAt, serverSeq: 21).1,
                revivableTuneID: "tune-1"),
        ]
        let at = try timestamp(pushedAt)

        let push = try await store.write { writer in
            var push = RevivalPushState()
            for tables in batches {
                push = try writer.applyPushResults(
                    sent: sent.filter { tables.contains($0.tableName) },
                    results: tables.compactMap { results[$0] }, at: at, revivalPush: push
                ).revivalPush
            }
            return push
        }

        let tuneEntry = try await queuedEntry(store, .tunes, "tune-1")
        #expect(try tuneEntry?.op == .upsert && tuneEntry?.updatedAt == timestamp(afterDelete))
        #expect(try await queuedEntry(store, .userTunes, "user-tune-1") != nil)
        #expect(push.heldBackRows.contains(RowRef(table: .userTunes, id: "user-tune-1")) == editHeldBack)
        #expect(try await stored(Tune.self, "tune-1", in: store).deletedAt == nil)
        #expect(try await heldTuneIDs(store) == ["tune-1"])
    }
}
