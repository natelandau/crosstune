import CrosstuneAnalytics
import CrosstuneCommands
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

    private func rows(_ recording: Recording, tuneTitle: String? = nil) -> ScreenRows {
        ScreenRows(
            recording: recording, file: nil, tuneID: recording.tuneID, tuneTitle: tuneTitle, partStructure: nil,
            shownPlace: nil)
    }

    private func shown(_ recording: Recording) -> [AttributeColumnRow<RecordingAttributeID>] {
        RecordingPageRows.rows(rows(recording, tuneTitle: recording.tuneID == nil ? nil : "Kitchen Girl"))
    }

    @Test(
        arguments: [
            (detailsRecording(tuneID: "t1"), [RecordingAttributeID.tune, .recorded, .players]),
            (detailsRecording(), [.recorded, .players]),
            (detailsRecording(key: "D"), [.recorded, .players, .key]),
            (detailsRecording(sourceName: "Slippery-Hill"), [.recorded, .players, .source]),
            (detailsRecording(sourceURL: "slippery-hill.com/x"), [.recorded, .players, .source]),
            (
                detailsRecording(tuneID: "t1", key: "D", sourceName: "Slippery-Hill"),
                [.tune, .recorded, .players, .key, .source]
            ),
            (
                detailsRecording(
                    key: "D", sourceName: "Slippery-Hill",
                    tunings: ["five_string_banjo": storedTuning(capo: 2), "violin": storedTuning("GDAE")]),
                [.recorded, .players, .key, .tuning("violin"), .capo("five_string_banjo"), .source]
            ),
        ])
    func detailRowsInOrder(_ recording: Recording, ids: [RecordingAttributeID]) {
        #expect(shown(recording).map(\.id) == ids)
    }

    @Test func theTuneRowNamesTheTune() throws {
        #expect(try #require(shown(detailsRecording(tuneID: "t1")).first).text == "Kitchen Girl")
    }

    @Test func playersShowAsNamesAndReadNotSetWithNone() throws {
        let empty = try #require(shown(detailsRecording()).first { $0.id == .players })
        #expect(empty.names == [])
        #expect(empty.value(emptyText: RecordingPageCopy.notSet) == "Not Set")
        let two = try #require(
            shown(detailsRecording(playerNames: ["Bruce Molsky", "Rayna Gellert"])).first { $0.id == .players })
        #expect(two.names == ["Bruce Molsky", "Rayna Gellert"])
        #expect(
            two.accessibilityLabel(emptyText: RecordingPageCopy.notSet) == "Players, Bruce Molsky, Rayna Gellert")
    }

    @Test func theKeyRowReadsAFlatInWords() throws {
        let key = try #require(shown(detailsRecording(key: "Bb")).first { $0.id == .key })
        #expect(key.text == "Bb")
        #expect(key.accessibilityLabel(emptyText: RecordingPageCopy.notSet) == "Key, B flat")
    }

    /// The Key row reads as a tune's: the key and its mode, a mode alone, and never `other`.
    @Test(
        arguments: [
            (detailsRecording(key: "D", mode: "major"), "D major", "Key, D major"),
            (detailsRecording(key: "Bb", mode: "major"), "Bb major", "Key, B flat major"),
            (detailsRecording(key: "D", mode: "other"), "D", "Key, D"),
            (detailsRecording(mode: "dorian"), "dorian", "Key, dorian"),
        ])
    func theKeyRowShowsTheModeAsATuneDoes(_ recording: Recording, text: String, spoken: String) throws {
        let key = try #require(shown(recording).first { $0.id == .key })
        #expect(key.text == text)
        #expect(key.accessibilityLabel(emptyText: RecordingPageCopy.notSet) == spoken)
    }

    @Test func keyAndSourceRowsShowTheirValues() throws {
        let rows = shown(detailsRecording(key: "D", sourceName: "Slippery-Hill"))
        #expect(rows.first { $0.id == .key }?.text == "D")
        #expect(rows.first { $0.id == .source }?.text == "Slippery-Hill")
        // A link with no source name shows the link.
        let linkAlone = shown(detailsRecording(sourceURL: "slippery-hill.com/x"))
        #expect(linkAlone.first { $0.id == .source }?.text == "slippery-hill.com/x")
    }

    @Test(
        arguments: [
            (String?.none, String?.none),
            ("http://example.com/a", "http://example.com/a"),
            ("example.com/a", "https://example.com/a"),
            ("javascript:alert(1)", nil),
            ("not a link", nil),
        ])
    func theSourceRowOpensOnlyAWebAddress(typed: String?, opens: String?) throws {
        let source = try #require(
            shown(detailsRecording(sourceName: "Slippery-Hill", sourceURL: typed)).first { $0.id == .source })
        #expect(source.link?.url.absoluteString == opens)
        if opens != nil { #expect(source.link?.label == "Open Slippery-Hill") }
    }

    @Test(
        arguments: [
            (detailsRecording(), [RecordingAttributeID.key, .tuning("violin"), .source]),
            (detailsRecording(key: "D"), [.tuning("violin"), .source]),
            (detailsRecording(sourceName: "Slippery-Hill"), [.key, .tuning("violin")]),
            (detailsRecording(key: "D", sourceURL: "slippery-hill.com/x"), [.tuning("violin")]),
            (detailsRecording(mode: "major"), [.tuning("violin"), .source]),
            (detailsRecording(mode: "other"), [.key, .tuning("violin"), .source]),
            (detailsRecording(key: "D", tunings: ["violin": storedTuning("GDAE")]), [.source]),
        ])
    func addDetailOffersTheEmptyDetails(_ recording: Recording, addable: [RecordingAttributeID]) {
        #expect(RecordingPageRows.addable(recording, instruments: ["violin"]) == addable)
    }

    /// Each set value is a row, a capo after its tuning and the instruments in their usual order.
    /// An instrument this build does not know, and an entry that is not an object, give none.
    @Test(
        arguments: [
            ([:], []),
            (["violin": storedTuning("GDAE")], ["\(violinTuning): GDAE"]),
            (
                ["five_string_banjo": storedTuning("Open G (gDGBD)", capo: 2), "violin": storedTuning("AEAE")],
                ["\(violinTuning): AEAE", "\(banjoTuning): Open G (gDGBD)", "\(banjoCapo): 2"]
            ),
            (["five_string_banjo": storedTuning(capo: 2)], ["\(banjoCapo): 2"]),
            (["theremin": storedTuning("GDAE"), "violin": .string("GDAE")], []),
        ] as [(JSONObject, [String])])
    func everyStoredTuningIsARow(_ tunings: JSONObject, shown: [String]) {
        let rows = TuningDetailRows.set(tunings, played: [])
        #expect(rows.map { "\($0.label): \($0.text ?? "")" } == shown)
    }

    @Test(
        arguments: [
            ([:], ["violin", "five_string_banjo"], ["violin", "five_string_banjo"]),
            (["violin": storedTuning("GDAE")], ["violin", "five_string_banjo"], ["five_string_banjo"]),
            (["five_string_banjo": storedTuning(capo: 2)], ["five_string_banjo"], ["five_string_banjo"]),
            (["violin": .string("GDAE")], ["violin"], ["violin"]),
            (["guitar": storedTuning(capo: 3)], ["violin"], ["violin", "guitar"]),
            ([:], [], []),
        ] as [(JSONObject, Set<String>, [String])])
    func aTuningIsOfferedForEachInstrumentPlayedOrWithACapo(
        _ tunings: JSONObject, instruments: Set<String>, offered: [String]
    ) {
        #expect(TuningDetailRows.addable(tunings, instruments: instruments) == offered)
    }

    @Test func thePageReadsTheInstrumentsTheMusicianPlays() async throws {
        let store = try root.open()
        let settingsRow = settingsID(clerkUserID: store.userID)
        try await store.write { writer in
            try writer.put(detailsRecording("a"), at: noon)
            try writer.put(
                UserSettings(
                    id: settingsRow, createdAt: noon, audioQuality: "standard", instruments: ["mandolin"]),
                at: noon)
        }

        let read = try await store.read { db in try ScreenRows.fetch(db, id: "a", settingsRow: settingsRow) }

        #expect(read?.instruments == ["mandolin"])
    }

    /// Fails until the web client's Source copy lands beside this lane's.
    @Test func sourceWordsMatchTheWeb() throws {
        try expectMatchesWeb(
            "web/src/features/recording/recordingPageCopy.ts",
            [
                ("SOURCE_LABEL", RecordingPageCopy.source), ("LINK_LABEL", RecordingPageCopy.link),
                ("SOURCE_HELP", RecordingPageCopy.sourceHelp),
            ])
    }

    @Test func recordingNotesWriteToTheirOwnRecording() async throws {
        let store = try root.open()
        try await store.write { writer in
            try writer.put(detailsRecording("a"), at: noon)
            try writer.put(detailsRecording("b"), at: noon)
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
        try await store.write { writer in try writer.put(detailsRecording("a"), at: noon) }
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

private let violinTuning = TuneFieldLabels.tuning("violin", played: [])
private let banjoTuning = TuneFieldLabels.tuning("five_string_banjo", played: [])
private let banjoCapo = TuneFieldLabels.capo("five_string_banjo", played: [])

private func detailsRecording(
    _ id: String = "r1", tuneID: String? = nil, playerNames: [String] = [], key: String? = nil,
    mode: String? = nil, sourceName: String? = nil, sourceURL: String? = nil, tunings: JSONObject = [:]
) -> Recording {
    Recording(
        id: id, tuneID: tuneID, source: "microphone", addedAt: noon, state: "ready", playerNames: playerNames,
        sourceName: sourceName, sourceURL: sourceURL, key: key, mode: mode, tunings: tunings)
}
