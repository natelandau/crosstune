import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import GRDB
import Testing

@testable import CrosstuneStore

private func serverTune(id: String, title: String, serverSeq: Int64 = 1) -> JSONObject {
    [
        "id": .string(id),
        "created_at": .string(noon.iso),
        "updated_at": .string(noon.iso),
        "deleted_at": .null,
        "server_seq": .integer(serverSeq),
        "owner_user_id": .string("server-user"),
        "title": .string(title),
        "alternate_titles": .array([]),
        "genre": .null,
        "tune_type": .null,
        "modes": .array([]),
        "composer": .null,
        "lyrics": .null,
        "key": .null,
        "part_structure": .null,
        "time_signature": .null,
        "is_crooked": .bool(false),
        "tunings": .object([:]),
    ]
}

private func serverRecording(_ extra: JSONObject) -> JSONObject {
    [
        "id": .string("r1"), "created_at": .string(noon.iso), "updated_at": .string(noon.iso),
        "deleted_at": .null, "server_seq": .integer(2), "source": .string("microphone"),
        "added_at": .string(noon.iso), "state": .string("ready"), "position": .integer(0),
        "isolate_effect": .string("mute"), "isolate_low_hz": .integer(300),
    ].merging(extra) { _, new in new }
}

/// Puts a tune and its user tune in one transaction, as the create-tune command will, so the
/// outbox holds one entry for each in that order.
private func createTune(_ store: CrosstuneStore, title: String) async throws -> (tune: Tune, userTune: UserTune) {
    let tune = Tune(createdAt: noon, title: title)
    let userTune = UserTune(createdAt: noon, tuneID: tune.id, status: "known")
    try await store.write { writer in
        try writer.put(tune, at: noon)
        try writer.put(userTune, at: noon)
    }
    return (tune, userTune)
}

