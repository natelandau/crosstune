import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneUI

private func file(_ state: LocalFileState) -> RecordingFile {
    RecordingFile(id: UUID().uuidString, localState: state, updatedAt: noon)
}

@Suite struct DeleteTuneMessageTests {
    /// The warning that deleted recordings cannot come back shows only when one the delete can
    /// remove has not uploaded.
    @Test(
        arguments: [
            ([], false), ([.uploaded], false), ([.downloaded, nil], false), ([.captured], true),
            ([.uploaded, .failedUpload], true),
        ] as [([LocalFileState?], Bool)])
    func warnsOnlyWhenADeletableRecordingHasNotUploaded(states: [LocalFileState?], warns: Bool) {
        let files = states.map { state in state.map(file) }
        for tuneCount in [1, 3] {
            let message = DeleteTuneMessage.message(tuneCount: tuneCount, recordingFiles: files)
            #expect(message.contains(DeleteTuneMessage.notUploaded) == warns)
        }
    }

    @Test func namesTheKeptRecordingsOnlyWhenThereAreSome() {
        for tuneCount in [1, 3] {
            let none = DeleteTuneMessage.message(tuneCount: tuneCount, recordingFiles: [])
            let some = DeleteTuneMessage.message(tuneCount: tuneCount, recordingFiles: [file(.uploaded)])
            #expect(none != some)
        }
    }

    /// The button that also deletes recordings exists only when one can go.
    @Test(arguments: [(1, 0, false), (1, 1, true), (1, 3, true), (4, 0, false), (4, 9, true)])
    func offersTheRecordingsButtonOnlyWhenARecordingCanGo(tuneCount: Int, recordingCount: Int, offered: Bool) {
        #expect(
            (DeleteTuneMessage.deleteRecordingsButton(tuneCount: tuneCount, recordingCount: recordingCount) != nil)
                == offered)
    }

    @Test func leavesOutASplitParentTheDeleteKeepsForItsWaitingPiece() throws {
        let tune = Tune(createdAt: noon, title: "Old Joe Clark")
        let detail = TuneDetail(
            tune: tune, userTune: UserTune(createdAt: noon, tuneID: tune.id, status: "known"),
            recordings: [
                TuneRecording(
                    recording: Recording(id: "parent", tuneID: tune.id, source: "microphone"),
                    file: file(.captured), holdsSplitAudio: true, keptByTuneDelete: true),
                TuneRecording(recording: Recording(id: "other", tuneID: tune.id, source: "microphone"), file: nil),
            ])
        #expect(detail.deletableRecordingCount == 1)
        #expect(detail.deleteRecordingsButton != nil)
    }

    @Test func offersOnlyTheKeepActionWhenEveryRecordingIsHeld() throws {
        let tune = Tune(createdAt: noon, title: "Old Joe Clark")
        let detail = TuneDetail(
            tune: tune, userTune: UserTune(createdAt: noon, tuneID: tune.id, status: "known"),
            recordings: [
                TuneRecording(
                    recording: Recording(id: "parent", tuneID: tune.id, source: "microphone"),
                    file: file(.captured), holdsSplitAudio: true, keptByTuneDelete: true)
            ])
        #expect(detail.deletableRecordingCount == 0)
        #expect(detail.deleteRecordingsButton == nil)
    }

    @Test func aTuneDeleteCountsAParentWhoseWaitingPieceIsFiledUnderTheSameTune() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try writer.put(Tune(id: "t1", createdAt: noon, title: "Old Joe Clark"))
            try writer.put(UserTune(createdAt: noon, tuneID: "t1", status: "known"))
            try writer.put(Recording(id: "parent", tuneID: "t1", source: "microphone", state: "ready"))
            try writer.put(
                Recording(
                    id: "piece", tuneID: "t1", source: "microphone", state: "processing", splitFromID: "parent",
                    createdBySplitID: "s1"))
        }
        let detail = try #require(
            try await store.read { db in try TuneDetail.fetch(db, tuneID: "t1", settingsID: "none") })
        #expect(detail.recordings.first { $0.id == "parent" }?.holdsSplitAudio == true)
        #expect(detail.deletableRecordingCount == 2)
    }

    @Test func aBulkDeleteLeavesOutASplitParentTheDeleteKeeps() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try writer.put(Recording(id: "parent", tuneID: "t1", source: "microphone", state: "ready"))
            try writer.put(
                Recording(
                    id: "piece", tuneID: nil, source: "microphone", state: "processing", splitFromID: "parent",
                    createdBySplitID: "s1"))
            try writer.put(Recording(id: "other", tuneID: "t1", source: "microphone", state: "ready"))
        }
        let files = try await store.read { db in try BulkActions.recordingFiles(db, tuneIDs: ["t1"]) }
        #expect(files.count == 1)
    }
}

struct TuneDetailTests {
    private func detail(
        _ tune: Tune, status: String = "known", learnedFrom: String? = nil, learnedOn: String? = nil,
        notes: String? = nil, archived: Bool = false, instruments: Set<String> = []
    ) -> TuneDetail {
        TuneDetail(
            tune: tune,
            userTune: UserTune(
                createdAt: noon, tuneID: tune.id, status: status, learnedFrom: learnedFrom, learnedOn: learnedOn,
                notes: notes, archivedAt: archived ? noon : nil),
            instruments: instruments)
    }

    private func tunings(_ entries: [String: (String?, Int64?)]) -> JSONObject {
        entries.mapValues { tuning, capo in
            var entry: JSONObject = [:]
            if let tuning { entry["tuning"] = .string(tuning) }
            if let capo { entry["capo"] = .integer(capo) }
            return .object(entry)
        }
    }

