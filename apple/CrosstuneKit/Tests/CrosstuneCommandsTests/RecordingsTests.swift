import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import GRDB
import Testing

@testable import CrosstuneCommands

struct DefaultRecordingLabelTests {
    @Test func namesARecordingForItsLocalStartTimeToTheMinute() throws {
        let denver = try #require(TimeZone(identifier: "America/Denver"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = denver
        let date = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 9, day: 14, hour: 9, minute: 5, second: 59)))

        #expect(defaultRecordingLabel(recordedAt: Timestamp(date), timeZone: denver) == "2026-09-14 09:05")
    }

    @Test func formatsMidnightAndSingleDigitFieldsZeroPadded() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        let midnight = try #require(Timestamp(iso: "2026-01-02T00:03:00.000Z"))

        #expect(defaultRecordingLabel(recordedAt: midnight, timeZone: utc) == "2026-01-02 00:03")
    }
}

@Suite(.timeLimit(.minutes(1))) struct UpdateRecordingTests {
    @Test func updatesLabelAndTuneAndQueuesTheRow() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, _) = try await commands.createTune(TuneInput(title: "X"), userTune: UserTuneInput(status: "known"))
        let recordingID = try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: .now)).id
        }

        try await commands.updateRecording(recordingID, label: .value("Recording 2"), tuneID: .value(tuneID))

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: recordingID) })
        #expect(row.label == "Recording 2")
        #expect(row.tuneID == tuneID)
        let queued = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == recordingID })
        #expect(queued.data?["label"] == .string("Recording 2"))
        #expect(queued.data?["tune_id"] == .string(tuneID))
    }

    @Test func attachingToATunePositionsAfterItsExistingRecordings() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, _) = try await commands.createTune(TuneInput(title: "X"), userTune: UserTuneInput(status: "known"))
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: tuneID, source: "microphone", addedAt: .now))
            try writer.put(Recording(id: "r2", tuneID: nil, source: "microphone", addedAt: .now))
        }

        try await commands.updateRecording("r2", tuneID: .value(tuneID))

        #expect(try await store.read { db in try Recording.fetchOne(db, key: "r2") }?.position == 1)
    }

    @Test func detachingFromATuneKeepsItsPosition() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, _) = try await commands.createTune(TuneInput(title: "X"), userTune: UserTuneInput(status: "known"))
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: tuneID, source: "microphone", addedAt: .now, position: 3))
        }

        try await commands.updateRecording("r1", tuneID: .value(nil))

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.tuneID == nil)
        #expect(row.position == 3)
    }

    @Test func putsAFailedUploadBackInTheQueueWhenTheRecordingIsEdited() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: .now))
            try RecordingFile(id: "r1", localState: .failedUpload, error: "bad type").insert(writer.db)
        }

        try await commands.updateRecording("r1", label: .value("Recording 3"))

        let file = try #require(try await store.read { db in try RecordingFile.fetchOne(db, key: "r1") })
        #expect(file.localState == .captured)
        #expect(file.error == nil)
    }

    @Test func pickingAPlaceWritesNameAndCoordinatesAndClearsAccuracy() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "r1", tuneID: nil, source: "microphone", addedAt: .now, placeLat: 1.5, placeLon: 2.5,
                    placeAccuracyM: 9))
        }

        let place = RecordingPlace(name: "Denver, CO", coordinate: Coordinate(lat: 39.7392364, lon: -104.984862))
        try await commands.updateRecording("r1", place: .value(place))

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.placeName == "Denver, CO")
        #expect(row.placeLat == 39.7392364)
        #expect(row.placeLon == -104.984862)
        #expect(row.placeAccuracyM == nil)
        #expect(row.place == place)
        let queued = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == "r1" })
        #expect(queued.data?["place_name"] == .string("Denver, CO"))
        #expect(queued.data?["place_accuracy_m"] == .null)
    }

    @Test func clearingThePlaceClearsAllFourColumns() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "r1", tuneID: nil, source: "microphone", addedAt: .now, placeName: "Denver, CO",
                    placeLat: 1.5, placeLon: 2.5, placeAccuracyM: 9))
        }

        try await commands.updateRecording("r1", place: .value(nil))

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.placeName == nil)
        #expect(row.placeLat == nil)
        #expect(row.placeLon == nil)
        #expect(row.placeAccuracyM == nil)
        #expect(row.place == nil)
    }

    @Test func updatingNotesAndPlayersTrimsNothingElse() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "r1", tuneID: nil, source: "microphone", addedAt: .now, label: "Recording", trimStartMs: 500,
                    speedPercent: 80, placeName: "Denver, CO", placeLat: 1.5, placeLon: 2.5, placeAccuracyM: 9))
        }

        try await commands.updateRecording("r1", notes: .value("Slow set"), playerNames: .value(["Ann", "Bo"]))

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.notes == "Slow set")
        #expect(row.playerNames == ["Ann", "Bo"])
        #expect(row.players == "Ann, Bo")
        #expect(row.label == "Recording")
        #expect(row.trimStartMs == 500)
        #expect(row.speedPercent == 80)
        #expect(row.placeName == "Denver, CO")
        #expect(row.placeLat == 1.5)
        #expect(row.placeLon == 2.5)
        #expect(row.placeAccuracyM == 9)

        try await commands.updateRecording("r1", notes: .value(nil))
        let cleared = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(cleared.notes == nil)
        #expect(cleared.playerNames == ["Ann", "Bo"])
        #expect(cleared.players == "Ann, Bo")
    }

    @Test func setsTidiedPlayersWithTheirTextAndSendsBoth() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", players: "Old text"))
        }
        let long = String(repeating: "x", count: 190)

        try await commands.updateRecording("r1", playerNames: .value([" Ann ", "ann", "Bo, Cy", long]))

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.playerNames == ["Ann", "Bo", "Cy", long])
        // The text holds the whole names that fit the column, never a cut name.
        #expect(row.players == "Ann, Bo, Cy")
        let data = try #require(try await store.pendingChanges(limit: 10).last?.data)
        #expect(data["player_names"] == .array([.string("Ann"), .string("Bo"), .string("Cy"), .string(long)]))
        #expect(data["players"] == .string("Ann, Bo, Cy"))

        try await commands.updateRecording("r1", playerNames: .value([]))
        let cleared = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(cleared.playerNames == [])
        #expect(cleared.players == nil)
        let clearedData = try #require(try await store.pendingChanges(limit: 10).last?.data)
        #expect(clearedData["player_names"] == .array([]))
        #expect(clearedData["players"] == .null)
    }

    @Test func setsAndClearsTheSourceItsLinkAndTheKey() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone")) }

        try await commands.updateRecording(
            "r1", sourceName: .value("Slippery-Hill"), sourceURL: .value("https://x.test"), key: .value("D"))
        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.sourceName == "Slippery-Hill")
        #expect(row.sourceURL == "https://x.test")
        #expect(row.key == "D")

        try await commands.updateRecording("r1", sourceURL: .value(nil), key: .value(nil))
        let cleared = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(cleared.sourceName == "Slippery-Hill")
        #expect(cleared.sourceURL == nil)
        #expect(cleared.key == nil)
    }

    @Test func setsTheModeWithTheKeyAndKeepsItWhenTheKeyClears() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone")) }
        func stored() async throws -> Recording {
            try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        }

        try await commands.updateRecording("r1", key: .value("D"), mode: .value("major"))
        #expect(try await stored().key == "D")
        #expect(try await stored().mode == "major")

        // A new key alone keeps the mode.
        try await commands.updateRecording("r1", key: .value("A"))
        #expect(try await stored().mode == "major")

        // A cleared key keeps its mode, as a tune's does.
        try await commands.updateRecording("r1", key: .value(nil))
        #expect(try await stored().key == nil)
        #expect(try await stored().mode == "major")

        try await commands.updateRecording("r1", mode: .value(nil))
        #expect(try await stored().mode == nil)
    }

    @Test func rejectsMovingARecordingToADeletedTuneAndLeavesTheRowUnchanged() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, _) = try await commands.createTune(TuneInput(title: "X"), userTune: UserTuneInput(status: "known"))
        try await commands.deleteTune(tuneID, deleteRecordings: false)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: .now))
        }
        let before = try await store.read { db in try Recording.fetchOne(db, key: "r1") }

        await #expect(throws: CommandError.tuneNotFound) {
            try await commands.updateRecording("r1", tuneID: .value(tuneID))
        }
        #expect(try await store.read { db in try Recording.fetchOne(db, key: "r1") } == before)
    }

    @Test func updatingIsolateAndMonoQueuesOneChangeWithTheFlatFields() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: .now))
        }
        let setting = IsolateSetting(effect: .mute, panStart: -30, panEnd: 40, lowHz: 100, highHz: 5000)

        try await commands.updateRecording("r1", isolate: .value(setting), isMono: .value(true))

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.isolate == setting)
        #expect(row.isMono == true)
        #expect(try await store.pendingChangeCount() == 1)
        let data = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == "r1" }?.data)
        #expect(data["isolate_effect"] == .string("mute"))
        #expect(data["isolate_pan_start"] == .integer(-30))
        #expect(data["isolate_pan_end"] == .integer(40))
        #expect(data["isolate_low_hz"] == .integer(100))
        #expect(data["isolate_high_hz"] == .integer(5000))
        #expect(data["is_mono"] == .bool(true))

        try await commands.updateRecording("r1", label: .value("x"))
        let kept = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(kept.isolate == setting && kept.isMono == true)
    }

    @Test func updatingSpeedAndPitchQueuesOneChangeWithoutServerFields() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: .now))
        }

        try await commands.updateRecording(
            "r1", trimStartMs: .value(500), trimEndMs: .value(9000), speedPercent: .value(120),
            pitchCents: .value(-200))

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.trimStartMs == 500)
        #expect(row.trimEndMs == 9000)
        #expect(row.speedPercent == 120)
        #expect(row.pitchCents == -200)
        #expect(try await store.pendingChangeCount() == 1)
        let data = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == "r1" }?.data)
        #expect(data["trim_start_ms"] == .integer(500))
        #expect(data["trim_end_ms"] == .integer(9000))
        #expect(data["speed_percent"] == .integer(120))
        #expect(data["pitch_cents"] == .integer(-200))
        #expect(data.keys.contains("source_duration_ms") == false)
        #expect(data.keys.contains("playback_start_ms") == false)
        #expect(data.keys.contains("playback_end_ms") == false)
        #expect(data.keys.contains("playback_rev") == false)
        #expect(data.keys.contains("peaks_rev") == false)
    }

    @Test func rejectsAMissingOrDeletedRecording() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)

        await #expect(throws: CommandError.recordingNotFound) {
            try await commands.updateRecording("missing", label: .value("X"))
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct DeleteRecordingTests {
    @Test func deletesWithATombstoneAndDropsTheLocalFile() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: .now))
            try RecordingFile(id: "r1", localState: .uploaded).insert(writer.db)
        }

        try await commands.deleteRecording("r1")

        #expect(try await store.read { db in try Recording.fetchOne(db, key: "r1") }?.deletedAt != nil)
        let queued = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == "r1" })
        #expect(queued.op == .delete)
        #expect(try await store.read { db in try RecordingFile.fetchOne(db, key: "r1") } == nil)
    }
}