@Suite(.timeLimit(.minutes(1))) struct ApplyPushResultsTests {
    @Test func storesTheServerRowAndClearsTheEntryOnApplied() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let (tune, userTune) = try await createTune(store, title: "X")
        let sent = try await store.pendingChanges(limit: 10)

        try await store.write { writer in
            try writer.applyPushResults(
                sent: sent,
                results: [
                    PushResult(
                        table: .tunes, id: tune.id, status: .applied,
                        row: serverTune(id: tune.id, title: "X", serverSeq: 44)),
                    PushResult(table: .userTunes, id: userTune.id, status: .applied),
                ])
        }

        let stored = try await store.read { db in try Tune.fetchOne(db, key: tune.id) }
        #expect(stored?.serverSeq == 44)
        #expect(stored?.extra == [:])
        #expect(try await store.pendingChangeCount() == 0)
    }

    @Test func dropsARejectedEventWithoutReportingIt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let view = ScanView(createdAt: noon, tuneID: "t1", context: "tune", startedAt: noon, viewedMs: 3_000)
        try await store.write { writer in try writer.record(view) }
        let sent = try await store.pendingChanges(limit: 10)

        let result = try await store.write { writer in
            try writer.applyPushResults(
                sent: sent,
                results: [
                    PushResult(table: .scanViews, id: view.id, status: .invalid, reason: "missing parent: tune")
                ])
        }

        #expect(result.invalid == [])
        #expect(result.settled == 1)
        #expect(try await store.pendingChangeCount() == 0)
        let (views, rejected) = try await store.read { db in
            (try ScanView.fetchCount(db), try MetaKey.invalidChanges.value(in: db, as: Int.self))
        }
        #expect(views == 0)
        #expect(rejected == nil)
    }

    @Test func leavesAnEntryWrittenInTheSameMillisecondAsTheBatchItFollows() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let (tune, userTune) = try await createTune(store, title: "v1")
        let sent = try await store.pendingChanges(limit: 10)
        var updated = tune
        updated.title = "v2"
        try await store.write { [updated] writer in try writer.put(updated, at: noon) }

        try await store.write { writer in
            try writer.applyPushResults(
                sent: sent,
                results: [
                    PushResult(table: .tunes, id: tune.id, status: .applied, row: serverTune(id: tune.id, title: "v1")),
                    PushResult(table: .userTunes, id: userTune.id, status: .applied),
                ])
        }

        let pending = try await store.pendingChanges(limit: 10).first { $0.rowID == tune.id }
        #expect(try await store.read { db in try Tune.fetchOne(db, key: tune.id) }?.title == "v2")
        #expect(pending?.data?["title"] == .string("v2"))
        // The server takes only a strictly newer write, so the retry must not tie the first.
        let tuneSent = sent.first { $0.rowID == tune.id }
        #expect(try #require(pending).updatedAt > #require(tuneSent).updatedAt)
    }

    // MARK: Plan refusals

    private func putRecording(_ store: CrosstuneStore) async throws {
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "r1", createdAt: noon, tuneID: nil, source: "microphone", addedAt: noon,
                    state: "pending_upload"), at: noon)
        }
    }

    private func localOnlyRows(_ store: CrosstuneStore) async throws -> Set<String> {
        try await store.read { db in try StoreWriter.localOnlyRows(in: db) }
    }

    @Test func aPullThatSupersedesALocalOnlyRecordingReleasesIt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store)
        try await store.write { writer in try writer.addLocalOnlyRows(["r1"]) }
        let pulled: JSONObject = [
            "id": .string("r1"), "created_at": .string(noon.iso), "updated_at": .string(later(60_000).iso),
            "deleted_at": .null, "server_seq": .integer(5), "source": .string("microphone"),
            "added_at": .string(noon.iso), "recorded_at": .string(noon.iso), "recorded_precision": .string("time"),
            "position": .integer(0), "state": .string("ready"),
        ]

        try await store.write { writer in try writer.applyPullPage(rows: [(.recordings, pulled)], nextSince: 5) }

        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await store.meta(.localOnlyRows, as: [String].self) == [])
    }

    @Test(arguments: [SyncTable.recordings, .scans])
    func anAppliedResultReleasesALocalOnlyRow(table: SyncTable) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            if table == .recordings {
                try writer.put(Recording(id: "f1", createdAt: noon, tuneID: nil, source: "microphone"), at: noon)
            } else {
                try writer.put(ScanRecord(id: "f1", createdAt: noon, tuneID: "t2", width: 600, height: 800), at: noon)
            }
            try writer.addLocalOnlyRows(["f1"])
        }
        let sent = try await store.pendingChanges(limit: 10)

        try await store.write { writer in
            try writer.applyPushResults(sent: sent, results: [PushResult(table: table, id: "f1", status: .applied)])
        }

        #expect(try await store.meta(.localOnlyRows, as: [String].self) == [])
    }

    @Test func aRefusedDeleteOfALocalOnlyRecordingTheServerNeverStoredReleasesIt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store)
        try await store.write { writer in
            try writer.addLocalOnlyRows(["r1"])
            try writer.tombstone(Recording.self, id: "r1", at: later(1_000))
        }
        let sent = try await store.pendingChanges(limit: 10, recordingLimit: 0)

        let result = try await store.write { writer in
            try writer.applyPushResults(
                sent: sent, results: [PushResult(table: .recordings, id: "r1", status: .invalid, reason: "not found")])
        }

        #expect(sent.map(\.op) == [.delete])
        #expect(result.invalid == [])
        #expect(result.settled == 1)
        #expect(try await store.pendingChangeCount() == 0)
        #expect(try await localOnlyRows(store).isEmpty)
    }

    @Test func aScanTheServerRefusedForPremiumStaysLocalWithItsEntryAndFile() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try writer.put(ScanRecord(id: "p1", createdAt: noon, tuneID: "t2", width: 600, height: 800), at: noon)
            try ScanFile(scanID: "p1", fileName: "p1.jpg", origin: .captured).insert(writer.db)
        }
        let sent = try await store.pendingChanges(limit: 10)

        let result = try await store.write { writer in
            try writer.applyPushResults(
                sent: sent,
                results: [PushResult(table: .scans, id: "p1", status: .invalid, reason: premiumRequiredReason)])
        }

        #expect(result.invalid == [])
        #expect(result.settled == 0)
        #expect(result.keptLocal == ["p1"])
        #expect(try await localOnlyRows(store) == ["p1"])
        #expect(try await store.pendingChanges(limit: 10).map(\.rowID) == ["p1"])
        #expect(try await store.pendingChanges(limit: 10, recordingLimit: 0).map(\.rowID) == ["p1"])
        let file = try await store.read { db in try ScanFile.fetchOne(db, key: "p1") }
        #expect(file?.error == nil)
    }

    /// The held recordings, oldest first: a split parent, one whose delete is queued, then `older` and
    /// `newer`, queued newest first.
    @Test(
        arguments: [
            (nil, ["newer", "older", "deleted", "split"]),
            (2, ["newer", "older", "deleted"]),
            (1, ["older", "deleted"]),
            (0, ["deleted"]),
        ] as [(Int?, [String])])
    func theRoomBoundsTheHeldRecordingsARead(room: Int?, sent: [String]) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            for (id, age) in [("newer", 4), ("older", 3), ("deleted", 2), ("split", 1)] as [(String, Int64)] {
                try writer.put(
                    Recording(
                        id: id, createdAt: later(age), tuneID: nil, source: "microphone", addedAt: noon,
                        splitID: id == "split" ? "split-1" : nil))
            }
            try writer.addLocalOnlyRows(["newer", "older", "deleted", "split"])
            try writer.tombstone(Recording.self, id: "deleted")
        }

        #expect(try await store.pendingChanges(limit: 10, recordingLimit: room).map(\.rowID) == sent)
    }
}

