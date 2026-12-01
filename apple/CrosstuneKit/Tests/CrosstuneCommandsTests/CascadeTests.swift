import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneCommands
@testable import CrosstuneStore

/// `row` as a pull page carries it, at `serverSeq`.
private func pulledRow<Record: SyncedRecord>(_ row: Record, serverSeq: Int64) throws -> (SyncTable, JSONObject) {
    var wire = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(row))
    wire["extra"] = nil
    wire["server_seq"] = .integer(serverSeq)
    return (Record.table, wire)
}

@Suite(.timeLimit(.minutes(1))) struct CascadeTests {
    private let root = TemporaryRoot()

    private func queuedChange(_ store: CrosstuneStore, _ table: SyncTable, _ id: String) async throws -> OutboxEntry? {
        try await store.pendingChanges(limit: 50).first { $0.tableName == table && $0.rowID == id }
    }

    @Test func aTuneDeleteUnfilesItsRecordingsAndNamesNoneOfThem() async throws {
        let store = try root.open()
        try await store.write { writer in
            try writer.put(Tune(id: "t1", createdAt: noon, title: "Cooley's"), at: noon)
            try writer.put(UserTune(id: "ut1", createdAt: noon, tuneID: "t1", status: "known"), at: noon)
            try writer.put(TuneList(id: "l1", createdAt: noon, name: "Reels"), at: noon)
            try writer.put(ListItem(id: "i1", createdAt: noon, listID: "l1", userTuneID: "ut1"), at: noon)
            try writer.put(
                RecordingLink(
                    id: "k1", createdAt: noon, tuneID: "t1", url: "https://youtu.be/abc", provider: "youtube"),
                at: noon)
            try writer.put(
                Recording(id: "r1", createdAt: noon, tuneID: "t1", source: "microphone", addedAt: noon), at: noon)
            try writer.put(
                RecordingLoop(id: "p1", createdAt: noon, recordingID: "r1", startMs: 0, endMs: 1000, color: 1),
                at: noon)
            try writer.put(
                Recording(id: "r2", createdAt: noon, tuneID: "t1", source: "microphone", addedAt: noon), at: noon)
            try writer.tombstone(Recording.self, id: "r2", at: later(1))
            try OutboxEntry.deleteAll(writer.db)
        }

        let refs = try await store.write { writer in try writer.deleteCascading(.tunes, id: "t1", at: later(60_000)) }

        #expect(
            refs == [
                RowRef(table: .listItems, id: "i1"), RowRef(table: .userTunes, id: "ut1"),
                RowRef(table: .recordingLinks, id: "k1"),
            ])
        let tuneChange = try #require(try await queuedChange(store, .tunes, "t1"))
        #expect(tuneChange.op == .delete)
        #expect(Set(tuneChange.cascaded ?? []) == Set(refs))
        let filed = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(filed.tuneID == nil)
        #expect(filed.deletedAt == nil)
        #expect(filed.updatedAt == noon)
        #expect(try await queuedChange(store, .recordings, "r1") == nil)
        #expect(try await store.read { db in try RecordingLoop.fetchOne(db, key: "p1") }?.deletedAt == nil)
        let alreadyDeleted = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r2") })
        #expect(alreadyDeleted.tuneID == "t1")
    }

    @Test func anUnfiledRecordingKeepsItsFileAndQueuedUpload() async throws {
        let store = try root.open()
        try await store.write { writer in
            try writer.put(Tune(id: "t1", createdAt: noon, title: "Cooley's"), at: noon)
            try writer.put(
                Recording(id: "r1", createdAt: noon, tuneID: "t1", source: "microphone", addedAt: noon), at: noon)
            try RecordingFile(id: "r1", localState: .captured, fileName: "r1.m4a", updatedAt: noon).insert(writer.db)
            try writer.keepLocalUntilSubscribed(["r1"])
        }
        let upload = try #require(try await queuedChange(store, .recordings, "r1"))

        try await store.writeDroppingFiles { writer in try writer.deleteCascading(.tunes, id: "t1", at: later(60_000)) }

        #expect(try await store.read { db in try Recording.fetchOne(db, key: "r1") }?.tuneID == nil)
        #expect(try await queuedChange(store, .recordings, "r1") == upload)
        #expect(try await store.read { db in try RecordingFile.fetchOne(db, key: "r1") }?.fileName == "r1.m4a")
        #expect(try await store.read { db in try StoreWriter.localOnlyRows(in: db) } == ["r1"])
    }

    @Test func aListDeleteNamesItsListItems() async throws {
        let store = try root.open()
        try await store.write { writer in
            try writer.put(Tune(id: "t1", createdAt: noon, title: "Cooley's"), at: noon)
            try writer.put(UserTune(id: "ut1", createdAt: noon, tuneID: "t1", status: "known"), at: noon)
            try writer.put(TuneList(id: "l1", createdAt: noon, name: "Reels"), at: noon)
            try writer.put(ListItem(id: "i1", createdAt: noon, listID: "l1", userTuneID: "ut1"), at: noon)
            try writer.put(ListItem(id: "i2", createdAt: noon, listID: "l1", userTuneID: "ut1"), at: noon)
            try writer.tombstone(ListItem.self, id: "i2", at: later(1))
            try OutboxEntry.deleteAll(writer.db)
        }
        let deleteTime = later(60_000)

        let refs = try await store.write { writer in try writer.deleteCascading(.lists, id: "l1", at: deleteTime) }

        #expect(refs == [RowRef(table: .listItems, id: "i1")])
        let listChange = try #require(try await queuedChange(store, .lists, "l1"))
        #expect(listChange.op == .delete)
        #expect(listChange.cascaded == refs)
        #expect(try await store.read { db in try ListItem.fetchOne(db, key: "i1") }?.deletedAt == deleteTime)
        #expect(try await queuedChange(store, .listItems, "i1") == nil)
        #expect(try await store.read { db in try UserTune.fetchOne(db, key: "ut1") }?.deletedAt == nil)
    }

    @Test func aRecordingDeleteNamesItsLoopsLoopsFirst() async throws {
        let store = try root.open()
        try await store.write { writer in
            try writer.put(
                Recording(id: "r1", createdAt: noon, tuneID: nil, source: "microphone", addedAt: noon), at: noon)
            try writer.put(
                RecordingLoop(id: "p1", createdAt: noon, recordingID: "r1", startMs: 0, endMs: 1000, color: 1),
                at: noon)
            try writer.keepLocalUntilSubscribed(["r1"])
            try OutboxEntry.deleteAll(writer.db)
        }
        let deleteTime = later(60_000)

        let refs = try await store.writeDroppingFiles { writer in
            try writer.deleteCascading(.recordings, id: "r1", at: deleteTime)
        }

        #expect(refs == [RowRef(table: .recordingLoops, id: "p1")])
        let recordingChange = try #require(try await queuedChange(store, .recordings, "r1"))
        #expect(recordingChange.op == .delete)
        #expect(recordingChange.cascaded == refs)
        #expect(try await store.read { db in try RecordingLoop.fetchOne(db, key: "p1") }?.deletedAt == deleteTime)
        #expect(try await store.meta(.localOnlyRows, as: [String].self) == [])
    }

    /// A revival this device was waiting to send is moot once the musician deletes the tune here.
    @Test func aLocalTuneDeleteClearsTheRevivalHold() async throws {
        let store = try root.open()
        try await store.write { writer in
            try writer.put(Tune(id: "t1", createdAt: noon, title: "Cooley's"), at: noon)
            try writer.put(UserTune(id: "ut1", createdAt: noon, tuneID: "t1", status: "known"), at: noon)
            try writer.put(
                RecordingLink(
                    id: "k1", createdAt: noon, tuneID: "t1", url: "https://youtu.be/abc", provider: "youtube"),
                at: noon)
            try OutboxEntry.deleteAll(writer.db)
            var userTune = try #require(try UserTune.fetchOne(writer.db, key: "ut1"))
            userTune.notes = "Long B part"
            try writer.put(userTune, at: later(1_000))
            try writer.holdForRevival(["t1"])
        }

        try await store.writeDroppingFiles { writer in try writer.deleteCascading(.tunes, id: "t1", at: later(60_000)) }

        #expect(try await store.read { db in try StoreWriter.revivalHeldTuneIDs(in: db) }.isEmpty)
    }

    /// A recording the musician deletes while its tune waits for a revival stays deleted when the
    /// tune comes back: neither sent again nor kept for the hold.
    @Test func aRecordingDeletedUnderAHeldTuneStaysDeletedWhenTheTuneIsRevived() async throws {
        let store = try root.open()
        let tune = Tune(id: "t1", createdAt: noon, title: "Cooley's")
        let recording = Recording(id: "r1", createdAt: noon, tuneID: "t1", source: "microphone", addedAt: noon)
        try await store.write { writer in
            try writer.put(tune, at: noon)
            try writer.put(UserTune(id: "ut1", createdAt: noon, tuneID: "t1", status: "known"), at: noon)
            try writer.put(recording, at: noon)
            try OutboxEntry.deleteAll(writer.db)
            var edited = tune
            edited.title = "Cooley's Reel"
            try writer.put(edited, at: later(2_000))
        }
        var deletedTune = tune
        deletedTune.updatedAt = later(1_000)
        deletedTune.deletedAt = later(1_000)
        var unfiledRecording = recording
        unfiledRecording.tuneID = nil
        unfiledRecording.updatedAt = later(1_000)
        let page = [try pulledRow(deletedTune, serverSeq: 10), try pulledRow(unfiledRecording, serverSeq: 11)]
        try await store.write { writer in try writer.applyPullPage(rows: page, nextSince: 11) }
        #expect(try await store.read { db in try StoreWriter.revivalHeldTuneIDs(in: db) } == ["t1"])
        #expect(try await store.read { db in try Recording.fetchOne(db, key: "r1") }?.tuneID == "t1")

        try await store.writeDroppingFiles { writer in _ = try writer.deleteRecordings(["r1"], at: later(3_000)) }
        let sent = try await store.pendingChanges(limit: 10).filter { $0.tableName == .tunes }
        var revivedTune = tune
        revivedTune.updatedAt = later(2_000)
        let revived = PushResult(
            table: .tunes, id: "t1", status: .applied, row: try pulledRow(revivedTune, serverSeq: 12).1, revived: true)
        try await store.writeDroppingFiles { writer in
            try writer.applyPushResults(sent: sent, results: [revived], at: later(4_000))
        }

        #expect(try await store.read { db in try StoreWriter.revivalHeldTuneIDs(in: db) }.isEmpty)
        #expect(try await store.read { db in try Recording.fetchOne(db, key: "r1") }?.deletedAt == later(3_000))
        #expect(try await queuedChange(store, .recordings, "r1")?.op == .delete)
        #expect(try await queuedChange(store, .userTunes, "ut1")?.op == .upsert)
    }
}