    @Test func showsEveryTuningStandardIncludedAndAlwaysNamesTheInstrument() {
        let tune = Tune(
            createdAt: noon, title: "Cluck Old Hen",
            tunings: tunings([
                "violin": ("Standard (GDAE)", nil), "five_string_banjo": ("Sawmill (gDGCD)", 2), "guitar": (nil, 3),
            ]))
        // Guitar is not played, but a value it holds always shows so it never becomes unreachable.
        #expect(
            detail(tune, instruments: ["violin"]).tunings == [
                "Violin: Standard (GDAE)", "5\u{2011}String Banjo: Sawmill (gDGCD), capo 2", "Guitar: Capo 3",
            ])
    }

    @Test func showsNoTuningForAPlayedInstrumentTheTuneHoldsNothingFor() {
        let tune = Tune(createdAt: noon, title: "Tam Lin")
        #expect(detail(tune, instruments: ["violin", "mandolin"]).tunings == [])
    }

    @Test func treatsAWhitespaceNoteAsUnset() {
        let tune = Tune(createdAt: noon, title: "Soldier's Joy")
        #expect(detail(tune, notes: " \n ").notes == nil)
        #expect(detail(tune, notes: "Drive the B part").notes == "Drive the B part")
    }

    @Test(arguments: ["2024-3-4", "sometime in 2024", "2024-02-30", "2024-13-05", "2024-00-10"])
    func showsALearnedOnValueItCannotReadAsStored(value: String) {
        #expect(TuneDetail.learnedOn(value, locale: Locale(identifier: "en_US")) == value)
    }

    @Test func offersLyricsOnlyWhenTheyHoldWords() {
        #expect(detail(Tune(createdAt: noon, title: "a")).hasLyrics == false)
        #expect(detail(Tune(createdAt: noon, title: "a", lyrics: " \n\t ")).hasLyrics == false)
        #expect(detail(Tune(createdAt: noon, title: "a", lyrics: "\nGrasshopper sitting")).hasLyrics)
    }

    @Test func joinsTheAlternateTitles() {
        #expect(detail(Tune(createdAt: noon, title: "a")).alternateTitles == nil)
        #expect(
            detail(Tune(createdAt: noon, title: "a", alternateTitles: ["Love Somebody", "Soldier's Joy Reel"]))
                .alternateTitles == "Love Somebody, Soldier's Joy Reel")
    }
}

@MainActor
@Suite struct TuneModelTests {
    private let soldiersJoy = SampleCatalog.entries[0]

    @Test func readsTheTuneWithItsMediaListsAndInstruments() async throws {
        let root = TemporaryRoot()
        let model = TuneModel(store: try await SampleCatalog.copiedStore(root: root.url), tuneID: soldiersJoy.tune.id)
        #expect(model.phase == .loading)
        try await eventually { model.shown != nil }
        let detail = try #require(model.shown)
        #expect(detail.tune.title == "Soldier's Joy")
        #expect(detail.links.map(\.id) == ["sample_link_youtube", "sample_link_spotify"])
        #expect(detail.recordings.map(\.id) == ["sample_recording_ready_here"])
        #expect(detail.recordings.first?.file?.localState == .downloaded)
        #expect(detail.lists.map(\.list.name) == ["Tuesday session"])
        #expect(detail.lists.first?.itemID == "sample_item_session_0")
        #expect(detail.instruments == SampleCatalog.instruments)
        #expect(detail.searchProviders == SampleCatalog.searchProviders)
        #expect(detail.tunings == ["Violin: Standard (GDAE)"])
        #expect(detail.deleteTitle == "Delete \"Soldier's Joy\"?")
        #expect(detail.deletableRecordingCount == 1)
    }

    @Test func readsWhatPlaysFirstFromTheSettings() async throws {
        let root = TemporaryRoot()
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let model = TuneModel(store: store, tuneID: soldiersJoy.tune.id)
        try await eventually { model.shown?.playFirst == UserSettings.playFirstRecordings }
        try await Commands(store: store).setPlayFirst(
            clerkUserID: store.userID, playFirst: UserSettings.playFirstAppleMusic)
        try await eventually { model.shown?.playFirst == UserSettings.playFirstAppleMusic }
    }

    @Test func showsAnUnknownTuneAsGone() async throws {
        let root = TemporaryRoot()
        let model = TuneModel(store: try await SampleCatalog.copiedStore(root: root.url), tuneID: "no_such_tune")
        try await eventually { model.phase == .gone }
    }

    @MainActor @Test func waitsForASyncBeforeCallingAnUnknownTuneGone() async throws {
        let root = TemporaryRoot()
        let sync = HeldSync()
        let model = TuneModel(
            store: try await SampleCatalog.copiedStore(root: root.url), tuneID: "no_such_tune",
            syncSinceOpen: sync.tracker())
        try await eventually { sync.started == 1 }
        #expect(model.phase == .loading)
        sync.finish(clean: true)
        try await eventually { model.phase == .gone }
    }

    @Test func reportsAReadThatFailed() async throws {
        let root = TemporaryRoot()
        let store = try await SampleCatalog.copiedStore(root: root.url)
        try await store.write { writer in
            try writer.db.execute(sql: "ALTER TABLE tunes RENAME TO tunes_unreadable")
        }
        let model = TuneModel(store: store, tuneID: soldiersJoy.tune.id)
        try await eventually { model.readFailed }
        #expect(model.phase == .loading)
    }

    @Test func theNextTuneArrivesOnceReadOrFailed() {
        #expect(TuneScreen.arrivalSettled(phase: .loading, readFailed: false) == false)
        #expect(TuneScreen.arrivalSettled(phase: .loading, readFailed: true))
        #expect(TuneScreen.arrivalSettled(phase: .gone, readFailed: false))
    }

    @Test func writesTheArchive() async throws {
        let root = TemporaryRoot()
        let model = TuneModel(store: try await SampleCatalog.copiedStore(root: root.url), tuneID: soldiersJoy.tune.id)
        try await eventually { model.shown != nil }
        await model.setArchived(true)
        try await eventually { model.shown?.isArchived == true }
        await model.setArchived(false)
        try await eventually { model.shown?.isArchived == false }
        #expect(model.failure == nil)
    }