@Suite(.timeLimit(.minutes(1))) struct ActiveRecordingsForTuneTests {
    @Test func returnsALivesTunesRecordingsInPositionOrderOnly() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, _) = try await commands.createTune(TuneInput(title: "X"), userTune: UserTuneInput(status: "known"))
        try await store.write { writer in
            try writer.put(Recording(id: "r2", tuneID: tuneID, source: "microphone", addedAt: .now, position: 1))
            try writer.put(Recording(id: "r1", tuneID: tuneID, source: "microphone", addedAt: .now, position: 0))
            try writer.put(
                Recording(
                    id: "r3", deletedAt: .now, tuneID: tuneID, source: "microphone", addedAt: .now,
                    position: 2))
        }

        #expect(try await commands.activeRecordingsForTune(tuneID).map(\.id) == ["r1", "r2"])
    }
}

@Suite(.timeLimit(.minutes(1))) struct CaptureCommandsTests {
    @Test func beginningACaptureWritesOnlyTheLocalFileRow() async throws {
        let root = TemporaryRoot()
        let store = try root.open()

        try await Commands(store: store).beginCapture("r1", fileName: "r1.aac", tuneID: "t1", recordedAt: noon)

        let file = try #require(try await store.read { db in try RecordingFile.fetchOne(db, key: "r1") })
        #expect(file.localState == .capturing)
        #expect(file.fileName == "r1.aac")
        #expect(file.tuneID == "t1")
        #expect(file.recordedAt == noon)
        #expect(try await store.read { db in try Recording.fetchCount(db) } == 0)
        #expect(try await store.pendingChangeCount() == 0)
    }

    @Test func finishingWritesTheRecordingAndItsCapturedFileTogether() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, _) = try await commands.createTune(TuneInput(title: "X"), userTune: UserTuneInput(status: "known"))
        try await store.write { writer in
            try writer.put(Recording(id: "r0", tuneID: tuneID, source: "microphone", addedAt: noon))
        }
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: tuneID, recordedAt: noon)

        let savedAt = try await commands.finishCapture("r1", fileName: "r1.m4a", bytes: 1234, durationMs: 5000)

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(savedAt == row.updatedAt)
        #expect(row.tuneID == tuneID)
        #expect(row.source == "microphone")
        #expect(row.addedAt == noon)
        #expect(row.recordedAt == noon)
        #expect(row.recordedPrecision == RecordingPrecision.time.rawValue)
        #expect(row.label == defaultRecordingLabel(recordedAt: noon))
        #expect(row.position == 1)
        let queued = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == "r1" })
        #expect(queued.data?["added_at"] == .string(noon.iso))
        #expect(queued.data?["recorded_at"] == .string(noon.iso))
        #expect(queued.data?["recorded_precision"] == .string("time"))
        let file = try #require(try await store.read { db in try RecordingFile.fetchOne(db, key: "r1") })
        #expect(file.localState == .captured)
        #expect(file.fileName == "r1.m4a")
        #expect(file.contentType == "audio/mp4")
        #expect(file.bytes == 1234)
        #expect(file.localDurationMs == 5000)
        #expect(file.uploadAttempts == 0)
    }

    @Test func finishingACaptureWithACoordinateWritesItWithoutAName() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: nil, recordedAt: noon)

        try await commands.finishCapture(
            "r1", fileName: "r1.m4a", bytes: 1, durationMs: 1,
            coordinate: Coordinate(lat: 39.7392364, lon: -104.984862, accuracyM: 14))

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.placeName == nil)
        #expect(row.placeLat == 39.7392364)
        #expect(row.placeLon == -104.984862)
        #expect(row.placeAccuracyM == 14)
        #expect(row.place == nil)
    }

    @Test func captureSetsOriginDevice() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: nil, recordedAt: noon)
        try await commands.beginCapture("r2", fileName: "r2.aac", tuneID: nil, recordedAt: noon)

        let savedAt = try #require(
            try await commands.finishCapture(
                "r1", fileName: "r1.m4a", bytes: 1, durationMs: 1,
                coordinate: Coordinate(lat: 1, lon: 2, accuracyM: 14),
                at: noon))
        let noFix = try #require(
            try await commands.finishCapture("r2", fileName: "r2.m4a", bytes: 1, durationMs: 1, at: noon))

        var row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.placeOrigin == "device")
        #expect(row.placeID == nil)
        let queued = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == "r1" })
        #expect(queued.data?["place_origin"] == .string("device"))
        #expect(queued.data?["place_id"] == .null)
        #expect(savedAt == row.updatedAt)
        row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r2") })
        #expect(row.placeOrigin == nil)
        #expect(noFix == row.updatedAt)

        try await commands.addLateFix("r2", coordinate: Coordinate(lat: 3, lon: 4, accuracyM: 20), savedAt: noFix)
        row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r2") })
        #expect(row.placeOrigin == "device")
    }

    @Test func aHandPlaceIsPickedAndClearingItClearsTheOrigin() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "r1", tuneID: nil, source: "microphone", addedAt: .now, placeLat: 1.5, placeLon: 2.5,
                    placeAccuracyM: 9, placeID: "p1", placeOrigin: "device"))
        }

        try await commands.updateRecording(
            "r1", place: .value(RecordingPlace(name: "Denver, CO", coordinate: Coordinate(lat: 39.7, lon: -104.9))))
        var row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.placeOrigin == "picked")
        #expect(row.placeID == nil)

        try await commands.updateRecording("r1", place: .value(nil))
        row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.placeOrigin == nil)
        #expect(row.placeID == nil)
    }

    @Test func aLateFixFillsARecordingWithNoPlaceAndQueuesIt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: nil, recordedAt: noon)
        let savedAt = try #require(
            try await commands.finishCapture("r1", fileName: "r1.m4a", bytes: 1, durationMs: 1, at: noon))
        let fix = Coordinate(lat: 39.7392364, lon: -104.984862, accuracyM: 14)

        #expect(try await commands.addLateFix("r1", coordinate: fix, savedAt: savedAt, at: later(1_000)))

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.placeLat == fix.lat)
        #expect(row.placeLon == fix.lon)
        #expect(row.placeAccuracyM == 14)
        #expect(row.placeName == nil)
        let queued = try await store.read { db in try OutboxEntry.fetchAll(db) }
        #expect(queued.contains { $0.rowID == "r1" && $0.updatedAt == row.updatedAt })
    }

    @Test func aLateFixAfterAnyEditSinceTheSaveIsDropped() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: nil, recordedAt: noon)
        let savedAt = try #require(
            try await commands.finishCapture("r1", fileName: "r1.m4a", bytes: 1, durationMs: 1, at: noon))
        try await commands.updateRecording("r1", place: .value(nil), at: later(500))

        let fix = Coordinate(lat: 39.7392364, lon: -104.984862, accuracyM: 14)
        #expect(try await commands.addLateFix("r1", coordinate: fix, savedAt: savedAt, at: later(1_000)) == false)

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.placeLat == nil)
        #expect(row.placeAccuracyM == nil)
    }

    @Test func aLateFixLeavesAPlacedMissingOrDeletedRecordingAlone() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let fix = Coordinate(lat: 39.7392364, lon: -104.984862, accuracyM: 14)
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "named", tuneID: nil, source: "microphone", addedAt: noon, placeName: "Galax, VA",
                    placeLat: 36.66, placeLon: -80.92), at: noon)
            try writer.put(
                Recording(
                    id: "located", tuneID: nil, source: "microphone", addedAt: noon, placeLat: 36.66,
                    placeLon: -80.92, placeAccuracyM: 30), at: noon)
            var deleted = Recording(id: "deleted", tuneID: nil, source: "microphone", addedAt: noon)
            deleted.deletedAt = noon
            try writer.put(deleted, at: noon)
        }

        for id in ["named", "located", "deleted", "missing"] {
            let savedAt = try await store.read { db in try Recording.fetchOne(db, key: id)?.updatedAt } ?? noon
            #expect(try await commands.addLateFix(id, coordinate: fix, savedAt: savedAt) == false, "\(id)")
        }

        let named = try #require(try await store.read { db in try Recording.fetchOne(db, key: "named") })
        #expect(named.placeLat == 36.66)
        #expect(named.placeAccuracyM == nil)
        let located = try #require(try await store.read { db in try Recording.fetchOne(db, key: "located") })
        #expect(located.placeAccuracyM == 30)
        let deleted = try #require(try await store.read { db in try Recording.fetchOne(db, key: "deleted") })
        #expect(deleted.placeLat == nil)
    }

    @Test func aNewCaptureDefaultsTrimSpeedAndPitch() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: nil, recordedAt: noon)

        try await commands.finishCapture("r1", fileName: "r1.m4a", bytes: 1, durationMs: 1000)

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(row.trimStartMs == 0)
        #expect(row.trimEndMs == nil)
        #expect(row.speedPercent == 100)
        #expect(row.pitchCents == 0)
    }

    @Test func aRepeatedFinishOrOneAfterCancelDoesNothing() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: nil, recordedAt: noon)
        try await commands.finishCapture("r1", fileName: "r1.m4a", bytes: 1, durationMs: 1)

        #expect(try await commands.finishCapture("r1", fileName: "r1.m4a", bytes: 2, durationMs: 2) == nil)

        try await commands.beginCapture("r2", fileName: "r2.aac", tuneID: nil, recordedAt: noon)
        try await commands.cancelCapture("r2")
        #expect(try await commands.finishCapture("r2", fileName: "r2.m4a", bytes: 1, durationMs: 1) == nil)
        #expect(try await store.read { db in try Recording.fetchCount(db) } == 1)
    }

    @Test func cancellingLeavesAFinishedRecordingsFileAlone() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: nil, recordedAt: noon)
        try await commands.finishCapture("r1", fileName: "r1.m4a", bytes: 1, durationMs: 1)

        try await commands.cancelCapture("r1")

        #expect(try await store.read { db in try RecordingFile.fetchOne(db, key: "r1") }?.localState == .captured)
    }

    @Test func addingAnUploadedFileWritesAnUploadRecording() async throws {
        let root = TemporaryRoot()
        let store = try root.open()

        let id = try await Commands(store: store).addUploadedFile(
            fileName: "recording.wav", contentType: nil, bytes: 99, tuneID: nil, label: "Recording", at: noon)

        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: id) })
        #expect(row.source == "upload")
        #expect(row.label == "Recording")
        #expect(row.addedAt == noon)
        #expect(row.recordedAt == nil)
        #expect(row.recordedPrecision == nil)
        let queued = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == id })
        #expect(queued.data?["added_at"] == .string(noon.iso))
        #expect(queued.data?["recorded_at"] == .null)
        #expect(queued.data?["recorded_precision"] == .null)
        let file = try #require(try await store.read { db in try RecordingFile.fetchOne(db, key: id) })
        #expect(file.localState == .captured)
        #expect(file.contentType == "application/octet-stream")
        #expect(file.bytes == 99)
    }
}

