import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneCommands

@Suite(.timeLimit(.minutes(1))) struct SavedPlacesTests {
    private let root = TemporaryRoot()

    private func recording(_ store: CrosstuneStore, _ id: String, sourceLocation: SourceLocation = #_sourceLocation)
        async throws -> Recording
    {
        try #require(try await store.read { db in try Recording.fetchOne(db, key: id) }, sourceLocation: sourceLocation)
    }

    private func seededRecording(_ store: CrosstuneStore) async throws {
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "r1", tuneID: nil, source: "microphone", addedAt: .now, placeLat: 1.5, placeLon: 2.5,
                    placeAccuracyM: 9, placeOrigin: "device"))
        }
    }

    @Test func createSavedPlaceQueuesAPush() async throws {
        let store = try root.open()
        let commands = Commands(store: store)

        let place = try await commands.createSavedPlace(
            name: "  The Down Home ", lat: 36.3, lon: -82.4, address: "300 W Main St", applePlaceID: "I63802885")

        let row = try #require(try await store.read { db in try SavedPlace.fetchOne(db, key: place.id) })
        #expect(row.name == "The Down Home")
        #expect(row.lat == 36.3)
        #expect(row.lon == -82.4)
        #expect(row.address == "300 W Main St")
        #expect(row.applePlaceID == "I63802885")
        let queued = try await store.pendingChanges(limit: 10).filter { $0.rowID == place.id }
        #expect(queued.count == 1)
        #expect(queued.first?.tableName == .places)
        #expect(queued.first?.op == .upsert)
        #expect(queued.first?.data?["name"] == .string("The Down Home"))
        #expect(queued.first?.data?["apple_place_id"] == .string("I63802885"))
        #expect(queued.first?.data?["server_seq"] == nil)
    }

    @Test func refusesABlankNameAndClipsALongOne() async throws {
        let store = try root.open()
        let commands = Commands(store: store)

        await #expect(throws: CommandError.placeNameRequired) {
            try await commands.createSavedPlace(name: "   ", lat: 1, lon: 2, address: nil, applePlaceID: nil)
        }
        let long = String(repeating: "a", count: 300)
        let place = try await commands.createSavedPlace(name: long, lat: 1, lon: 2, address: nil, applePlaceID: nil)
        #expect(place.name.count == 200)
        // A thumbs-up with a skin tone is two scalars, so 150 of them overflow 200 scalars.
        let emoji = String(repeating: "\u{1F44D}\u{1F3FD}", count: 150)
        let clipped = try await commands.createSavedPlace(name: emoji, lat: 1, lon: 2, address: nil, applePlaceID: nil)
        #expect(clipped.name.unicodeScalars.count == 200)
        #expect(clipped.name.count == 100)
    }

    @Test func renameAndDeleteQueuePushes() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        let place = try await commands.createSavedPlace(name: "Old", lat: 1, lon: 2, address: nil, applePlaceID: nil)

        try await commands.renameSavedPlace(place.id, name: " New ")
        var queued = try await store.pendingChanges(limit: 10).filter { $0.rowID == place.id }
        #expect(queued.count == 1)
        #expect(queued.first?.data?["name"] == .string("New"))

        try await commands.deleteSavedPlace(place.id)
        let row = try #require(try await store.read { db in try SavedPlace.fetchOne(db, key: place.id) })
        #expect(row.deletedAt != nil)
        queued = try await store.pendingChanges(limit: 10).filter { $0.rowID == place.id }
        #expect(queued.count == 1)
        #expect(queued.first?.op == .delete)

        await #expect(throws: CommandError.placeNotFound) {
            try await commands.renameSavedPlace(place.id, name: "Again")
        }
        await #expect(throws: CommandError.placeNotFound) { try await commands.deleteSavedPlace(place.id) }
        await #expect(throws: CommandError.placeNotFound) { try await commands.deleteSavedPlace("missing") }
    }

    @Test func nearbyPickKeepsTheRecordingsCoordinatesAndLinks() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        try await seededRecording(store)
        let place = try await commands.createSavedPlace(
            name: "The Down Home", lat: 36.3, lon: -82.4, address: nil, applePlaceID: nil)

        try await commands.setRecordingPlace("r1", pick: .nearby(place))

        let row = try await recording(store, "r1")
        #expect(row.placeLat == 1.5)
        #expect(row.placeLon == 2.5)
        #expect(row.placeAccuracyM == 9)
        #expect(row.placeID == place.id)
        #expect(row.placeOrigin == "picked")
        let queued = try #require(try await store.pendingChanges(limit: 10).first { $0.rowID == "r1" })
        #expect(queued.data?["place_id"] == .string(place.id))
        #expect(queued.data?["place_origin"] == .string("picked"))
    }

    @Test func aSavedPickOnARecordingWithNoCoordinatesTakesThePlacesPoint() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(Recording(id: "r1", tuneID: nil, source: "upload", addedAt: .now))
        }
        let place = try await commands.createSavedPlace(
            name: "The Down Home", lat: 36.3, lon: -82.4, address: nil, applePlaceID: nil)

        try await commands.setRecordingPlace("r1", pick: .saved(place))

        let row = try await recording(store, "r1")
        #expect(row.placeLat == 36.3)
        #expect(row.placeLon == -82.4)
        #expect(row.placeAccuracyM == nil)
        #expect(row.placeID == place.id)
        #expect(row.placeOrigin == "picked")
    }

    @Test func searchPickReplacesCoordinatesAndUnlinks() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "r1", tuneID: nil, source: "microphone", addedAt: .now, placeLat: 1.5, placeLon: 2.5,
                    placeAccuracyM: 9, placeID: "old", placeOrigin: "device"))
        }
        let found = RecordingPlace(name: "Denver, CO", coordinate: Coordinate(lat: 39.7, lon: -104.9))

        try await commands.setRecordingPlace("r1", pick: .search(found, savedPlaceID: nil))

        var row = try await recording(store, "r1")
        #expect(row.placeName == "Denver, CO")
        #expect(row.placeLat == 39.7)
        #expect(row.placeLon == -104.9)
        #expect(row.placeAccuracyM == nil)
        #expect(row.placeID == nil)
        #expect(row.placeOrigin == "picked")

        let saved = try await commands.createSavedPlace(
            name: "Denver", lat: 39.7, lon: -104.9, address: nil, applePlaceID: nil)
        try await commands.setRecordingPlace("r1", pick: .search(found, savedPlaceID: saved.id))
        row = try await recording(store, "r1")
        #expect(row.placeID == saved.id)
        #expect(row.placeOrigin == "picked")

        await #expect(throws: CommandError.placeNotFound) {
            try await commands.setRecordingPlace("r1", pick: .search(found, savedPlaceID: "unknown"))
        }
    }

    @Test func currentPickStoresDeviceOrigin() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "r1", tuneID: nil, source: "microphone", addedAt: .now, placeName: "Denver, CO",
                    placeLat: 39.7, placeLon: -104.9, placeID: "old", placeOrigin: "picked"))
        }
        let fix = Coordinate(lat: 36.66, lon: -80.92, accuracyM: 12)

        try await commands.setRecordingPlace("r1", pick: .current(fix, savedPlaceID: nil))

        var row = try await recording(store, "r1")
        // The server names a device fix, so the old name never sticks to the new point.
        #expect(row.placeName == nil)
        #expect(row.placeLat == 36.66)
        #expect(row.placeLon == -80.92)
        #expect(row.placeAccuracyM == 12)
        #expect(row.placeID == nil)
        #expect(row.placeOrigin == "device")
        let queued = try await store.pendingChanges(limit: 10).filter { $0.rowID == "r1" }
        #expect(queued.first?.data?["place_origin"] == .string("device"))
        #expect(queued.first?.data?["place_accuracy_m"] == .integer(12))

        let saved = try await commands.createSavedPlace(
            name: "The barn", lat: 36.66, lon: -80.92, address: nil, applePlaceID: nil)
        try await commands.setRecordingPlace("r1", pick: .current(fix, savedPlaceID: saved.id))
        row = try await recording(store, "r1")
        #expect(row.placeID == saved.id)
        #expect(row.placeOrigin == "device")
    }

    @Test func pointPickStoresAnUnnamedPickedPoint() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: "r1", tuneID: nil, source: "microphone", addedAt: .now, placeName: "Denver, CO",
                    placeLat: 39.7, placeLon: -104.9, placeAccuracyM: 30, placeID: "old", placeOrigin: "device"))
        }

        try await commands.setRecordingPlace(
            "r1", pick: .point(Coordinate(lat: 36.66, lon: -80.92, accuracyM: 12), savedPlaceID: nil))

        var row = try await recording(store, "r1")
        // The server names a point with no name, as it names a device fix.
        #expect(row.placeName == nil)
        #expect(row.placeLat == 36.66)
        #expect(row.placeLon == -80.92)
        #expect(row.placeAccuracyM == nil)
        #expect(row.placeID == nil)
        #expect(row.placeOrigin == "picked")

        let saved = try await commands.createSavedPlace(
            name: "The barn", lat: 36.66, lon: -80.92, address: nil, applePlaceID: nil)
        try await commands.setRecordingPlace(
            "r1", pick: .point(Coordinate(lat: 36.66, lon: -80.92), savedPlaceID: saved.id))
        row = try await recording(store, "r1")
        #expect(row.placeID == saved.id)
        #expect(row.placeOrigin == "picked")
    }

    @Test func refusesAPickOfAMissingOrDeletedPlaceOrRecording() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        try await seededRecording(store)
        let place = try await commands.createSavedPlace(name: "Gone", lat: 1, lon: 2, address: nil, applePlaceID: nil)
        try await commands.deleteSavedPlace(place.id)
        let deleted = try #require(try await store.read { db in try SavedPlace.fetchOne(db, key: place.id) })

        await #expect(throws: CommandError.placeNotFound) {
            try await commands.setRecordingPlace("r1", pick: .saved(deleted))
        }
        await #expect(throws: CommandError.recordingNotFound) {
            try await commands.setRecordingPlace("missing", pick: .saved(deleted))
        }
        let row = try await recording(store, "r1")
        #expect(row.placeID == nil)
    }

    @Test func shownNameUsesTheLiveSavedPlace() {
        let place = SavedPlace(id: "p1", name: "The Down Home", lat: 1, lon: 2)
        let linked = Recording(
            id: "r1", tuneID: nil, source: "microphone", placeName: "Old name", placeLat: 1, placeLon: 2,
            placeID: "p1", placeOrigin: "picked")
        let unnamed = Recording(
            id: "r2", tuneID: nil, source: "microphone", placeLat: 1, placeLon: 2, placeID: "p1",
            placeOrigin: "picked")

        #expect(shownPlaceName(linked, places: ["p1": place]) == "The Down Home")
        #expect(shownPlaceName(unnamed, places: ["p1": place]) == "The Down Home")
    }

    @Test func shownNameFallsBackWhenThePlaceIsDeleted() {
        var place = SavedPlace(id: "p1", name: "The Down Home", lat: 1, lon: 2)
        place.deletedAt = .now
        let linked = Recording(
            id: "r1", tuneID: nil, source: "microphone", placeName: "Old name", placeLat: 1, placeLon: 2,
            placeID: "p1", placeOrigin: "picked")
        let unnamed = Recording(
            id: "r2", tuneID: nil, source: "microphone", placeLat: 1, placeLon: 2, placeID: "p1",
            placeOrigin: "picked")
        let unlinked = Recording(id: "r3", tuneID: nil, source: "microphone", placeName: "Denver, CO")

        #expect(shownPlaceName(linked, places: ["p1": place]) == "Old name")
        #expect(shownPlaceName(linked, places: [:]) == "Old name")
        #expect(shownPlaceName(unnamed, places: ["p1": place]) == nil)
        #expect(shownPlaceName(unlinked, places: ["p1": place]) == "Denver, CO")
    }

    private struct MovedPoint: Sendable {
        let origin: PlaceOrigin
        let lat: Double
        let accuracyM: Int?
        let takesNewPoint: Bool
    }

    @Test(arguments: [
        // Copied from the old location, so it follows to the new one.
        MovedPoint(origin: .picked, lat: 36.3, accuracyM: nil, takesNewPoint: true),
        // Its own point elsewhere, and a device's fix at the old pin.
        MovedPoint(origin: .picked, lat: 36.31, accuracyM: nil, takesNewPoint: false),
        MovedPoint(origin: .device, lat: 36.3, accuracyM: 5, takesNewPoint: false),
    ])
    private func movingRecordingsRelinksAndSettlesThePoint(_ moved: MovedPoint) async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        let old = try await commands.createSavedPlace(
            name: "Old", lat: 36.3, lon: -82.4, address: nil, applePlaceID: nil)
        let new = try await commands.createSavedPlace(
            name: "New", lat: 36.4, lon: -82.5, address: nil, applePlaceID: nil)
        try await store.write { writer in
            for (id, deletedAt) in [("r1", nil), ("gone", Timestamp.now)] {
                try writer.put(
                    Recording(
                        id: id, deletedAt: deletedAt, tuneID: nil, source: "microphone", addedAt: .now,
                        placeName: "Own name", placeLat: moved.lat, placeLon: -82.4,
                        placeAccuracyM: moved.accuracyM, placeID: old.id, placeOrigin: moved.origin.rawValue))
            }
        }

        try await commands.moveSavedPlaceRecordings(from: old.id, to: new.id, deletingSource: false)

        let row = try await recording(store, "r1")
        #expect(row.placeID == new.id)
        #expect(row.placeLat == (moved.takesNewPoint ? 36.4 : moved.lat))
        #expect(row.placeLon == (moved.takesNewPoint ? -82.5 : -82.4))
        #expect(row.placeName == (moved.takesNewPoint ? nil : "Own name"))
        #expect(try await recording(store, "gone").placeID == old.id)
        let kept = try #require(try await store.read { db in try SavedPlace.fetchOne(db, key: old.id) })
        #expect(kept.deletedAt == nil)
    }

    @Test func movingRecordingsCanDeleteTheEmptiedLocation() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        let old = try await commands.createSavedPlace(name: "Old", lat: 1, lon: 2, address: nil, applePlaceID: nil)
        let new = try await commands.createSavedPlace(name: "New", lat: 3, lon: 4, address: nil, applePlaceID: nil)
        try await seededRecording(store)
        try await commands.setRecordingPlace("r1", pick: .saved(old))

        try await commands.moveSavedPlaceRecordings(from: old.id, to: new.id, deletingSource: true)

        #expect(try await recording(store, "r1").placeID == new.id)
        let queued = try await store.pendingChanges(limit: 10)
        #expect(queued.first { $0.rowID == old.id }?.op == .delete)
        #expect(queued.first { $0.rowID == "r1" }?.data?["place_id"] == .string(new.id))
    }

    @Test func refusesToMoveRecordingsToTheSameOrADeletedLocation() async throws {
        let store = try root.open()
        let commands = Commands(store: store)
        let old = try await commands.createSavedPlace(name: "Old", lat: 1, lon: 2, address: nil, applePlaceID: nil)
        let gone = try await commands.createSavedPlace(name: "Gone", lat: 3, lon: 4, address: nil, applePlaceID: nil)
        try await commands.deleteSavedPlace(gone.id)
        try await seededRecording(store)
        try await commands.setRecordingPlace("r1", pick: .saved(old))

        for destination in [old.id, gone.id, "missing"] {
            await #expect(throws: CommandError.placeNotFound) {
                try await commands.moveSavedPlaceRecordings(from: old.id, to: destination, deletingSource: true)
            }
        }

        #expect(try await recording(store, "r1").placeID == old.id)
        let kept = try #require(try await store.read { db in try SavedPlace.fetchOne(db, key: old.id) })
        #expect(kept.deletedAt == nil)
    }
}