    @Test func removesALinkAndAListEntry() async throws {
        let root = TemporaryRoot()
        let model = TuneModel(store: try await SampleCatalog.copiedStore(root: root.url), tuneID: soldiersJoy.tune.id)
        try await eventually { model.shown != nil }
        await model.removeLink("sample_link_youtube")
        try await eventually { model.shown?.links.map(\.id) == ["sample_link_spotify"] }
        await model.removeFromList(itemID: "sample_item_session_0", listID: SampleCatalog.lists[0].id)
        try await eventually { model.shown?.lists.isEmpty == true }
    }

    /// Removing a row on the page deletes a link, and takes a recording out of the tune while
    /// keeping it in Recordings.
    @Test func removesARowByItsKind() async throws {
        let root = TemporaryRoot()
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let model = TuneModel(store: store, tuneID: soldiersJoy.tune.id)
        try await eventually { model.shown != nil }
        let detail = try #require(model.shown)
        let link = try #require(detail.links.first)
        let recording = try #require(detail.recordings.first)
        await model.remove(.link(link, pinned: false, addsToRecordings: false))
        try await eventually { model.shown?.links.map(\.id) == ["sample_link_spotify"] }
        await model.remove(.recording(recording, pinned: false, heldBack: false))
        try await eventually { model.shown?.recordings.isEmpty == true }
        let kept = try await store.read { db in try Recording.fetchOne(db, key: recording.id) }
        #expect(kept?.deletedAt == nil)
        #expect(kept?.tuneID == nil)
    }

    @Test func pinsALinkAndAnotherRowTakesThePinOver() async throws {
        let root = TemporaryRoot()
        let model = TuneModel(store: try await SampleCatalog.copiedStore(root: root.url), tuneID: soldiersJoy.tune.id)
        try await eventually { model.shown != nil }
        await model.setPlaySource(.link(id: "sample_link_spotify"))
        try await eventually { model.shown?.userTune.playLinkID == "sample_link_spotify" }
        let recordingID = try #require(model.shown?.recordings.first?.id)
        await model.setPlaySource(.recording(id: recordingID))
        try await eventually { model.shown?.userTune.playRecordingID == recordingID }
        #expect(model.shown?.userTune.playLinkID == nil)
    }