@Suite(.timeLimit(.minutes(1))) struct RecordingDateTests {
    private func capturedRecording(_ store: CrosstuneStore) async throws -> String {
        let commands = Commands(store: store)
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: nil, recordedAt: noon)
        try await commands.finishCapture("r1", fileName: "r1.m4a", bytes: 1, durationMs: 1, at: noon)
        return "r1"
    }

    private func row(_ store: CrosstuneStore, _ id: String, sourceLocation: SourceLocation = #_sourceLocation)
        async throws -> Recording
    {
        try #require(try await store.read { db in try Recording.fetchOne(db, key: id) }, sourceLocation: sourceLocation)
    }

    @Test func thePrecisionsAreTheAPIsOwn() {
        #expect(RecordingPrecision.allCases.map(\.rawValue) == Vocabulary.recordingPrecisions)
    }

    @Test func writesAPartialDateAndQueuesItKeepingWhenItWasAdded() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = try await capturedRecording(store)
        let year = try #require(Timestamp(iso: "1937-01-01T00:00:00.000Z"))

        try await Commands(store: store).updateRecordingDate(id, recordedAt: year, precision: .year)

        let saved = try await row(store, id)
        #expect(saved.addedAt == noon)
        #expect(saved.recordedAt == year)
        #expect(saved.recordedPrecision == "year")
        let queued = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == id })
        #expect(queued.data?["recorded_at"] == .string(year.iso))
        #expect(queued.data?["recorded_precision"] == .string("year"))
        #expect(queued.data?["added_at"] == .string(noon.iso))
    }

    @Test func clearsTheRecordedDateAndKeepsWhenItWasAdded() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = try await capturedRecording(store)

        try await Commands(store: store).updateRecordingDate(id, recordedAt: nil, precision: nil)

        let saved = try await row(store, id)
        #expect(saved.addedAt == noon)
        #expect(saved.recordedAt == nil)
        #expect(saved.recordedPrecision == nil)
    }

    @Test func refusesADateWithoutItsPrecisionOrTheReverse() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = try await capturedRecording(store)
        let before = try await row(store, id)
        let commands = Commands(store: store)

        await #expect(throws: CommandError.recordedDateMismatch) {
            try await commands.updateRecordingDate(id, recordedAt: noon, precision: nil)
        }
        await #expect(throws: CommandError.recordedDateMismatch) {
            try await commands.updateRecordingDate(id, recordedAt: nil, precision: .year)
        }
        #expect(try await row(store, id) == before)
        #expect(CommandError.recordedDateMismatch.errorDescription == CommandError.recordedDateMismatchMessage)
    }

    @Test(arguments: [
        ("1937-05-01T00:00:00.000Z", RecordingPrecision.year),
        ("1998-05-02T00:00:00.000Z", .month),
        ("1998-10-03T04:00:00.000Z", .day),
        ("1998-10-03T00:00:00.001Z", .day),
    ])
    func refusesAPartialDateOffTheStartOfItsPeriod(iso: String, precision: RecordingPrecision) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = try await capturedRecording(store)
        let commands = Commands(store: store)
        let at = try #require(Timestamp(iso: iso))
        await #expect(throws: CommandError.recordedDateOffPeriod) {
            try await commands.updateRecordingDate(id, recordedAt: at, precision: precision)
        }
        #expect(try await row(store, id).recordedAt == noon)
    }

    @Test(arguments: [
        ("1937-01-01T00:00:00.000Z", RecordingPrecision.year),
        ("1998-05-01T00:00:00.000Z", .month),
        ("1998-10-03T00:00:00.000Z", .day),
        ("1998-10-03T04:12:30.500Z", .time),
    ])
    func acceptsAPartialDateOnTheStartOfItsPeriod(iso: String, precision: RecordingPrecision) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = try await capturedRecording(store)
        let commands = Commands(store: store)
        let at = try #require(Timestamp(iso: iso))
        try await commands.updateRecordingDate(id, recordedAt: at, precision: precision)
        #expect(try await row(store, id).recordedAt == at)
    }

    @Test func acceptsADateExactlyADayAhead() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = try await capturedRecording(store)
        let commands = Commands(store: store)
        let now = try #require(Timestamp(iso: "2026-10-04T12:00:00.000Z"))
        let edge = try #require(Timestamp(iso: "2026-10-05T00:00:00.000Z"))

        try await commands.updateRecordingDate(id, recordedAt: edge, precision: .day, at: now)
        #expect(try await row(store, id).recordedAt == edge)
        let dayAfter = try #require(Timestamp(iso: "2026-10-06T00:00:00.000Z"))
        await #expect(throws: CommandError.recordedDateFuture) {
            try await commands.updateRecordingDate(id, recordedAt: dayAfter, precision: .day, at: now)
        }
    }

    @Test func refusesAPartialDateMoreThanADayAheadButNotATime() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let id = try await capturedRecording(store)
        let commands = Commands(store: store)
        let now = Timestamp.now
        let ahead = Timestamp(milliseconds: now.milliseconds + 48 * 60 * 60_000)

        let farMonth = try #require(Timestamp(iso: "2999-06-01T00:00:00.000Z"))
        let farYear = try #require(Timestamp(iso: "2999-01-01T00:00:00.000Z"))
        await #expect(throws: CommandError.recordedDateFuture) {
            try await commands.updateRecordingDate(id, recordedAt: farMonth, precision: .month, at: now)
        }
        await #expect(throws: CommandError.recordedDateFuture) {
            try await commands.updateRecordingDate(id, recordedAt: farYear, precision: .year, at: now)
        }
        #expect(try await row(store, id).recordedAt == noon)

        // A captured time saves whatever the device clock says.
        try await commands.updateRecordingDate(id, recordedAt: ahead, precision: .time, at: now)
        #expect(try await row(store, id).recordedAt == ahead)
    }

    @Test func refusesAMissingRecording() async throws {
        let root = TemporaryRoot()
        let store = try root.open()

        await #expect(throws: CommandError.recordingNotFound) {
            try await Commands(store: store).updateRecordingDate("missing", recordedAt: nil, precision: nil)
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct DeletingAudioTests {
    /// A finished recording under `tuneID` with a file of audio in the user's folder, uploaded.
    private func recordingWithAudio(_ store: CrosstuneStore, tuneID: String?) async throws -> URL {
        let commands = Commands(store: store)
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: tuneID, recordedAt: noon)
        try await commands.finishCapture("r1", fileName: "r1.m4a", bytes: 3, durationMs: 1)
        try await markUploaded(store)
        let audio = store.audioFolder.appending(path: "r1.m4a")
        try Data([1, 2, 3]).write(to: audio)
        return audio
    }

    /// Marks every recording's audio as on the server, as a finished upload leaves it.
    private func markUploaded(_ store: CrosstuneStore) async throws {
        try await store.write { writer in
            try RecordingFile.updateAll(writer.db, RecordingFile.CodingKeys.localState.set(to: LocalFileState.uploaded))
        }
    }

    @Test func deletingARecordingDeletesItsPeaksFileToo() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        try await commands.beginCapture("r1", fileName: "r1.aac", tuneID: nil, recordedAt: noon)
        try await commands.finishCapture("r1", fileName: "r1.m4a", bytes: 3, durationMs: 1, peaksFileName: "r1.peaks")
        try await markUploaded(store)
        let peaks = store.audioFolder.appending(path: "r1.peaks")
        try Data([1, 0, 50]).write(to: peaks)

        try await commands.deleteRecording("r1")

        #expect(FileManager.default.fileExists(atPath: peaks.path()) == false)
    }

    @Test func deletingARecordingDeletesItsAudio() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let audio = try await recordingWithAudio(store, tuneID: nil)

        try await Commands(store: store).deleteRecording("r1")

        #expect(FileManager.default.fileExists(atPath: audio.path()) == false)
        #expect(try await store.read { db in try RecordingFile.fetchCount(db) } == 0)
    }

    @Test func deletingATuneKeepsItsRecordingsAudio() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (tuneID, _) = try await commands.createTune(TuneInput(title: "X"), userTune: UserTuneInput(status: "known"))
        let audio = try await recordingWithAudio(store, tuneID: tuneID)

        try await commands.deleteTune(tuneID, deleteRecordings: false)

        #expect(FileManager.default.fileExists(atPath: audio.path()))
        #expect(try await store.read { db in try RecordingFile.fetchCount(db) } == 1)
    }

    @Test func aFailedDeleteKeepsTheAudio() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let audio = try await recordingWithAudio(store, tuneID: nil)

        await #expect(throws: (any Error).self) {
            try await store.writeDroppingFiles { writer in
                try writer.deleteRecording("r1")
                throw CommandError.recordingNotFound
            }
        }

        #expect(FileManager.default.fileExists(atPath: audio.path()))
        #expect(try await store.read { db in try RecordingFile.fetchCount(db) } == 1)
    }
}

