import CrosstuneAnalytics
import CrosstuneAudio
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneUI

/// Filing, unfiling, renaming, and deleting a recording report its origin and ID once the write
/// lands, never its name. A link saved as a recording from the archive is an archive save, not
/// an import.
@MainActor
@Suite struct RecordingReportTests {
    private let root = TemporaryRoot()
    private let sink = RecordingAnalyticsSink()

    private func recording(
        _ id: String, tuneID: String? = nil, source: String = "microphone", origin: String = "own"
    ) -> Recording {
        Recording(id: id, tuneID: tuneID, source: source, origin: origin, addedAt: noon, state: "ready")
    }

    private func put(_ recording: Recording, in store: CrosstuneStore) async throws {
        try await store.write { writer in try writer.put(recording, at: noon) }
    }

    private func tune(_ title: String, in store: CrosstuneStore) async throws -> String {
        try await Commands(store: store).createTune(
            TuneInput(title: title), userTune: UserTuneInput(status: "known"), at: noon
        ).tuneID
    }

    @Test func originReadsSlipperyHillBeforeTheSource() {
        #expect(RecordingOrigin(recording("r", source: "import", origin: "slippery_hill")) == .archive)
        #expect(RecordingOrigin(recording("r", source: "microphone", origin: "slippery_hill")) == .archive)
        #expect(RecordingOrigin(recording("r", source: "microphone")) == .recorded)
        #expect(RecordingOrigin(recording("r", source: "upload")) == .imported)
        #expect(RecordingOrigin(recording("r", source: "import")) == .imported)
    }

    @Test func filingAnUnfiledRecordingReportsFromUnfiled() async throws {
        let store = try root.open()
        let tuneID = try await tune("Kitchen Girl", in: store)
        try await put(recording("r1"), in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        await model.file(tuneID)

        #expect(
            sink.captures == [
                .init(
                    name: "recording_filed",
                    properties: [
                        "from": .string("unfiled"), "origin": .string("recorded"), "recording_id": .string("r1"),
                        "tune_id": .string(tuneID),
                    ])
            ])
    }

    @Test func movingARecordingReportsFromOtherTune() async throws {
        let store = try root.open()
        let first = try await tune("Kitchen Girl", in: store)
        let second = try await tune("Soldier's Joy", in: store)
        try await put(recording("r1", tuneID: first, source: "upload"), in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        await model.file(second)

        #expect(
            sink.captures == [
                .init(
                    name: "recording_filed",
                    properties: [
                        "from": .string("other_tune"), "origin": .string("imported"),
                        "recording_id": .string("r1"), "tune_id": .string(second),
                    ])
            ])
    }

    @Test func aRefusedFilingReportsNothing() async throws {
        let store = try root.open()
        let tuneID = try await tune("Kitchen Girl", in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "missing", analytics: sink.client)

        await model.file(tuneID)

        #expect(sink.calls.isEmpty)
    }

    @Test func filingUnderANewTuneFromTheTuneRowReportsTheCreateAndWhereItWas() async throws {
        let store = try root.open()
        try await put(recording("r1"), in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        await model.fileUnderNewTune("Kitchen Girl")

        let filed = try await store.read { db in try Recording.fetchOne(db, key: "r1")?.tuneID }
        #expect(filed != nil)
        #expect(sink.captures.map(\.name) == ["tune_created", "recording_filed"])
        #expect(sink.captures.first?.properties["source"] == .string("recording"))
        #expect(sink.captures.last?.properties["from"] == .string("unfiled"))
        #expect(model.failure(at: .details) == nil)
    }

    @Test func aRecordingThatRefusesItsNewTuneSaysSoAndKeepsTheTune() async throws {
        let store = try root.open()
        let model = RecordingAttributeModel(store: store, recordingID: "missing", analytics: sink.client)

        await model.fileUnderNewTune("Kitchen Girl")

        #expect(model.failure(at: .details) == RecordingAttributeModel.filingFailed)
        let tunes = try await store.read { db in try Tune.fetchCount(db) }
        #expect(tunes == 1)
    }

    @Test func deletingReportsTheRecordingsOrigin() async throws {
        let store = try root.open()
        let tuneID = try await tune("Kitchen Girl", in: store)
        try await put(recording("r2", tuneID: tuneID), in: store)
        let model = RecordingsModel(store: store, analytics: sink.client)
        try await eventually { model.view("r2") != nil }

        await model.delete("r2")

        #expect(
            sink.captures == [
                .init(
                    name: "recording_deleted",
                    properties: ["origin": .string("recorded"), "recording_id": .string("r2")])
            ])
    }