    @Test func reportsAFailedWriteBesideTheControlThatMadeIt() async throws {
        let root = TemporaryRoot()
        let store = try await SampleCatalog.copiedStore(root: root.url)
        try await store.write { writer in
            try writer.db.execute(
                sql: "CREATE TRIGGER refuse BEFORE UPDATE ON list_items BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        let model = TuneModel(store: store, tuneID: soldiersJoy.tune.id)
        try await eventually { model.shown != nil }
        await model.removeFromList(itemID: "sample_item_session_0", listID: SampleCatalog.lists[0].id)
        let failure = try #require(model.failure(at: .lists))
        #expect(failure.isEmpty == false)
        #expect(model.failure(at: .screen) == nil && model.failure(at: .media) == nil)
        #expect(model.shown?.lists.count == 1)
        // The next write clears it.
        await model.removeLink("sample_link_youtube")
        #expect(model.failure == nil)
    }

    @Test func deletesTheTuneAndHoldsItsTitleWhileLeaving() async throws {
        let root = TemporaryRoot()
        let store = try await SampleCatalog.copiedStore(root: root.url)
        let model = TuneModel(store: store, tuneID: soldiersJoy.tune.id)
        try await eventually { model.shown != nil }
        #expect(await model.delete(deleteRecordings: false))
        // The tune is gone from the store, but the screen keeps its title on the way out.
        try await eventually { model.phase == .deleting(title: "Soldier's Joy") }
        let tune = try await store.read { db in try Tune.fetchOne(db, key: soldiersJoy.tune.id) }
        #expect(tune?.deletedAt != nil)
        #expect(await model.delete(deleteRecordings: false) == false)
    }

    // MARK: - Single-attribute writes

    private let sink = RecordingAnalyticsSink()

    /// A store holding `tunes`, each with the musician's own row, and a shown model for the first.
    private func attributeModel(
        _ tunes: [Tune], status: String = "want_to_learn", root: TemporaryRoot,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> (CrosstuneStore, TuneModel) {
        let store = try root.open()
        try await store.write { writer in
            for tune in tunes {
                try writer.put(tune, at: noon)
                try writer.put(UserTune(createdAt: noon, tuneID: tune.id, status: status), at: noon)
            }
        }
        let model = TuneModel(store: store, tuneID: tunes[0].id, analytics: sink.client)
        try await eventually(sourceLocation: sourceLocation) { model.shown != nil }
        return (store, model)
    }

    private func storedTune(
        _ store: CrosstuneStore, _ tuneID: String, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> Tune {
        try await store.read { db in try #require(try Tune.fetchOne(db, key: tuneID), sourceLocation: sourceLocation) }
    }

    private func edited(_ fields: [String], _ tuneID: String = "t1") -> RecordingAnalyticsSink.Capture {
        .init(name: "tune_edited", properties: ["fields_changed": .strings(fields), "tune_id": .string(tuneID)])
    }

    @Test func writesKeyAndReportsOnlyKey() async throws {
        let root = TemporaryRoot()
        let (store, model) = try await attributeModel(
            [Tune(id: "t1", createdAt: noon, title: "Sally Ann", composer: "Trad", key: "A")], root: root)

        model.write { $0.key = "D" }

        try await eventually { !sink.captures.isEmpty }
        #expect(sink.captures == [edited(["key"])])
        let tune = try await storedTune(store, "t1")
        #expect(tune.key == "D" && tune.composer == "Trad")
        #expect(model.failure(at: .attributes) == nil)
    }

    @Test func reportsStatusChange() async throws {
        let root = TemporaryRoot()
        let (_, model) = try await attributeModel(
            [Tune(id: "t1", createdAt: noon, title: "Sally Ann")], status: "learning", root: root)

        model.write { $0.status = "known" }

        try await eventually { sink.captures.count == 2 }
        #expect(
            sink.captures == [
                edited(["status"]),
                .init(
                    name: "tune_status_changed",
                    properties: ["from": .string("learning"), "to": .string("known"), "tune_id": .string("t1")]),
            ])
    }

    @Test func typeFillsUnsetTimeSignature() async throws {
        let root = TemporaryRoot()
        let (store, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)

        model.write { $0.tuneType = "Jig" }

        try await eventually { !sink.captures.isEmpty }
        #expect(sink.captures == [edited(["tune_type", "time_signature"])])
        let tune = try await storedTune(store, "t1")
        #expect(tune.tuneType == "Jig" && tune.timeSignature == "6/8")
    }

    @Test func typeKeepsChosenTimeSignature() async throws {
        let root = TemporaryRoot()
        let (store, model) = try await attributeModel(
            [Tune(id: "t1", createdAt: noon, title: "Sally Ann", timeSignature: "2/4")], root: root)

        model.write { $0.tuneType = "Jig" }

        try await eventually { !sink.captures.isEmpty }
        #expect(sink.captures == [edited(["tune_type"])])
        let tune = try await storedTune(store, "t1")
        #expect(tune.tuneType == "Jig" && tune.timeSignature == "2/4")
    }

    @Test func trimsOpenText() async throws {
        let root = TemporaryRoot()
        let (store, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)

        model.write { $0.composer = "  Jay Ungar \n" }

        try await eventually { !sink.captures.isEmpty }
        #expect(sink.captures == [edited(["composer"])])
        #expect(try await storedTune(store, "t1").composer == "Jay Ungar")
    }

    @Test func refusesEmptyTitle() async throws {
        let root = TemporaryRoot()
        let (store, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)

        model.write { $0.title = "   " }

        try await eventually { model.failure(at: .attributes) != nil }
        #expect(model.failure(at: .attributes) == TuneFormModel.titleRequired)
        #expect(model.failure(at: .screen) == nil && model.failure(at: .media) == nil)
        #expect(try await storedTune(store, "t1").title == "Sally Ann")
        #expect(sink.captures.isEmpty)
    }

    @Test func aRefusedDetailShowsInDetailsAlone() async throws {
        let root = TemporaryRoot()
        let (_, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)

        model.writeDetail { $0.learnedOn = "2024-03" }

        try await eventually { model.failure(at: .details) != nil }
        #expect(model.failure(at: .details) == LearnedOnEditor.incomplete)
        #expect(model.failure(at: .attributes) == nil)
    }

    @Test func refusesPartialLearnedOn() async throws {
        let root = TemporaryRoot()
        let (store, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)

        model.write { $0.learnedOn = "2024-03" }

        try await eventually { model.failure(at: .attributes) != nil }
        #expect(model.failure(at: .attributes) == LearnedOnEditor.incomplete)
        let learnedOn = try await store.read { db in
            try UserTune.filter(UserTune.CodingKeys.tuneID == "t1").fetchOne(db)?.learnedOn
        }
        #expect(learnedOn == nil)
        // A whole date lands, and clears the refusal.
        model.write { $0.learnedOn = "2024-03-04" }
        try await eventually { model.shown?.userTune.learnedOn == "2024-03-04" }
        #expect(model.failure(at: .attributes) == nil)
    }

    @Test func aTypePickFillsAnUnsetTimeSignature() async throws {
        let root = TemporaryRoot()
        let (store, model) = try await attributeModel(
            [Tune(id: "t1", createdAt: noon, title: "Sally Ann"), Tune(id: "t2", createdAt: noon, title: "Cooley's")],
            root: root)
        let detail = try #require(model.shown)

        model.write(AttributeEdit.tuneType(detail).patch("Jig"))

        try await eventually { model.shown?.tune.tuneType == "Jig" }
        #expect(try await storedTune(store, "t1").timeSignature == "6/8")
    }

    @Test func aTypePickKeepsATimeSignatureAlreadySet() async throws {
        let root = TemporaryRoot()
        let (store, model) = try await attributeModel(
            [Tune(id: "t1", createdAt: noon, title: "Sally Ann", timeSignature: "4/4")], root: root)
        let detail = try #require(model.shown)

        model.write(AttributeEdit.tuneType(detail).patch("Jig"))

        try await eventually { model.shown?.tune.tuneType == "Jig" }
        #expect(try await storedTune(store, "t1").timeSignature == "4/4")
    }

    @Test func refusesAWholeDateThatIsNotOnTheCalendar() async throws {
        let root = TemporaryRoot()
        let (_, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)

        model.write { $0.learnedOn = "2024-02-30" }

        try await eventually { model.failure(at: .attributes) != nil }
        #expect(model.failure(at: .attributes) == LearnedOnEditor.incomplete)
        #expect(model.shown?.userTune.learnedOn == nil)
        #expect(sink.captures.isEmpty)
    }

    @Test func clearsLearnedOn() async throws {
        let root = TemporaryRoot()
        let (_, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)
        model.write { $0.learnedOn = "2024-03-04" }

        model.write { $0.learnedOn = "" }

        try await eventually { sink.captures.count == 2 }
        #expect(sink.captures == [edited(["learned_on"]), edited(["learned_on"])])
        try await eventually { model.shown?.userTune.learnedOn == nil }
        #expect(model.failure(at: .attributes) == nil)
    }

    @Test func refusesAWriteToATuneDeletedMidFlight() async throws {
        let root = TemporaryRoot()
        let (store, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)
        try await Commands(store: store).deleteTune("t1", deleteRecordings: false)

        model.write { $0.key = "D" }

        try await eventually { model.failure(at: .attributes) != nil }
        #expect(model.failure(at: .attributes) == CommandError.tuneNotFoundMessage)
        #expect(sink.captures.isEmpty)
    }

    @Test func anAttributeWriteLeavesOtherPlacesFailuresAndTheyLeaveItsToo() async throws {
        let root = TemporaryRoot()
        let store = try await SampleCatalog.copiedStore(root: root.url)
        try await store.write { writer in
            try writer.db.execute(
                sql: "CREATE TRIGGER refuse BEFORE UPDATE ON list_items BEGIN SELECT RAISE(ABORT, 'refused'); END")
        }
        let model = TuneModel(store: store, tuneID: soldiersJoy.tune.id, analytics: sink.client)
        try await eventually { model.shown != nil }
        await model.removeFromList(itemID: "sample_item_session_0", listID: SampleCatalog.lists[0].id)
        let listsFailure = try #require(model.failure(at: .lists))

        model.write { $0.title = "" }
        try await eventually { model.failure(at: .attributes) != nil }
        #expect(model.failure(at: .lists) == listsFailure)
        model.write { $0.key = "G" }
        try await eventually { !sink.captures.isEmpty }
        #expect(model.failure(at: .attributes) == nil)
        #expect(model.failure(at: .lists) == listsFailure)

        model.write { $0.title = "" }
        try await eventually { model.failure(at: .attributes) != nil }
        await model.removeLink("sample_link_youtube")
        #expect(model.failure(at: .lists) == nil)
        #expect(model.failure(at: .attributes) == TuneFormModel.titleRequired)
    }

    @Test func landsOnTheTuneItWasOpenedFor() async throws {
        let root = TemporaryRoot()
        let (store, first) = try await attributeModel(
            [
                Tune(id: "t1", createdAt: noon, title: "Sally Ann", key: "A"),
                Tune(id: "t2", createdAt: noon, title: "Angeline", key: "A"),
            ], root: root)

        first.write { $0.key = "D" }
        first.write { $0.title = "" }
        // The detail column swaps to the next tune before either write lands.
        let next = TuneModel(store: store, tuneID: "t2", analytics: sink.client)

        try await eventually { first.failure(at: .attributes) != nil }
        #expect(try await storedTune(store, "t1").key == "D")
        #expect(try await storedTune(store, "t2").key == "A")
        try await eventually { next.shown != nil }
        #expect(next.shown?.tune.key == "A")
        #expect(next.failure == nil)
        #expect(sink.captures == [edited(["key"])])
    }

    @Test func aNotesWriteFailsUnderTheNotesAndLeavesTheAttributesAlone() async throws {
        let root = TemporaryRoot()
        let (_, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)

        model.write { $0.title = "" }
        try await eventually { model.failure(at: .attributes) != nil }
        model.writeNotes("Drive the B part")
        try await eventually { model.shown?.userTune.notes == "Drive the B part" }
        #expect(model.failure(at: .attributes) == TuneFormModel.titleRequired)
        #expect(model.failure(at: .notes) == nil)
    }

    @Test func aRefusedNotesWriteShowsAtTheNotes() async throws {
        let root = TemporaryRoot()
        let (store, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)
        try await Commands(store: store).deleteTune("t1", deleteRecordings: false)

        model.writeNotes("Drive the B part")

        try await eventually { model.failure(at: .notes) != nil }
        #expect(model.failure(at: .notes) == CommandError.tuneNotFoundMessage)
        #expect(model.failure(at: .attributes) == nil)
    }

    @Test func notesReportOncePerSession() async throws {
        let root = TemporaryRoot()
        let (_, model) = try await attributeModel([Tune(id: "t1", createdAt: noon, title: "Sally Ann")], root: root)

        model.noteEditing(began: true)
        model.write { $0.notes = "D" }
        model.write { $0.notes = "Dri" }
        model.write { $0.notes = "Drive the B part" }
        model.noteEditing(began: false)
        // Attribute writes land in order, so this one's report marks that everything before it is in.
        model.write { $0.key = "G" }

        try await eventually { sink.captures.last == edited(["key"]) }
        #expect(sink.captures == [edited(["notes"]), edited(["key"])])
        #expect(model.shown?.userTune.notes == "Drive the B part")

        // A write in the session that changes another field reports that field at once.
        model.noteEditing(began: true)
        model.write {
            $0.notes = "Drive the B part hard"
            $0.composer = "Trad"
        }
        try await eventually { sink.captures.count == 3 }
        #expect(sink.captures.last == edited(["composer"]))
        model.write { $0.notes = "Drive the B part" }
        model.noteEditing(began: false)
        model.write { $0.key = "D" }
        try await eventually { sink.captures.count == 4 }
        #expect(sink.captures.last == edited(["key"]))

        // A session that ends where it began reports nothing.
        model.noteEditing(began: true)
        model.write { $0.notes = "Drive the B part hard" }
        model.write { $0.notes = "Drive the B part" }
        model.noteEditing(began: false)
        model.write { $0.key = "A" }

        try await eventually { sink.captures.count == 5 }
        #expect(
            sink.captures == [
                edited(["notes"]), edited(["key"]), edited(["composer"]), edited(["key"]), edited(["key"]),
            ])
    }
}

struct PlayerItemTests {
    private let tuneID = "t1"

    private func recording(label: String?) -> Recording {
        Recording(id: "r1", createdAt: noon, tuneID: tuneID, source: "microphone", addedAt: noon, label: label)
    }

    @Test func namesAnUnlabeledRecordingForItsTuneEvenUnderTheTunesOwnHeading() {
        let row = recording(label: nil)
        let item = PlayerItem.recording(row, tuneTitle: "Soldier's Joy")
        #expect(
            item
                == PlayerItem(
                    kind: .recording, id: "r1", title: "Soldier's Joy", tuneTitle: "Soldier's Joy", recording: row))
    }

    @Test func prefersTheLabelThenFallsBackToTheDate() {
        #expect(
            PlayerItem.recording(recording(label: "Jam at Mike's"), tuneTitle: "Soldier's Joy").title == "Jam at Mike's"
        )
        let locale = Locale(identifier: "en_US")
        let untitled = PlayerItem.recording(recording(label: nil), tuneTitle: nil, locale: locale, timeZone: .gmt)
        // No recorded date, so the title falls back to the day it was added.
        #expect(untitled.title == "Recording, Sep 25, 2026")
    }
}

struct TunePageTests {
    private let entry = SampleCatalog.entries[0]

