import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneUI

/// Settings > Saved locations: the places the musician named, with how many recordings use each,
/// renamed and deleted from the page.
@MainActor
@Suite struct SavedLocationsTests {
    private let root = TemporaryRoot()
    private let sink = RecordingAnalyticsSink()

    private func place(_ store: CrosstuneStore, _ name: String, address: String? = nil) async throws -> SavedPlace {
        try await Commands(store: store).createSavedPlace(
            name: name, lat: 36.3, lon: -82.4, address: address, applePlaceID: nil)
    }

    private func putRecording(_ store: CrosstuneStore, _ id: String, placeID: String?, deleted: Bool = false)
        async throws
    {
        try await store.write { writer in
            try writer.put(
                Recording(
                    id: id, deletedAt: deleted ? .now : nil, tuneID: nil, source: "microphone", addedAt: .now,
                    placeLat: 36.3, placeLon: -82.4, placeAccuracyM: 9, placeID: placeID, placeOrigin: "device"))
        }
    }

    private func loaded(_ store: CrosstuneStore, sourceLocation: SourceLocation = #_sourceLocation) async throws
        -> SavedLocationsModel
    {
        let model = SavedLocationsModel(store: store, analytics: sink.client)
        try await eventually(sourceLocation: sourceLocation) { model.rows != nil }
        return model
    }

    @Test func listsSavedPlacesByNameWithRecordingCounts() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall", address: "1 Main St")
        let barn = try await place(store, "barn")
        let gone = try await place(store, "Zed's")
        try await Commands(store: store).deleteSavedPlace(gone.id)
        try await putRecording(store, "r1", placeID: hall.id)
        try await putRecording(store, "r2", placeID: hall.id)
        try await putRecording(store, "r3", placeID: hall.id, deleted: true)
        try await putRecording(store, "r4", placeID: nil)

        let model = try await loaded(store)

        try await eventually { model.rows?.map(\.place.id) == [barn.id, hall.id] }
        #expect(model.rows?.map(\.recordings) == [0, 2])
        #expect(SavedLocationsText.recordingsCount(0) == "0 recordings")
        #expect(SavedLocationsText.recordingsCount(1) == "1 recording")
        #expect(SavedLocationsText.recordingsCount(2) == "2 recordings")
    }

    @Test func emptyStateNamesWhatIsAbsentAndHowToSave() async throws {
        let store = try root.open()

        let model = try await loaded(store)

        #expect(model.rows?.isEmpty == true)
        #expect(SavedLocationsText.emptyHint.contains(NameLocationText.title))
        #expect(SavedLocationsText.emptyHint.contains("\u{2014}") == false)
    }

    @Test func renameSavesAtOnce() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        let model = try await loaded(store)

        let saved = await model.rename(hall.id, to: "  The Hall ")