@Suite(.timeLimit(.minutes(1))) struct DownloadedAudioTests {
    let root = TemporaryRoot()
    let store: CrosstuneStore

    init() throws {
        store = try root.open()
    }

    /// A recording in `state` on the server whose file on this device is in `local`, with
    /// `bytes` of audio on disk.
    @discardableResult
    func recording(_ id: String, state: String, local: LocalFileState, bytes: Int = 3, serverSeq: Int64 = 0)
        async throws -> URL
    {
        let url = store.audioFolder.appending(path: "\(id).m4a")
        try Data(repeating: 1, count: bytes).write(to: url)
        try await store.write { writer in
            try Recording(
                id: id, createdAt: noon, serverSeq: serverSeq, tuneID: nil, source: "microphone", addedAt: noon,
                state: state
            ).insert(writer.db)
            try RecordingFile(id: id, localState: local, fileName: "\(id).m4a", bytes: Int64(bytes)).insert(writer.db)
        }
        return url
    }

    func file(_ id: String) async throws -> RecordingFile? {
        try await store.read { db in try RecordingFile.fetchOne(db, key: id) }
    }

    func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    @Test func removesOnlyAudioTheServerCanServeBack() async throws {
        let downloaded = try await recording("d1", state: "ready", local: .downloaded)
        let uploaded = try await recording("u1", state: "ready", local: .uploaded)
        let processing = try await recording("p1", state: "processing", local: .uploaded)
        let waiting = try await recording("w1", state: "pending_upload", local: .captured)

        try await Commands(store: store).clearDownloadedAudio()

        #expect(exists(downloaded) == false)
        #expect(exists(uploaded) == false)
        #expect(exists(processing))
        #expect(exists(waiting))
        let cleared = try #require(try await file("d1"))
        #expect(cleared.fileName == nil)
        #expect(cleared.bytes == 0)
        #expect(cleared.localState == .downloaded)
        #expect(try await file("p1")?.fileName == "p1.m4a")
        #expect(try await store.pendingChangeCount() == 0)
    }

    @Test func countsTheAudioThisDeviceHolds() async throws {
        try await recording("d1", state: "ready", local: .downloaded, bytes: 100)
        try await recording("w1", state: "pending_upload", local: .captured, bytes: 20)
        try await store.write { writer in
            try RecordingFile(id: "gone", localState: .downloaded, bytes: 0).insert(writer.db)
        }

        #expect(try await store.read(RecordingFile.localAudioBytes) == 120)

        try await Commands(store: store).clearDownloadedAudio()

        #expect(try await store.read(RecordingFile.localAudioBytes) == 20)
    }

    /// A recording the server refused goes out again first, since its file needs the row there.
    @Test(arguments: [(0, ["f1"]), (1, [])] as [(Int64, [String])])
    func retryingAnUploadPutsItBackAtTheFrontOfTheQueue(serverSeq: Int64, queued: [String]) async throws {
        try await recording("f1", state: "pending_upload", local: .failedUpload, serverSeq: serverSeq)
        try await store.write { writer in
            var file = try #require(try RecordingFile.fetchOne(writer.db, key: "f1"))
            file.error = "The file is too large."
            file.uploadAttempts = 4
            file.nextAttemptAt = later(60_000)
            try file.update(writer.db)
        }

        try await Commands(store: store).retryUpload("f1")

        let file = try #require(try await file("f1"))
        #expect(file.localState == .captured)
        #expect(file.error == nil)
        #expect(file.uploadAttempts == 0)
        #expect(file.nextAttemptAt == nil)
        #expect(try await store.pendingChanges(limit: 10).map(\.rowID) == queued)
    }

    @Test func retryingLeavesAnUploadedFileAlone() async throws {
        try await recording("u1", state: "ready", local: .uploaded)

        try await Commands(store: store).retryUpload("u1")

        #expect(try await file("u1")?.localState == .uploaded)
    }
}