    private func detail(
        key: String? = "D", modes: [String] = ["major"], lyrics: String? = nil, links: [RecordingLink] = []
    ) -> TuneDetail {
        var tune = entry.tune
        tune.key = key
        tune.modes = modes
        tune.lyrics = lyrics
        return TuneDetail(tune: tune, userTune: entry.userTune, links: links)
    }

    private var link: RecordingLink {
        RecordingLink(id: "l1", createdAt: noon, tuneID: entry.tune.id, url: "https://youtu.be/x", provider: "youtube")
    }

    private func sections(
        _ detail: TuneDetail, scans: Int = 0, loaded: Bool = true, adding: Bool = false
    ) -> [TunePageSection] {
        TunePageColumn.sections(
            for: TunePageContent(detail: detail, scans: scans, scansLoaded: loaded, addingScans: adding))
    }

    private func bare(lyrics: String? = nil, composer: String? = nil) -> TuneDetail {
        let tune = Tune(createdAt: noon, title: "New", composer: composer, lyrics: lyrics)
        return TuneDetail(tune: tune, userTune: UserTune(createdAt: noon, tuneID: tune.id, status: "learning"))
    }

    @Test func addLyricsOpensTheFormOnLyricsAndEditAllOpensItPlain() {
        let bare = detail()
        #expect(
            TuneScreen.formTarget(bare, focus: .lyrics)
                == .edit(tuneID: bare.tune.id, userTuneID: bare.userTune.id, focus: .lyrics))
        #expect(
            TuneScreen.formTarget(bare, focus: nil) == .edit(tuneID: bare.tune.id, userTuneID: bare.userTune.id))
    }

    /// The page shows only the parts the tune has content for, in the page order. What it lacks
    /// shows as a dashed add button with no heading: Add Lyrics and Add Scan together, and Add to
    /// List. Details always shows, since a tune always has a status.
    @Test func showsOnlyThePartsWithContentAndAddButtonsForTheRest() {
        let full = TuneDetail(
            tune: Tune(createdAt: noon, title: "Full", composer: "Traditional", lyrics: "My old hen"),
            userTune: entry.userTune, links: [link],
            lists: [TuneMembership(list: TuneList(name: "Jam"), itemID: "i1")])
        #expect(
            sections(bare())
                == [.startCard, .addButtons([.lyrics, .scan]), .notes, .details, .addToList])
        #expect(sections(full, scans: 2) == [.recordings, .lyrics, .scans, .notes, .details, .lists])
        #expect(
            sections(bare(lyrics: "My old hen"))
                == [.startCard, .lyrics, .addButtons([.scan]), .notes, .details, .addToList])
        #expect(
            sections(bare(composer: "Traditional"), scans: 1)
                == [.startCard, .scans, .addButtons([.lyrics]), .notes, .details, .addToList])
        #expect(sections(bare(lyrics: " \n ")).contains(.addButtons([.lyrics, .scan])))
    }

    /// Add Scan waits until the scans have read and none is being added, so it never offers a
    /// scan the tune may already hold.
    @Test func addScanShowsOnlyOnceScansHaveReadAndNoneIsAdding() {
        #expect(sections(bare(), loaded: false).contains(.addButtons([.lyrics])))
        #expect(sections(bare(), adding: true).contains(.addButtons([.lyrics])))
    }

    @Test func theLyricsTileShowsTheLyricsLinesWithoutBlankOnes() {
        let worded = bare(
            lyrics: "\n  My old hen's a good old hen\n\tShe lays eggs for the railroad men \n\n\n\nSometimes one\n")
        #expect(
            TunePageColumn.lyricsPreview(worded)
                == ["My old hen's a good old hen", "She lays eggs for the railroad men", "Sometimes one"])
    }

    @Test func theNotesStayInEditingWhileFocusIsOnTheirDone() {
        #expect(TextFieldDoneFocus.isEditing(.field))
        #expect(TextFieldDoneFocus.isEditing(.done))
        #expect(TextFieldDoneFocus.isEditing(nil) == false)
    }

    @Test func moreSitsOnTheTitleRowOnTheMacAndAtRegularWidth() {
        #expect(TuneScreen.moreOnTitleRow(mac: true, compactWidth: false))
        #expect(TuneScreen.moreOnTitleRow(mac: false, compactWidth: false))
        #expect(TuneScreen.moreOnTitleRow(mac: false, compactWidth: true) == false)
    }

    /// The swipe list sizes to its rows, so it never collapses before they lay out: a row not
    /// measured yet counts at the estimate, and the gaps sit between rows only.
    @Test func theSwipeListTakesItsRowsHeightCountingUnmeasuredRowsAtTheEstimate() {
        #expect(SwipeRowsHeight.height([], gap: 10, estimate: 60) == 0)
        #expect(SwipeRowsHeight.height([nil], gap: 10, estimate: 60) == 60)
        #expect(SwipeRowsHeight.height([nil, nil], gap: 10, estimate: 60) == 130)
        #expect(SwipeRowsHeight.height([48, nil, 52], gap: 10, estimate: 60) == 180)
        #expect(SwipeRowsHeight.height([48, 72], gap: 10, estimate: 60) == 130)
    }

    @Test func theStartCardOffersOnlyWhatCanAct() {
        #expect(
            FirstRecordingCard.slots(record: true, pasteLink: true, find: true) == [.record, nil, .pasteLink, .find])
        #expect(
            FirstRecordingCard.slots(record: false, pasteLink: true, find: true) == [nil, nil, .pasteLink, .find])
        #expect(FirstRecordingCard.slots(record: false, pasteLink: false, find: false).allSatisfy { $0 == nil })
    }

    /// The first read of a tune's scans settles which parts show; the page shows them at once,
    /// and animates only the changes after it. Reduce Motion animates none.
    @Test(arguments: [
        (scansSettled: false, reduceMotion: false, animates: false),
        (scansSettled: true, reduceMotion: false, animates: true),
        (scansSettled: true, reduceMotion: true, animates: false),
    ])
    func thePageAnimatesOnlyChangesAfterItsFirstRead(scansSettled: Bool, reduceMotion: Bool, animates: Bool) {
        #expect(
            (TunePageColumn.sectionAnimation(scansSettled: scansSettled, reduceMotion: reduceMotion) != nil)
                == animates)
    }

    /// The column's width picks the wide layout, from the breakpoint up: an iPhone page in
    /// portrait stays narrow, and an iPad's detail page at regular width is wide.
    @Test(arguments: [
        (width: PageStyle.tunePageWideMinWidth - 1, wide: false),
        (width: PageStyle.tunePageWideMinWidth, wide: true),
        (width: PageStyle.tunePageWideMinWidth + 1, wide: true),
    ])
    func theColumnWidthPicksTheWideLayout(width: CGFloat, wide: Bool) {
        #expect(TunePageColumn.isWide(contentWidth: width) == wide)
    }

    @MainActor @Test func findSaysWhyOnlyAfterAPressTheConnectionRefused() {
        var find = FirstRecordingCard.FindPress()
        #expect(find.refusal(offline: true) == nil)
        find.press()
        #expect(find.refusal(offline: true) == FindRecordingsModel.searchNeedsConnection)
        find.connectionChanged()
        #expect(find.refusal(offline: false) == nil)
    }

    @MainActor @Test func aPressOnlineSaysNothingOnceTheConnectionGoes() {
        var find = FirstRecordingCard.FindPress()
        find.press()
        #expect(find.refusal(offline: false) == nil)
        find.connectionChanged()
        #expect(find.refusal(offline: true) == nil)
    }

    @Test func theKeyTileHoldsTheKeyAndANamedModeOrOffersToAddOne() {
        #expect(TuneHeader.keyTile(detail(key: "A", modes: ["dorian"])) == .key("A", mode: "dorian"))
        #expect(TuneHeader.keyTile(detail(key: "A", modes: ["other"])) == .key("A", mode: nil))
        #expect(TuneHeader.keyTile(detail(key: "A", modes: [])) == .key("A", mode: nil))
        #expect(TuneHeader.keyTile(detail(key: nil)) == .empty)
        #expect(TuneHeader.keyTile(detail(key: "  ")) == .empty)
        #expect(TuneHeader.keyTileLabel(.key("A", mode: "dorian")) == "Key, A dorian")
        #expect(TuneHeader.keyTileLabel(.key("A", mode: nil)) == "Key, A")
        #expect(TuneHeader.keyTileLabel(.empty) == "Add Key")
    }

    @Test func theKeyTileIsSmallerOnACompactWidth() {
        #expect(TuneHeader.keyTileSize(compact: true) < TuneHeader.keyTileSize(compact: false))
    }

    @Test func aRenameEndingAnyWayButEscapeSavesAndEscapeRestores() {
        #expect(TuneHeader.renameResult(.commit, draft: "Sally Ann ", stored: "Sally Gooden") == "Sally Ann")
        #expect(TuneHeader.renameResult(.cancel, draft: "Sally Ann", stored: "Sally Gooden") == nil)
        #expect(TuneHeader.renameResult(.commit, draft: " ", stored: "Sally Gooden") == nil)
    }

    @Test func aNotesSessionOpensOnFocusAndClosesOnceOnBlurOrLeaving() {
        var session = NotesField.Session()
        #expect(session.focus(true) == true)
        #expect(session.focus(true) == nil)
        #expect(session.focus(false) == false)
        // The field going after a blur closes nothing more.
        #expect(session.focus(false) == nil)
        #expect(session.focus(true) == true)
        #expect(session.focus(false) == false)
        #expect(session.focus(false) == nil)
    }

    @Test func aRenameSavesOnlyATrimmedChangedTitle() {
        #expect(TuneHeader.renamed("  Soldier's Joy II ", from: "Soldier's Joy") == "Soldier's Joy II")
        #expect(TuneHeader.renamed("Soldier's Joy", from: "Soldier's Joy") == nil)
        #expect(TuneHeader.renamed("   ", from: "Soldier's Joy") == nil)
        #expect(TuneHeader.renamed("", from: "Soldier's Joy") == nil)
    }

    @Test func moreLeadsWithEditAllDetailsAndLeavesOutWhatCannotAct() {
        #expect(
            TuneMoreMenu.entries(archived: false, canEditAll: true, canAddToList: true) == [
                .editAll, .addToList, .archive(archived: false), .delete,
            ])
        #expect(
            TuneMoreMenu.entries(archived: true, canEditAll: false, canAddToList: false) == [
                .archive(archived: true), .delete,
            ])
    }

    @MainActor @Test func pageWordsMatchTheWebClient() throws {
        try expectMatchesWeb(
            "web/src/features/tune/tuneMediaCopy.ts",
            [
                ("FIRST_RECORDING_TITLE", FirstRecordingCard.title), ("FIRST_RECORDING_HINT", FirstRecordingCard.hint),
                ("RECORD", FirstRecordingCard.record), ("SEARCH_ONLINE", FirstRecordingCard.searchOnline),
                ("LINK_COPIED", TunePageRowText.linkCopied), ("COPY_LINK", TunePageRowText.copyLink),
                ("REMOVE_LINK", TunePageRowText.removeLink), ("REMOVE", RowActionText.remove),
            ])
        try expectMatchesWeb(
            "web/src/features/tune/playSourceText.ts",
            [
                ("PLAY_FIRST", PlaySourceText.playFirst), ("PLAY_FIRST_IN_LISTS", PlaySourceText.playFirstInLists),
                ("PLAYS_FIRST", PlaySourceText.playsFirst),
            ])
        try expectMatchesWeb(
            "web/src/features/tune/tuneScreenCopy.ts",
            [
                ("WRITE_A_NOTE", NotesField.placeholder), ("EDIT_ALL_DETAILS", TuneScreen.editAllDetails),
                ("RECORDINGS_SECTION", TuneScreen.recordingsHeader), ("LYRICS_SECTION", TuneFieldLabels.lyrics),
                ("SCANS_SECTION", TuneScreen.scansHeader), ("NOTES_SECTION", TuneScreen.notesHeader),
                ("OPEN_LYRICS", TuneScreen.openLyrics), ("EDIT_LYRICS", LyricsReader.editLyrics),
                ("NOTES_SAVE_HINT", NotesField.savesAsYouType), ("ADD_SCAN", TuneScreen.addScan),
                ("ADD_LYRICS", TuneScreen.addLyrics),
                ("EDIT_TITLE", TuneHeader.rename), ("KEY_TILE_EMPTY", TuneHeader.addKey),
            ])
        try expectMatchesWeb("web/src/features/lists/listPickerCopy.ts", [("ADD_TO_LIST", TuneScreen.addToList)])
        try expectMatchesWeb("web/src/features/tune/tuneActionsCopy.ts", [("PRACTICE", TuneActionText.practice)])
    }

    /// The page says what is missing with a start card or a dashed add button, never an empty-state
    /// block.
    @Test(arguments: [
        "Tune/TunePage.swift", "Tune/TuneHeader.swift", "Tune/FirstRecordingCard.swift", "Tune/NotesField.swift",
    ])
    func noEmptyStateBlocks(path: String) throws {
        let text = SourceScan.withoutComments(try SourceScan.text(at: SourceScan.url(of: path)))
        #expect(text.contains("PageEmptyState") == false)
    }

    /// The header's key tile and rename write through the opened tune's own model, so a save that
    /// lands as the detail column swaps tunes lands on the tune it was made on.
    @Test func theHeaderWritesThroughItsOwnTunesModel() throws {
        let text = SourceScan.withoutComments(
            try SourceScan.text(at: SourceScan.url(of: "Tune/TuneHeader.swift")))
        #expect(text.contains("write: model.write"))
        #expect(text.contains("model.write {"))
    }
}