        #expect(saved)
        let row = try #require(try await store.read { db in try SavedPlace.fetchOne(db, key: hall.id) })
        #expect(row.name == "The Hall")
        try await eventually { model.rows?.first?.place.name == "The Hall" }
        #expect(sink.captures == [.init(name: "saved_location_renamed", properties: [:], set: [:])])
    }

    @Test func renamingToTheSameNameOrBlankWritesAndReportsNothing() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        let model = try await loaded(store)

        #expect(await model.rename(hall.id, to: " Town Hall "))
        #expect(await model.rename(hall.id, to: "   ") == false)

        #expect(model.failure == CommandError.placeNameRequiredMessage)
        let row = try #require(try await store.read { db in try SavedPlace.fetchOne(db, key: hall.id) })
        #expect(row.name == "Town Hall")
        #expect(sink.captures.isEmpty)
    }

    @Test func deleteWaitsOnTheConfirmation() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        let model = try await loaded(store)
        try await eventually { model.rows?.count == 1 }
        #expect(SavedLocationsText.deleteTitle("Town Hall") == "Delete \"Town Hall\"?")

        // Confirming with nothing asked deletes nothing.
        #expect(await model.confirmDelete().value == false)
        model.askDelete(hall.id)
        #expect(model.pendingDelete == hall.id)
        model.cancelDelete()
        #expect(await model.confirmDelete().value == false)

        #expect(model.rows?.count == 1)
        #expect(sink.captures.isEmpty)
        model.askDelete(hall.id)
        #expect(model.rows?.count == 1)
        #expect(await model.confirmDelete().value)
        #expect(model.pendingDelete == nil)
        try await eventually { model.rows?.isEmpty == true }
        #expect(sink.captures == [.init(name: "saved_location_deleted", properties: [:], set: [:])])
    }

    @Test func submitThenFocusLossRenamesOnceAndReportsOnce() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        let model = try await loaded(store)

        // The field's submit and its focus loss both commit before the live query refreshes.
        async let submit = model.rename(hall.id, to: "The Hall")
        async let focusLoss = model.rename(hall.id, to: "The Hall")
        async let disappear = model.rename(hall.id, to: "The Hall")
        let results = await [submit, focusLoss, disappear]

        #expect(results == [true, true, true])
        #expect(sink.captures == [.init(name: "saved_location_renamed", properties: [:], set: [:])])
        let queued = try await store.pendingChanges(limit: 10).filter { $0.rowID == hall.id }
        #expect(queued.count == 1)
    }

    @Test func anOverLongNameCommittedTwiceRenamesOnceAndReportsOnce() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        let model = try await loaded(store)
        let limit = Vocabulary.Limits.Place.name
        let long = String(repeating: "G", count: limit + 5)

        #expect(await model.rename(hall.id, to: long))
        #expect(await model.rename(hall.id, to: long))

        let row = try #require(try await store.read { db in try SavedPlace.fetchOne(db, key: hall.id) })
        #expect(row.name == String(repeating: "G", count: limit))
        #expect(sink.captures == [.init(name: "saved_location_renamed", properties: [:], set: [:])])
    }

    @Test func aRenameBackToAnOlderNameStillSaves() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        let model = try await loaded(store)

        #expect(await model.rename(hall.id, to: "The Hall"))
        try await Commands(store: store).renameSavedPlace(hall.id, name: "Elsewhere")
        #expect(await model.rename(hall.id, to: "The Hall"))

        let row = try #require(try await store.read { db in try SavedPlace.fetchOne(db, key: hall.id) })
        #expect(row.name == "The Hall")
        #expect(sink.captures.count == 2)
    }

    @Test func recordingCountsGroupLiveRecordingsInOneQuery() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        for index in 0..<3 { try await putRecording(store, "r\(index)", placeID: hall.id) }

        let model = try await loaded(store)

        try await eventually { model.rows?.first?.recordings == 3 }
    }

    @Test func deletedPlaceLeavesTheList() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        let barn = try await place(store, "Barn")
        try await putRecording(store, "r1", placeID: hall.id)
        let model = try await loaded(store)
        try await eventually { model.rows?.count == 2 }

        let deleted = await model.delete(hall.id)

        #expect(deleted)
        try await eventually { model.rows?.map(\.place.id) == [barn.id] }
        #expect(sink.captures == [.init(name: "saved_location_deleted", properties: [:], set: [:])])
        // The recording keeps its own coordinates.
        let recording = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(recording.placeLat == 36.3)
    }

    @Test func deletingAPlaceAnotherDeviceDeletedReportsAFailureAndNothingElse() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        let model = try await loaded(store)
        try await Commands(store: store).deleteSavedPlace(hall.id)

        #expect(await model.delete(hall.id) == false)

        #expect(model.failure == CommandError.placeNotFoundMessage)
        #expect(sink.captures.isEmpty)
    }

    @Test(arguments: [true, false])
    func movingRecordingsReportsTheMoveAndTheDelete(deletingSource: Bool) async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        let barn = try await place(store, "Barn")
        try await putRecording(store, "r1", placeID: hall.id)
        let model = try await loaded(store)
        try await eventually { model.moveDestinations(from: hall.id).map(\.id) == [barn.id] }

        #expect(await model.moveRecordings(from: hall.id, to: barn.id, deletingSource: deletingSource))

        try await eventually { model.rows?.first { $0.id == barn.id }?.recordings == 1 }
        #expect(model.rows?.contains { $0.id == hall.id } == !deletingSource)
        #expect(model.moveDestinations(from: hall.id).isEmpty)
        let sent = ["saved_location_recordings_moved"] + (deletingSource ? ["saved_location_deleted"] : [])
        #expect(sink.captures.map(\.name) == sent)
    }

    @Test func offersNoMoveWithoutRecordingsOrAnotherLocation() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        try await putRecording(store, "r1", placeID: hall.id)
        let model = try await loaded(store)
        try await eventually { model.rows?.first?.recordings == 1 }
        #expect(model.moveDestinations(from: hall.id).isEmpty)

        let barn = try await place(store, "Barn")
        try await eventually { model.rows?.count == 2 }
        #expect(model.moveDestinations(from: hall.id).map(\.id) == [barn.id])
        #expect(model.moveDestinations(from: barn.id).isEmpty)
    }

    @Test func aMoveToALocationDeletedElsewhereReportsAFailureAndNothingElse() async throws {
        let store = try root.open()
        let hall = try await place(store, "Town Hall")
        let barn = try await place(store, "Barn")
        try await putRecording(store, "r1", placeID: hall.id)
        let model = try await loaded(store)
        try await Commands(store: store).deleteSavedPlace(barn.id)

        #expect(await model.moveRecordings(from: hall.id, to: barn.id, deletingSource: true) == false)

        #expect(model.failure == CommandError.placeNotFoundMessage)
        #expect(sink.captures.isEmpty)
    }

    @Test func moveWordsMatchTheWeb() throws {
        try expectMatchesWeb(
            "web/src/features/settings/settingsCopy.ts",
            [
                ("MOVE_RECORDINGS", SavedLocationsText.moveRecordings), ("MOVE_ONLY", SavedLocationsText.moveOnly),
                ("MOVE_AND_DELETE_LOCATION", SavedLocationsText.moveAndDelete),
            ])
    }
}
