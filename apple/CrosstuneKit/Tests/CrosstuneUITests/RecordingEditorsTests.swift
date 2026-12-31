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
    private let banjo = "five_string_banjo"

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

    private func detailsEdited(_ fields: [String]) -> RecordingAnalyticsSink.Capture {
        .init(
            name: "recording_details_edited",
            properties: [
                "fields_changed": .strings(fields), "origin": .string("recorded"), "recording_id": .string("r1"),
            ])
    }

    @Test func playersSaveTheNamesTypedAsTheEditorCloses() async throws {
        let store = try root.open()
        let opened = recording()
        try await put(opened, in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)
        let editor = NameListEditorModel()

        var session = RecordingEdit.players(opened, editor: editor)
        editor.setText("Bruce Molsky", names: &session.draft)
        editor.submit(names: &session.draft)
        // The second name is still typed, not added, as the editor closes.
        editor.setText("Rayna Gellert", names: &session.draft)
        var committed: [[String]] = []
        session.end(.dismissed) { committed.append($0) }
        #expect(committed == [["Bruce Molsky", "Rayna Gellert"]])
        #expect(editor.text.isEmpty)
        await model.setPlayerNames(try #require(committed.first))

        let saved = try #require(try await stored(in: store))
        #expect(saved.playerNames == ["Bruce Molsky", "Rayna Gellert"])
        #expect(saved.players == "Bruce Molsky, Rayna Gellert")
        #expect(sink.captures == [detailsEdited(["players"])])

        // A save of the names it already has writes nothing and reports nothing.
        await model.setPlayerNames(["Bruce Molsky", "Rayna Gellert"])
        #expect(sink.captures.count == 1)
    }

    @Test func escapeWritesNothing() async throws {
        let opened = recording(label: "Recording 1")
        let editor = NameListEditorModel()

        var players = RecordingEdit.players(opened, editor: editor)
        editor.setText("Ada", names: &players.draft)
        var committedPlayers: [[String]] = []
        players.end(.escaped) { committedPlayers.append($0) }
        players.end(.leaving(stillPresented: false, asSheet: true)) { committedPlayers.append($0) }
        #expect(committedPlayers.isEmpty)
        #expect(editor.text.isEmpty)

        var source = RecordingEdit.source(opened)
        source.draft.name = "Slippery-Hill"
        var committedSources: [RecordingSourceDraft] = []
        source.end(.escaped) { committedSources.append($0) }
        #expect(committedSources.isEmpty)
    }

    @Test func keySavesTheKeyAndModeAndReportsAModeChangeAsAKeyChange() async throws {
        let store = try root.open()
        try await put(recording(), in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        await model.setKey(RecordingKeyDraft(key: "D", mode: "major"))
        var saved = try #require(try await stored(in: store))
        #expect(saved.key == "D" && saved.mode == "major")
        await model.setKey(RecordingKeyDraft(key: "D", mode: "major"))
        await model.setKey(RecordingKeyDraft(key: "D", mode: "dorian"))
        #expect(try await stored(in: store)?.mode == "dorian")
        await model.setKey(RecordingKeyDraft(key: "", mode: "dorian"))
        saved = try #require(try await stored(in: store))
        #expect(saved.key == nil && saved.mode == "dorian")
        await model.setKey(RecordingKeyDraft(key: "", mode: ""))
        saved = try #require(try await stored(in: store))
        #expect(saved.key == nil && saved.mode == nil)
        #expect(sink.captures == Array(repeating: detailsEdited(["key"]), count: 4))
    }

    @Test func theKeyEditorOpensOnTheKeyAndMode() {
        let opened = Recording(
            id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready", key: "D", mode: "major")
        #expect(RecordingEdit.key(opened).draft == RecordingKeyDraft(key: "D", mode: "major"))
        #expect(RecordingEdit.key(recording()).draft == RecordingKeyDraft(key: "", mode: ""))
    }

    /// The mode rows show a mode this build does not know as unset, and a pick there sets the one
    /// mode and keeps the key.
    @Test func theModeRowsSetTheOneModeAndKeepTheKey() {
        var draft = RecordingKeyDraft(key: "A", mode: "lydian")
        #expect(draft.modeRows.modes == [])
        var picked = draft.modeRows
        picked.modes = ["dorian"]
        draft.modeRows = picked
        #expect(draft == RecordingKeyDraft(key: "A", mode: "dorian"))
        picked.modes = []
        draft.modeRows = picked
        #expect(draft == RecordingKeyDraft(key: "A", mode: ""))
    }

    @Test func aKeyPickSavesAStoredModeThisBuildDoesNotKnow() async throws {
        let store = try root.open()
        let opened = Recording(
            id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready", key: "D", mode: "lydian")
        try await put(opened, in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        var session = RecordingEdit.key(opened)
        session.draft.key = "A"
        var committed: [RecordingKeyDraft] = []
        session.end(.dismissed) { committed.append($0) }
        await model.setKey(try #require(committed.first))

        let saved = try #require(try await stored(in: store))
        #expect(saved.key == "A" && saved.mode == "lydian")
    }

    @Test func sourceSavesItsNameAndLinkTrimmed() async throws {
        let store = try root.open()
        let opened = recording()
        try await put(opened, in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        var session = RecordingEdit.source(opened)
        session.draft = RecordingSourceDraft(name: " Slippery-Hill ", link: " slippery-hill.com/x ")
        var committed: [RecordingSourceDraft] = []
        session.end(.dismissed) { committed.append($0) }
        await model.setSource(try #require(committed.first))

        var saved = try #require(try await stored(in: store))
        #expect(saved.sourceName == "Slippery-Hill")
        #expect(saved.sourceURL == "slippery-hill.com/x")

        // Clearing the link alone reports the link alone.
        await model.setSource(RecordingSourceDraft(name: "Slippery-Hill", link: "  "))
        saved = try #require(try await stored(in: store))
        #expect(saved.sourceName == "Slippery-Hill")
        #expect(saved.sourceURL == nil)
        #expect(sink.captures == [detailsEdited(["source", "source_link"]), detailsEdited(["source_link"])])
    }

    @Test func tuningAndCapoChangesLandOnTheRecordingAlone() async throws {
        let store = try root.open()
        let tuneID = try await tune("Kitchen Girl", in: store)
        var opened = recording(tuneID: tuneID)
        opened.tunings = ["theremin": .string("open")]
        try await put(opened, in: store)
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)

        await model.setTuning(TuningChange(instrument: banjo, tuning: .value("Open G (gDGBD)")))
        await model.setTuning(TuningChange(instrument: banjo, capo: .value(2)))
        // A change to what is already stored writes nothing and reports nothing.
        await model.setTuning(TuningChange(instrument: banjo, capo: .value(2)))

        let saved = try #require(try await stored(in: store))
        #expect(
            saved.tunings == [
                "theremin": .string("open"),
                banjo: .object(["tuning": .string("Open G (gDGBD)"), "capo": .integer(2)]),
            ])
        let tune = try await store.read { db in try Tune.fetchOne(db, key: tuneID) }
        #expect(tune?.tunings == [:])
        #expect(sink.captures == [detailsEdited(["tunings"]), detailsEdited(["tunings"])])
    }

    /// The Other Tuning… editor opens on the stored entry and saves only what was changed, trimmed.
    @Test(
        arguments: [
            (TuningValues(tuning: " Sawmill ", capo: 2), .value("Sawmill"), .keep),
            (TuningValues(tuning: "Open G", capo: 4), .keep, .value(4)),
            (TuningValues(tuning: " ", capo: nil), .value(nil), .value(nil)),
        ] as [(TuningValues, Patch<String?>, Patch<Int64?>)])
    func theTuningEditorSavesOnlyThePartsChanged(
        _ edited: TuningValues, _ tuning: Patch<String?>, _ capo: Patch<Int64?>
    ) throws {
        var opened = recording()
        opened.tunings = [banjo: .object(["tuning": .string("Open G"), "capo": .integer(2)])]
        var session = RecordingEdit.tuning(opened, instrument: banjo)
        #expect(session.draft == TuningValues(tuning: "Open G", capo: 2))

        session.draft = edited
        let ended = session.end(.dismissed)
        let value = try #require(ended)

        #expect(
            value.change(from: session.stored, instrument: banjo)
                == TuningChange(instrument: banjo, tuning: tuning, capo: capo))
    }

    enum TuningOwner: CaseIterable, Sendable {
        case recording
        case tune
    }

    /// One part of the entry edited while the other part syncs in, and what is stored after.
    struct SyncedTuningPart: Sendable {
        let edited: TuningValues
        let synced: TuningValues
        let saved: TuningValues
    }

    @Test(
        arguments: TuningOwner.allCases,
        [
            SyncedTuningPart(
                edited: TuningValues(tuning: "Sawmill", capo: 2), synced: TuningValues(tuning: "Open G", capo: 5),
                saved: TuningValues(tuning: "Sawmill", capo: 5)),
            SyncedTuningPart(
                edited: TuningValues(tuning: "Open G", capo: 4), synced: TuningValues(tuning: "Double C", capo: 2),
                saved: TuningValues(tuning: "Double C", capo: 4)),
        ])
    func aPartThatSyncsWhileTheTuningEditorIsOpenIsKept(_ owner: TuningOwner, _ part: SyncedTuningPart) async throws {
        let opened = setTuning([:], instrument: banjo, tuning: "Open G", capo: 2)
        let synced = setTuning([:], instrument: banjo, tuning: part.synced.tuning, capo: part.synced.capo)
        let saved: TuningValues
        switch owner {
        case .recording:
            let store = try root.open()
            var recording = recording()
            recording.tunings = opened
            var session = RecordingEdit.tuning(recording, instrument: banjo)
            recording.tunings = synced
            try await put(recording, in: store)
            session.draft = part.edited
            let ended = session.end(.done)
            let value = try #require(ended)
            let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)
            await model.setTuning(value.change(from: session.stored, instrument: banjo))
            saved = TuningValues(try #require(try await stored(in: store)).tunings, instrument: banjo)
        case .tune:
            var tune = Tune(createdAt: noon, title: "T", tunings: opened)
            let userTune = UserTune(createdAt: noon, tuneID: tune.id, status: "known")
            var session = AttributeEditSession(stored: TuningValues(opened, instrument: banjo))
            tune.tunings = synced
            session.draft = part.edited
            let ended = session.end(.done)
            let value = try #require(ended)
            var values = TuneFormValues(tune: tune, userTune: userTune)
            values.apply(value.change(from: session.stored, instrument: banjo))
            saved = values.tuning(banjo)
        }
        #expect(saved == part.saved)
    }

    /// What follows a tuning whose write failed while the editor stays open, and what is stored after.
    struct AfterFailedTuning: Sendable {
        /// The fret picked next, nil when the editor closes with nothing more changed.
        let pickedCapo: Int64?
        /// The fret that a sync stores in between.
        let syncedCapo: Int64
        let savedCapo: Int64
    }

    @Test(
        arguments: TuningOwner.allCases,
        [
            AfterFailedTuning(pickedCapo: 4, syncedCapo: 2, savedCapo: 4),
            AfterFailedTuning(pickedCapo: nil, syncedCapo: 5, savedCapo: 5),
        ])
    func aTuningWhoseWriteFailedIsSavedAsTheEditorCloses(_ owner: TuningOwner, _ next: AfterFailedTuning) async throws {
        let store = try root.open()
        let opened = setTuning([:], instrument: banjo, tuning: "Open G", capo: 2)
        let synced = setTuning([:], instrument: banjo, tuning: "Open G", capo: next.syncedCapo)
        let table: String
        let write: @MainActor (TuningChange) async -> Bool
        let sync: () async throws -> Void
        let tunings: () async throws -> JSONObject?
        switch owner {
        case .recording:
            table = "recordings"
            var recording = recording()
            recording.tunings = opened
            try await put(recording, in: store)
            recording.tunings = synced
            sync = { [recording] in try await put(recording, in: store) }
            let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)
            write = { await model.setTuning($0) }
            tunings = { try await stored(in: store)?.tunings }
        case .tune:
            table = "tunes"
            var tune = Tune(id: "t1", createdAt: noon, title: "T", tunings: opened)
            let userTune = UserTune(createdAt: noon, tuneID: "t1", status: "known")
            try await store.write { [tune] writer in
                try writer.put(tune, at: noon)
                try writer.put(userTune, at: noon)
            }
            tune.tunings = synced
            sync = { [tune] in try await store.write { writer in try writer.put(tune, at: noon) } }
            let model = TuneModel(store: store, tuneID: "t1", analytics: sink.client)
            write = { change in await model.write { $0.apply(change) }.value }
            tunings = { try await store.read { db in try Tune.fetchOne(db, key: "t1") }?.tunings }
        }
        let editor = AttributeEditorModel(
            session: AttributeEditSession(stored: TuningValues(opened, instrument: banjo)))
        let commit: AttributeCommit<TuningValues> = { [banjo] in
            await write($0.change(from: $1, instrument: banjo))
        }

        try await store.write { writer in
            try writer.db.execute(
                sql: "CREATE TRIGGER refuse BEFORE UPDATE ON \(table) BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        editor.save(TuningValues(tuning: "Sawmill", capo: 2), commit: commit)
        await editor.settleWrites()
        try await store.write { writer in try writer.db.execute(sql: "DROP TRIGGER refuse") }
        #expect(TuningValues(try #require(try await tunings()), instrument: banjo).tuning == "Open G")

        try await sync()
        if let capo = next.pickedCapo { editor.session.draft.capo = capo }
        editor.end(.dismissed, commit: commit)
        await editor.settleWrites()

        #expect(
            TuningValues(try #require(try await tunings()), instrument: banjo)
                == TuningValues(tuning: "Sawmill", capo: next.savedCapo))
    }

    /// The editor can close before the failure of its last save is known.
    @Test func aSaveMadeDuringAWriteThatFailsCarriesItsValueToo() async {
        let editor = AttributeEditorModel(session: AttributeEditSession(stored: TuningValues(tuning: "Open G")))
        var changes: [TuningChange] = []
        let commit: AttributeCommit<TuningValues> = { [banjo] value, stored in
            await Task.yield()
            changes.append(value.change(from: stored, instrument: banjo))
            return changes.count > 1
        }

        editor.save(TuningValues(tuning: "Sawmill"), commit: commit)
        editor.session.draft.capo = 4
        editor.end(.dismissed, commit: commit)
        await editor.settleWrites()

        #expect(changes.last == TuningChange(instrument: banjo, tuning: .value("Sawmill"), capo: .value(4)))
    }

    @Test func aRenameReportsItsScopeAndTheList() throws {
        let store = try root.open()
        let model = RecordingAttributeModel(store: store, recordingID: "r1", analytics: sink.client)
        model.reportRename(.everywhere)
        #expect(
            sink.captures == [
                .init(name: "name_renamed", properties: ["scope": .string("everywhere"), "field": .string("players")])
            ])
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
        await model.setPlayerNames(["Ada"])
        #expect(model.failure(at: .details) == nil)
        #expect(await editor.leave() == nil)
        #expect(edit.failure == nil)

        let gone = try #require(try await stored(in: store))
        #expect(gone.label == "Recording 1")
        #expect(gone.playerNames.isEmpty)
        #expect(gone.placeName == nil)
        #expect(gone.placeLat == nil)
        #expect(sink.calls.isEmpty)
    }

}