#if os(macOS)
    import SwiftUI

    @MainActor
    @Suite struct FirstRecordingCardLayoutTests {
        private func drawnCard(width: CGFloat) async throws -> [(text: String, frame: CGRect)] {
            let root = TemporaryRoot()
            let store = try root.open()
            let tuneID = try await Commands(store: store).createTune(
                TuneInput(title: "Soldier's Joy"), userTune: UserTuneInput(status: "known"), at: noon
            ).tuneID
            let tune = Tune(id: tuneID, createdAt: noon, title: "Soldier's Joy")
            let detail = TuneDetail(tune: tune, userTune: UserTune(createdAt: noon, tuneID: tuneID, status: "known"))
            var actions = TuneScreenActions()
            actions.record = { _ in }
            actions.addLink = { _ in }
            actions.findRecordings = { _, _ in }
            let card = FirstRecordingCard(model: TuneModel(store: store, tuneID: tuneID), detail: detail)
                .environment(\.tuneScreenActions, actions)
                .frame(maxHeight: .infinity, alignment: .top)
            return try await DrawnView(card, size: CGSize(width: width, height: 360)).placedText()
        }

        /// The rows the buttons sit on, top to bottom, each the labels on it from leading to
        /// trailing. Labels whose centers sit within half a label's height share a row.
        private func buttonRows(_ placed: [(text: String, frame: CGRect)]) -> [[String]] {
            let labels = [FirstRecordingCard.record, FirstRecordingCard.pasteLink, FirstRecordingCard.searchOnline]
            // Text recognition can read Record's dot as a mark before the word.
            let buttons = placed.compactMap { run in
                labels.first { run.text.hasSuffix($0) }.map { (text: $0, frame: run.frame) }
            }.sorted { $0.frame.midY < $1.frame.midY }
            var rows: [[(text: String, frame: CGRect)]] = []
            for button in buttons {
                if let last = rows.last?.last, abs(last.frame.midY - button.frame.midY) < last.frame.height / 2 {
                    rows[rows.count - 1].append(button)
                } else {
                    rows.append([button])
                }
            }
            return rows.map { $0.sorted { $0.frame.minX < $1.frame.minX }.map(\.text) }
        }

        /// At a normal width the card keeps its 2 by 2 grid, Record alone on the first row beside
        /// the place kept for Link Recording…
        @Test func aCardOfNormalWidthKeepsTheGridWithItsEmptyPlace() async throws {
            let rows = buttonRows(try await drawnCard(width: 420))

            #expect(
                rows == [
                    [FirstRecordingCard.record], [FirstRecordingCard.pasteLink, FirstRecordingCard.searchOnline],
                ])
        }

        /// Text does not scale on the Mac, so a narrow card stands in for a large text size: the
        /// buttons leave the grid for one column rather than cut a label short.
        @Test func aNarrowCardStacksTheButtonsWithEveryLabelWhole() async throws {
            let rows = buttonRows(try await drawnCard(width: 200))

            #expect(
                rows == [
                    [FirstRecordingCard.record], [FirstRecordingCard.pasteLink], [FirstRecordingCard.searchOnline],
                ])
        }
    }
#endif
