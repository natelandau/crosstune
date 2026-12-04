import CrosstuneStore
import CrosstuneTestSupport
import Testing

@testable import CrosstuneCommands

private let fix = Coordinate(lat: 36.66, lon: -80.92, accuracyM: 14)

@Suite(.timeLimit(.minutes(1))) struct PlacesToNameTests {
    private let root = TemporaryRoot()

    private func queue(_ store: CrosstuneStore) async throws -> [PlaceToName] {
        try await store.meta(.placesToName, as: [PlaceToName].self) ?? []
    }

    private func recording(_ store: CrosstuneStore, _ id: String) async throws -> Recording? {
        try await store.read { db in try Recording.fetchOne(db, key: id) }
    }

    private func captured(_ commands: Commands, _ id: String, coordinate: Coordinate?) async throws -> Timestamp? {
        try await commands.beginCapture(id, fileName: "\(id).aac", tuneID: nil, recordedAt: noon)
        return try await commands.finishCapture(
            id, fileName: "\(id).m4a", bytes: 1, durationMs: 1, coordinate: coordinate)
    }

    @Test func captureWithLocationQueuesIt() async throws {
        let store = try root.open()
        let commands = Commands(store: store)

        _ = try await captured(commands, "r1", coordinate: fix)
        _ = try await captured(commands, "r2", coordinate: nil)

        #expect(try await queue(store) == [PlaceToName(recordingID: "r1", place: fix)])
    }

    @Test func lateFixQueuesIt() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        let savedAt = try #require(try await captured(commands, "r1", coordinate: nil))

        try await commands.addLateFix("r1", coordinate: fix, savedAt: savedAt)

        #expect(try await queue(store) == [PlaceToName(recordingID: "r1", place: fix)])
    }

    @Test func useCurrentLocationQueuesIt() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        _ = try await captured(commands, "r1", coordinate: nil)

        try await commands.setRecordingPlace("r1", pick: .current(fix, savedPlaceID: nil))

        #expect(try await queue(store) == [PlaceToName(recordingID: "r1", place: fix)])
    }

    @Test func pickedPlaceUnqueuesIt() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        _ = try await captured(commands, "r1", coordinate: fix)
        _ = try await captured(commands, "r2", coordinate: fix)

        let galax = RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.6, lon: -80.9))
        try await commands.setRecordingPlace("r1", pick: .search(galax, savedPlaceID: nil))
        try await commands.updateRecording("r2", place: .value(nil))

        #expect(try await queue(store).isEmpty)
    }

    @Test func handNameIsNeverReplaced() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        _ = try await captured(commands, "r1", coordinate: fix)
        let entry = try #require(try await queue(store).first)
        try await store.write { writer in
            var row = try #require(try Recording.fetchOne(writer.db, key: "r1"))
            row.placeName = "The porch"
            try writer.put(row, at: .now)
        }

        #expect(try await commands.namePlace(entry, name: "113 E Grayson St, Galax, VA") == false)

        #expect(try await recording(store, "r1")?.placeName == "The porch")
        #expect(try await queue(store).isEmpty)
    }

    @Test func movedLocationIsNotNamed() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        _ = try await captured(commands, "r1", coordinate: fix)
        let entry = try #require(try await queue(store).first)
        try await commands.setRecordingPlace(
            "r1", pick: .point(Coordinate(lat: 40, lon: -74), savedPlaceID: nil))

        #expect(try await commands.namePlace(entry, name: "113 E Grayson St, Galax, VA") == false)

        #expect(try await recording(store, "r1")?.placeName == nil)
    }

    @Test func deletedRecordingIsNotNamed() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        _ = try await captured(commands, "r1", coordinate: fix)
        let entry = try #require(try await queue(store).first)
        try await commands.deleteRecording("r1")

        #expect(try await commands.namePlace(entry, name: "113 E Grayson St, Galax, VA") == false)

        #expect(try await queue(store).isEmpty)
    }

    @Test func namesTheQueuedLocation() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        _ = try await captured(commands, "r1", coordinate: fix)
        let entry = try #require(try await queue(store).first)

        #expect(try await commands.namePlace(entry, name: "113 E Grayson St, Galax, VA"))

        #expect(try await recording(store, "r1")?.placeName == "113 E Grayson St, Galax, VA")
        #expect(try await queue(store).isEmpty)
    }
}