    @Test func aRefusedDeleteReportsNothing() async throws {
        let store = try root.open()
        try await put(recording("r1"), in: store)
        let model = RecordingsModel(store: store, analytics: sink.client)
        try await eventually { model.view("r1") != nil }
        try store.close()

        await model.delete("r1")

        #expect(model.failure != nil)
        #expect(sink.calls.isEmpty)
    }

    @Test func settingAPlaceReportsHowItWasPickedAndWhetherItReplacedOne() async throws {
        let store = try root.open()
        let bare = recording("r1")
        var placed = recording("r2")
        placed.placeName = "Galax, VA"
        placed.placeLat = 36.66
        placed.placeLon = -80.92
        try await put(bare, in: store)
        try await put(placed, in: store)
        let spot = RecordingPlace(name: "Mount Airy, NC", coordinate: Coordinate(lat: 36.5, lon: -80.6))

        let first = RecordingLocationEdit(store: store, recording: bare, analytics: sink.client)
        first.setPlace(spot, method: .search)
        #expect(await first.save())
        let second = RecordingLocationEdit(store: store, recording: placed, analytics: sink.client)
        second.setPlace(spot, method: .suggestion)
        #expect(await second.save())

        #expect(
            sink.captures == [
                .init(
                    name: "recording_location_set",
                    properties: [
                        "method": .string("search"), "recording_id": .string("r1"), "replaced": .bool(false),
                    ]),
                .init(
                    name: "recording_location_set",
                    properties: [
                        "method": .string("suggestion"), "recording_id": .string("r2"), "replaced": .bool(true),
                    ]),
            ])
    }

    @Test func clearingAPlaceReportsItAndAnUnchangedPlaceReportsNothing() async throws {
        let store = try root.open()
        var placed = recording("r1")
        placed.placeName = "Galax, VA"
        placed.placeLat = 36.66
        placed.placeLon = -80.92
        placed.placeAccuracyM = 12
        try await put(placed, in: store)

        let untouched = RecordingLocationEdit(store: store, recording: placed, analytics: sink.client)
        #expect(await untouched.save())
        let repicked = RecordingLocationEdit(store: store, recording: placed, analytics: sink.client)
        repicked.setPlace(
            RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.66, lon: -80.92)), method: .suggestion)
        #expect(repicked.isEdited == false)
        #expect(await repicked.save())
        let cleared = RecordingLocationEdit(store: store, recording: placed, analytics: sink.client)
        cleared.clearPlace()
        #expect(await cleared.save())

        #expect(
            sink.captures == [.init(name: "recording_location_cleared", properties: ["recording_id": .string("r1")])])
    }

    @Test func aRefusedSaveReportsNoPlace() async throws {
        let store = try root.open()
        let opened = recording("r1")
        try await put(opened, in: store)
        try await store.write { writer in
            try writer.db.execute(
                sql: """
                    CREATE TRIGGER refuse_places BEFORE UPDATE ON recordings
                    BEGIN SELECT RAISE(ABORT, 'refused'); END
                    """)
        }
        let edit = RecordingLocationEdit(store: store, recording: opened, analytics: sink.client)
        edit.setPlace(
            RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.66, lon: -80.92)), method: .search)
        #expect((await edit.save()) == false)
        #expect(sink.calls.isEmpty)
    }

    private func loadedTune(_ id: String, in store: CrosstuneStore, sourceLocation: SourceLocation = #_sourceLocation)
        async throws -> TuneModel
    {
        let model = TuneModel(store: store, tuneID: id, analytics: sink.client)
        try await eventually(sourceLocation: sourceLocation) { model.shown != nil }
        return model
    }

    @Test func theTunePageUnfilesARecordingAndKeepsIt() async throws {
        let store = try root.open()
        let tuneID = try await tune("Kitchen Girl", in: store)
        let second = recording("r2", tuneID: tuneID, source: "upload")
        try await put(second, in: store)
        let model = try await loadedTune(tuneID, in: store)

        await model.removeFromTune(second)
        await model.removeFromTune(second)

        let kept = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r2") })
        #expect(kept.tuneID == nil)
        #expect(kept.deletedAt == nil)
        #expect(
            sink.captures == [
                .init(
                    name: "recording_unfiled",
                    properties: ["origin": .string("imported"), "recording_id": .string("r2")])
            ])
    }

    @Test func addToRecordingsReportsAnArchiveSaveNotAnImport() async throws {
        let store = try root.open()
        let tuneID = try await tune("Kitchen Girl", in: store)
        let linkID = try await Commands(store: store).addLink(
            tuneID: tuneID,
            link: LinkInput(
                url: "https://www.slippery-hill.com/recording/kitchen-girl", provider: "slippery_hill",
                providerRef: "kitchen-girl"))
        let model = try await loadedTune(tuneID, in: store)

        await model.addRecordingFromLink(linkID)

        let saved = try #require(
            try await store.read { db in try Recording.filter(Recording.CodingKeys.tuneID == tuneID).fetchOne(db) })
        #expect(
            sink.captures == [
                .init(
                    name: "archive_recording_saved",
                    properties: [
                        "source_archive": .string("slippery_hill"), "recording_id": .string(saved.id),
                        "tune_id": .string(tuneID),
                    ])
            ])
    }

    @Test func removingALinkReportsItsService() async throws {
        let store = try root.open()
        let tuneID = try await tune("Kitchen Girl", in: store)
        let linkID = try await Commands(store: store).addLink(
            tuneID: tuneID, link: LinkInput(url: "https://open.spotify.com/track/abc", provider: "spotify"))
        let model = try await loadedTune(tuneID, in: store)

        await model.removeLink(linkID)

        #expect(
            sink.captures == [
                .init(
                    name: "link_removed", properties: ["service": .string("spotify"), "link_id": .string(linkID)])
            ])
    }

    @Test func openingALinkInItsProviderReportsTheService() async throws {
        let link = RecordingLink(
            id: "l1", tuneID: "t1", url: "https://tidal.com/track/1", provider: "tidal")
        let unknown = RecordingLink(id: "l2", tuneID: "t1", url: "https://example.com", provider: "newservice")

        sink.client.linkOpened(link)
        sink.client.linkOpened(unknown)

        #expect(
            sink.captures == [
                .init(
                    name: "link_opened_externally",
                    properties: ["service": .string("tidal"), "link_id": .string("l1")]),
                .init(
                    name: "link_opened_externally",
                    properties: ["service": .string("other"), "link_id": .string("l2")]),
            ])
    }

    @Test(arguments: [
        (AppleMusicAccessState.fullTracks, true), (.noSubscription, true), (.declined, false),
    ])
    func appleMusicReportsTheAnswerToItsPrompt(state: AppleMusicAccessState, granted: Bool) {
        sink.client.appleMusicAnswered(state)

        #expect(sink.captures == [.init(name: "apple_music_authorized", properties: ["granted": .bool(granted)])])
    }

    @Test func appleMusicReportsNothingForAPromptStillUnanswered() {
        sink.client.appleMusicAnswered(.notAsked)

        #expect(sink.calls.isEmpty)
    }

    @Test(arguments: [
        (CocoaError(.fileWriteOutOfSpace) as any Error, FailureReason.storageFull),
        (POSIXError(.ENOSPC) as any Error, .storageFull),
        (URLError(.notConnectedToInternet) as any Error, .network),
        (CocoaError(.fileReadNoSuchFile) as any Error, .other),
    ])
    func anErrorReportsOnlyItsKind(error: any Error, reason: FailureReason) {
        #expect(FailureReason(error) == reason)
    }
}
