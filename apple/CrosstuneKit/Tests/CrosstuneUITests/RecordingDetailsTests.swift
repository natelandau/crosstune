import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

/// What a recording's Details show: which rows, and where the notes it types are saved.
@MainActor
@Suite struct RecordingDetailsTests {
    private let root = TemporaryRoot()
    private let sink = RecordingAnalyticsSink()

    private nonisolated func recording(_ id: String = "r1", tuneID: String? = nil, players: String? = nil) -> Recording
    {
        Recording(
            id: id, tuneID: tuneID, source: "microphone", addedAt: noon, state: "ready", players: players)
    }

    private func rows(_ recording: Recording, tuneTitle: String? = nil) -> ScreenRows {
        ScreenRows(
            recording: recording, file: nil, tuneID: recording.tuneID, tuneTitle: tuneTitle, partStructure: nil,
            shownPlace: nil)
    }

    @Test func detailRowsForAFiledRecording() throws {
        let filed = rows(recording(tuneID: "t1"), tuneTitle: "Kitchen Girl")
        let shown = RecordingPageRows.rows(filed)
        #expect(shown.map(\.id) == [.tune, .recorded, .players])
        #expect(try #require(shown.first).text == "Kitchen Girl")
    }

    @Test func detailRowsForAnUnfiledRecording() {
        #expect(RecordingPageRows.rows(rows(recording())).map(\.id) == [.recorded, .players])
        // A recording whose tune was deleted has no live tune id.
        #expect(
            RecordingPageRows.rows(rows(recording(tuneID: nil), tuneTitle: nil)).map(\.id) == [.recorded, .players])
    }

    @Test func detailRowsShowEmptyValues() throws {
        let shown = RecordingPageRows.rows(rows(recording()))
        let players = try #require(shown.first { $0.id == .players })
        #expect(players.text == nil)
        #expect(players.value(emptyText: RecordingPageCopy.notSet) == "Not Set")
    }

    @Test func recordingNotesWriteToTheirOwnRecording() async throws {
        let store = try root.open()
        try await store.write { writer in
            try writer.put(recording("a"), at: noon)
            try writer.put(recording("b"), at: noon)
        }
        let model = RecordingAttributeModel(store: store, recordingID: "a", analytics: sink.client)

        model.writeNotes("B part slow")
        await model.settleNotesWrites()

        let first = try await store.read { db in try Recording.fetchOne(db, key: "a") }
        let second = try await store.read { db in try Recording.fetchOne(db, key: "b") }
        #expect(first?.notes == "B part slow")
        #expect(second?.notes == nil)
        #expect(model.notesFailure == nil)
    }

    @Test func aBurstOfTypingSavesTheLastTextInFewerWrites() async throws {
        let store = try root.open()
        try await store.write { writer in try writer.put(recording("a"), at: noon) }
        // The model reads the clock once for each write it makes.
        var writes = 0
        let model = RecordingAttributeModel(
            store: store, recordingID: "a", analytics: sink.client,
            now: {
                writes += 1
                return noon
            })
        let typed = ["B", "B p", "B part"]

        for text in typed { model.writeNotes(text) }
        await model.settleNotesWrites()

        let saved = try await store.read { db in try Recording.fetchOne(db, key: "a") }
        #expect(saved?.notes == "B part")
        #expect(writes < typed.count)
    }
}
