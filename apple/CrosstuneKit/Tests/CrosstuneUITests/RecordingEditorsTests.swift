import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Foundation
import Testing

@testable import CrosstuneUI

/// Each row of a recording's page edits its own field: an editor saves on every dismissal but
/// Escape, and each save is one write that reports the change once it lands.
@MainActor
@Suite struct RecordingEditorsTests {
    private let root = TemporaryRoot()
    private let sink = RecordingAnalyticsSink()

    private func recording(_ id: String = "r1", tuneID: String? = nil, label: String? = nil) -> Recording {
        Recording(id: id, tuneID: tuneID, source: "microphone", addedAt: noon, label: label, state: "ready")
    }

    private func put(_ recording: Recording, in store: CrosstuneStore) async throws {
        try await store.write { writer in try writer.put(recording, at: noon) }
    }

    private func stored(_ id: String = "r1", in store: CrosstuneStore) async throws -> Recording? {
        try await store.read { db in try Recording.fetchOne(db, key: id) }
    }

    private func tune(_ title: String, in store: CrosstuneStore) async throws -> String {
        try await Commands(store: store).createTune(
            TuneInput(title: title), userTune: UserTuneInput(status: "known"), at: noon
        ).tuneID
    }

    @Test func renameSavesTrimmedAndReportsOnce() async throws {
        let store = try root.open()
        let opened = recording(label: "Recording 1")
        try await put(opened, in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        await model.rename("  Recording 2  ")

        #expect(try await stored(in: store)?.label == "Recording 2")
        #expect(
            sink.captures == [
                .init(
                    name: "recording_renamed",
                    properties: ["origin": .string("recorded"), "recording_id": .string("r1")])
            ])
    }

    @Test func escapeWritesNothing() async throws {
        let store = try root.open()
        let opened = recording(label: "Recording 1")
        try await put(opened, in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        var session = RecordingEdit.players(opened)
        session.draft = "Ada"
        var committed: [String] = []
        session.end(.escaped) { committed.append($0) }
        session.end(.leaving(stillPresented: false, asSheet: true)) { committed.append($0) }
        #expect(committed.isEmpty)

        // A save of the players it already has writes nothing and reports nothing.
        await model.setPlayers("")
        #expect(try await stored(in: store)?.players == nil)
        #expect(sink.calls.isEmpty)
    }

    @Test func filesAndUnfilesFromTheTuneRow() async throws {
        let store = try root.open()
        let tuneID = try await tune("Kitchen Girl", in: store)
        let opened = recording()
        try await put(opened, in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        await model.file(tuneID)
        #expect(try await stored(in: store)?.tuneID == tuneID)

        await model.file(nil)
        #expect(try await stored(in: store)?.tuneID == nil)

        #expect(
            sink.captures == [
                .init(
                    name: "recording_filed",
                    properties: [
                        "from": .string("unfiled"), "origin": .string("recorded"), "recording_id": .string("r1"),
                        "tune_id": .string(tuneID),
                    ]),
                .init(
                    name: "recording_unfiled",
                    properties: ["origin": .string("recorded"), "recording_id": .string("r1")]),
            ])
    }

    @Test func aPartialDateKeepsItsPrecision() async throws {
        let store = try root.open()
        let opened = recording()
        try await put(opened, in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        var session = RecordingEdit.recorded(opened)
        session.draft = session.draft.switched(to: .month)
        session.draft.pickMonth(CalendarMonth(year: 1998, month: 6), latest: CalendarMonth(year: 2026, month: 10))
        var committed: [RecordingDateDraft] = []
        session.end(.done) { committed.append($0) }
        let draft = try #require(committed.first)
        await model.setRecorded(draft)

        let saved = try #require(try await stored(in: store))
        #expect(saved.recordedPrecision == RecordingPrecision.month.rawValue)
        #expect(saved.recordedAt == Timestamp(iso: "1998-06-01T00:00:00.000Z"))
        #expect(model.failure(at: .details) == nil)
        #expect(sink.calls.isEmpty)
    }

    @Test func pickingADayKeepsTheEditorOpenAndDoneSavesItWithTheTime() async throws {
        let store = try root.open()
        var opened = recording()
        // 11:00 on Sep 24 in Los Angeles.
        opened.recordedAt = Timestamp(iso: "2026-09-24T18:00:00.000Z")
        opened.recordedPrecision = RecordingPrecision.time.rawValue
        try await put(opened, in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = losAngeles
        let tapped = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 20, hour: 12)))

        var escaped = RecordingEdit.recorded(opened, timeZone: losAngeles)
        escaped.draft.pickDay(tapped)
        #expect(escaped.isEnded == false)
        var committed: [RecordingDateDraft] = []
        escaped.end(.escaped) { committed.append($0) }
        #expect(committed.isEmpty)

        var done = RecordingEdit.recorded(opened, timeZone: losAngeles)
        done.draft.pickDay(tapped)
        #expect(done.isEnded == false)
        done.end(.done) { committed.append($0) }
        await model.setRecorded(try #require(committed.first))

        let saved = try #require(try await stored(in: store))
        #expect(saved.recordedAt == Timestamp(iso: "2026-09-20T18:00:00.000Z"))
        #expect(saved.recordedPrecision == RecordingPrecision.time.rawValue)
    }

    @Test func anEditAfterTheRecordingIsDeletedWritesNothing() async throws {
        let store = try root.open()
        let opened = recording(label: "Recording 1")
        try await put(opened, in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)
        let edit = RecordingLocationEdit(store: store, recording: opened, analytics: sink.client)
        let searches = FakePlaceSearches()
        let editor = LocationEditorModel(
            edit: edit, search: { searches.make(near: $0) }, analytics: sink.client, openMaps: { _, _ in })
        let galax = RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.66, lon: -80.92))
        #expect(editor.pickRecent(galax))

        try await store.write { writer in try writer.deleteRecording("r1", at: noon) }

        await model.rename("Recording 2")
        await model.setPlayers("Ada")
        #expect(model.failure(at: .details) == nil)
        #expect(await editor.leave() == nil)
        #expect(edit.failure == nil)

        let gone = try #require(try await stored(in: store))
        #expect(gone.label == "Recording 1")
        #expect(gone.players == nil)
        #expect(gone.placeName == nil)
        #expect(gone.placeLat == nil)
        #expect(sink.calls.isEmpty)
    }

}