/// Whether a pushed field reads as stored when the server writes it back in its own format.
@Test(
    arguments: [
        (JSONValue.string("2026-09-21T02:15:40.123Z"), JSONValue.string("2026-09-21T02:15:40.123999+00:00"), true),
        (.string("2026-09-21T02:15:40.123Z"), .string("2026-09-21T02:15:40.124Z"), false),
        (.integer(80), .number(80), true),
        (.integer(80), .number(80.5), false),
        (.array([.string("Ann")]), .array([.string("Ann"), .string("Bo")]), false),
        (.null, .array([]), false),
        (.string("Ann"), .string("ann"), false),
    ])
func aPushedFieldReadsAsStoredOnlyWithTheSameValue(sent: JSONValue, stored: JSONValue, same: Bool) {
    #expect(StoreWriter.sameStoredValue(sent, stored) == same)
}

@Suite(.timeLimit(.minutes(1))) struct ApplyPullPageTests {
    @Test func aPulledRecordingWithoutIsMonoKeepsTheStoredValue() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        func fetch() async throws -> Recording {
            try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        }

        try await store.write { writer in
            try writer.applyPullPage(rows: [(.recordings, serverRecording(["is_mono": .bool(true)]))], nextSince: 2)
        }
        #expect(try await fetch().isMono == true)

        try await store.write { writer in
            try writer.applyPullPage(rows: [(.recordings, serverRecording([:]))], nextSince: 3)
        }
        var row = try await fetch()
        #expect(row.isMono == true)
        #expect(row.isolateEffect == "mute" && row.isolateLowHz == 300 && row.isolateHighHz == 16000)

        try await store.write { writer in
            try writer.applyPullPage(rows: [(.recordings, serverRecording(["is_mono": .null]))], nextSince: 4)
        }
        row = try await fetch()
        #expect(row.isMono == true)

        try await store.write { writer in
            try writer.applyPullPage(rows: [(.recordings, serverRecording(["is_mono": .bool(false)]))], nextSince: 5)
        }
        #expect(try await fetch().isMono == false)
    }

    @Test func aPulledRecordingWithAnUnknownIsolateEffectKeepsItAndReadsAsSolo() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try writer.applyPullPage(
                rows: [(.recordings, serverRecording(["isolate_effect": .string("duck")]))], nextSince: 2)
        }
        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.isolateEffect == "duck")
        #expect(row.isolate.effect == .solo)
    }

    @Test func appliesPulledPlaces() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let place: JSONObject = [
            "id": .string("place-1"), "created_at": .string(noon.iso), "updated_at": .string(noon.iso),
            "deleted_at": .null, "server_seq": .integer(4), "user_id": .string("server-user"),
            "name": .string("The Down Home"), "lat": .number(36.3), "lon": .number(-82.4),
            "address": .string("300 W Main St, Johnson City, TN"), "apple_place_id": .null, "icon": .string("pin"),
        ]
        let recording: JSONObject = [
            "id": .string("recording-1"), "created_at": .string(noon.iso), "updated_at": .string(noon.iso),
            "deleted_at": .null, "server_seq": .integer(5), "user_id": .string("server-user"),
            "source": .string("microphone"), "added_at": .string(noon.iso), "state": .string("ready"),
            "place_lat": .number(36.3),
            "place_lon": .number(-82.4), "place_id": .string("place-1"), "place_origin": .string("device"),
        ]

        try await store.write { writer in
            try writer.applyPullPage(rows: [(.places, place), (.recordings, recording)], nextSince: 5)
        }

        let stored = try #require(try await store.read { db in try SavedPlace.fetchOne(db, key: "place-1") })
        #expect(stored.name == "The Down Home")
        #expect(stored.lat == 36.3)
        #expect(stored.lon == -82.4)
        #expect(stored.address == "300 W Main St, Johnson City, TN")
        #expect(stored.applePlaceID == nil)
        #expect(stored.serverSeq == 4)
        #expect(stored.extra == ["icon": .string("pin")])
        let linked = try #require(try await store.read { db in try Recording.fetchOne(db, key: "recording-1") })
        #expect(linked.placeID == "place-1")
        #expect(linked.placeOrigin == "device")
        #expect(linked.extra.isEmpty)
        #expect(try await store.pendingChangeCount() == 0)
    }

    @Test func appliesAScrubbedTombstone() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let placeholder = Vocabulary.tombstoneURL
        let tune = serverTune(id: "gone", title: "deleted", serverSeq: 6).merging([
            "deleted_at": .string(noon.iso), "alternate_titles": .array([]), "genre": .null,
            "tune_type": .null, "composer": .null, "lyrics": .null, "key": .null,
            "part_structure": .null, "time_signature": .null, "tunings": .object([:]),
        ]) { _, new in new }
        let link: JSONObject = [
            "id": .string("gone-link"), "created_at": .string(noon.iso), "updated_at": .string(noon.iso),
            "deleted_at": .string(noon.iso), "server_seq": .integer(7),
            "added_by_user_id": .string("server-user"), "tune_id": .string("gone"),
            "url": .string(placeholder), "provider": .string("other"), "provider_ref": .null,
            "title": .null, "artwork_url": .null, "position": .integer(0),
        ]
        let recording: JSONObject = [
            "id": .string("gone-recording"), "created_at": .string(noon.iso),
            "updated_at": .string(noon.iso), "deleted_at": .string(noon.iso), "server_seq": .integer(8),
            "user_id": .string("server-user"), "tune_id": .null, "label": .null,
            "source": .string("import"), "origin": .string("slippery_hill"), "origin_url": .string(placeholder),
            "added_at": .string(noon.iso), "recorded_at": .string(noon.iso),
            "recorded_precision": .string("time"), "position": .integer(0), "state": .string("ready"),
            "duration_ms": .null, "playback_mime": .null, "playback_bytes": .null, "error": .null,
            "trim_start_ms": .integer(0), "trim_end_ms": .null, "speed_percent": .integer(100),
            "pitch_cents": .integer(0), "source_duration_ms": .null, "playback_start_ms": .null,
            "playback_end_ms": .null, "playback_rev": .null, "peaks_rev": .null,
        ]

        try await store.write { writer in
            try writer.applyPullPage(
                rows: [(.tunes, tune), (.recordingLinks, link), (.recordings, recording)], nextSince: 8)
        }

        let stored = try #require(try await store.read { db in try Tune.fetchOne(db, key: "gone") })
        #expect(stored.title == "deleted")
        #expect(stored.deletedAt == noon)
        #expect(stored.alternateTitles.isEmpty)
        #expect(stored.genre == nil)
        #expect(stored.tuneType == nil)
        #expect(stored.composer == nil)
        #expect(stored.lyrics == nil)
        #expect(stored.key == nil)
        #expect(stored.partStructure == nil)
        #expect(stored.timeSignature == nil)
        #expect(stored.tunings.isEmpty)
        let storedLink = try #require(try await store.read { db in try RecordingLink.fetchOne(db, key: "gone-link") })
        #expect(storedLink.url == placeholder)
        #expect(storedLink.providerRef == nil)
        #expect(storedLink.title == nil)
        #expect(storedLink.artworkURL == nil)
        #expect(storedLink.deletedAt == noon)
        let storedRecording = try #require(
            try await store.read { db in try Recording.fetchOne(db, key: "gone-recording") })
        #expect(storedRecording.originURL == placeholder)
        #expect(storedRecording.label == nil)
        #expect(storedRecording.error == nil)
        #expect(storedRecording.deletedAt == noon)
        #expect(try await store.meta(.pullCursor, as: Int64.self) == 8)
    }

    /// The server clears a value that its own job filled only for a change that names the version with
    /// that value, so a recording never names a version that the waiting change was not made from.
    @Test func aSkippedRecordingKeepsTheVersionThisDeviceHolds() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try writer.applyPullPage(rows: [(.recordings, serverRecording([:]))], nextSince: 2)
            var recording = try #require(try Recording.fetchOne(writer.db, key: "r1"))
            recording.label = "Mine"
            try writer.put(recording, at: later(5))
            let filled = serverRecording(["server_seq": .integer(3), "updated_at": .string(later(1).iso)])
            try writer.applyPullPage(rows: [(.recordings, filled)], nextSince: 3)
        }

        let stored = try await store.read { db in try Recording.fetchOne(db, key: "r1") }
        #expect(stored?.label == "Mine")
        #expect(stored?.serverSeq == 2)
    }
}