@Suite(.timeLimit(.minutes(1))) struct UpdateRecordingTuningTests {
    private let root = TemporaryRoot()

    private let stored: JSONObject = [
        "hardanger": .string("a shape from a newer server"),
        "guitar": .object(["tuning": .string("DADGAD"), "capo": .integer(2)]),
    ]

    private func seeded() async throws -> (CrosstuneStore, Commands) {
        let store = try root.open()
        let row = Recording(id: "rec-1", tuneID: nil, source: "microphone", tunings: stored)
        try await store.write { writer in try writer.put(row) }
        return (store, Commands(store: store))
    }

    @Test(arguments: [
        (
            TuningChange(instrument: "guitar", tuning: .value("Drop D"), capo: .keep),
            JSONValue.object(["tuning": .string("Drop D"), "capo": .integer(2)])
        ),
        (
            TuningChange(instrument: "guitar", tuning: .keep, capo: .value(nil)),
            JSONValue.object(["tuning": .string("DADGAD")])
        ),
        (TuningChange(instrument: "guitar", tuning: .value(nil), capo: .value(nil)), nil),
    ])
    func changesOneInstrumentAndKeepsTheOthers(change: TuningChange, guitar: JSONValue?) async throws {
        let (store, commands) = try await seeded()

        try await commands.updateRecordingTuning("rec-1", change)

        var expected = stored
        expected["guitar"] = guitar
        let row = try #require(try await store.read { db in try Recording.fetchOne(db, key: "rec-1") })
        #expect(row.tunings == expected)
        let queued = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == "rec-1" })
        #expect(queued.data?["tunings"] == .object(expected))
    }

    @Test func refusesARecordingThatDoesNotExist() async throws {
        let (_, commands) = try await seeded()

        await #expect(throws: CommandError.recordingNotFound) {
            try await commands.updateRecordingTuning(
                "missing", TuningChange(instrument: "violin", tuning: .value("AEAE"), capo: .keep))
        }
    }
}
