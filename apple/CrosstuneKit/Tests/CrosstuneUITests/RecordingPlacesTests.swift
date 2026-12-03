import CrosstuneCommands
import CrosstuneShare
import CrosstuneStore
@_spi(Testing) import CrosstuneTestSupport
import Foundation
import GRDB
import Testing

@testable import CrosstuneAudio
@testable import CrosstuneRecording
@testable import CrosstuneUI

/// On a plan that plays five recordings, the save that fills the last place says so once, whichever
/// way the recording was added.
@MainActor
@Suite struct RecordingPlacesTests {
    private let root = TemporaryRoot()
    private let sink = RecordingAnalyticsSink()
    private let diagnostics = RecordingDiagnosticsSink()
    private let input = ToneInput()

    enum Save: CaseIterable {
        case recording
        case upload
        case link
    }

    struct Account: Sendable {
        /// Nil for a free plan.
        var source: String?
        var held: Int
        var fills: Bool
    }

    private struct ReadFailed: Error {}

    private func store(source: String? = nil, held: Int) async throws -> CrosstuneStore {
        let store = try root.open()
        try await storeEntitlement(store, source: source)
        try await storeAcceptedRecordings(store, count: held)
        return store
    }

    private func places(_ store: CrosstuneStore) -> RecordingPlaces {
        RecordingPlaces(store: store, analytics: sink.client, diagnostics: diagnostics.client)
    }

    private var reports: Int { sink.captures.count { $0.name == "recording_limit_reached" } }

    private func recordingCount(_ store: CrosstuneStore) async throws -> Int {
        try await store.read { db in try Recording.liveCount(db) }
    }

    private func audioFile(_ name: String) throws -> URL {
        let folder = root.url.appending(path: "picked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try Data(repeating: 7, count: 1_000).write(to: url)
        return url
    }

    /// Records a half second, and returns the sheet's model once the save is reported.
    private func record(in store: CrosstuneStore, _ places: RecordingPlaces) async throws -> RecordSheetModel {
        let model = RecordSheetModel(
            recorder: Recorder(store: store, input: input, channels: { .mono }), tuneID: nil, analytics: sink.client,
            places: places)
        await model.begin()
        try input.play(seconds: 0.5)
        await model.stop()
        await model.placesReport?.value
        return model
    }

    /// Presses Add to recordings on one link `presses` times, deleting what it saved in between when asked.
    private func saveFromLink(
        in store: CrosstuneStore, _ places: RecordingPlaces, presses: Int = 1, deletesBetween: Bool = false
    ) async throws {
        let (tuneID, _) = try await Commands(store: store).createTune(
            TuneInput(title: "Kitchen Girl"), userTune: UserTuneInput(status: "known"))
        let linkID = try await Commands(store: store).addLink(
            tuneID: tuneID,
            link: LinkInput(
                url: "https://www.slippery-hill.com/recording/kitchen-girl", provider: "slippery_hill",
                providerRef: "kitchen-girl"))
        let model = TuneModel(store: store, tuneID: tuneID, analytics: sink.client)
        try await eventually { model.shown != nil }
        for press in 0..<presses {
            if deletesBetween, press > 0 {
                let saved = try await Commands(store: store).activeRecordingsForTune(tuneID)
                for recording in saved { try await Commands(store: store).deleteRecording(recording.id) }
                places.banner = nil
            }
            await model.addRecordingFromLink(linkID, places: places)
        }
    }

    private func make(_ save: Save, in store: CrosstuneStore, _ places: RecordingPlaces) async throws {
        switch save {
        case .recording: _ = try await record(in: store, places)
        case .upload:
            await RecordingsModel(store: store, analytics: sink.client, places: places)
                .importAudio(from: [try audioFile("Reel.m4a")])
        case .link: try await saveFromLink(in: store, places)
        }
    }

    @Test(
        arguments: Save.allCases,
        [
            Account(held: 3, fills: false), Account(held: 4, fills: true),
            Account(source: "comp", held: 4, fills: false),
        ])
    func onlyTheSaveThatFillsTheLastPlaceSaysSo(save: Save, account: Account) async throws {
        let store = try await store(source: account.source, held: account.held)
        let places = places(store)

        try await make(save, in: store, places)

        #expect(try await recordingCount(store) == account.held + 1)
        #expect((places.banner != nil) == account.fills)
        #expect(reports == (account.fills ? 1 : 0))
    }

    /// The save's own outcome stands, and the failed read is reported.
    @Test(arguments: Save.allCases) func aSaveStandsWhenThePlacesCannotBeRead(save: Save) async throws {
        let store = try await store(held: 4)
        let places = RecordingPlaces(
            store: store, analytics: sink.client, diagnostics: diagnostics.client,
            readPlaying: { _ in throw ReadFailed() })

        try await make(save, in: store, places)

        #expect(try await recordingCount(store) == 5)
        let saved = ["recording_saved", "audio_imported", "archive_recording_saved"]
        #expect(sink.captures.contains { saved.contains($0.name) })
        #expect(places.banner == nil)
        #expect(reports == 0)
        #expect(diagnostics.reports.allSatisfy { $0.area == .plan && $0.error is ReadFailed })
        #expect(!diagnostics.reports.isEmpty)
    }

    @Test func theBannersButtonOpensThePlanSheet() async throws {
        let store = try await store(held: 4)
        let plan = PlanModel(store: store)
        let premium = PremiumPresenter(plan: plan, analytics: sink.client)
        let places = places(store)
        places.premium = premium
        try await make(.upload, in: store, places)

        let seePremium = try #require(places.banner?.noticeAction)
        seePremium()

        #expect(premium.presentation?.reason == .recordings)
        #expect(premium.presentation?.entry == .recordingSaved)
    }

    struct Overlap: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let held: Int
        /// Each saved recording's server sequence, 0 until the server accepts it.
        let saved: [Int64]
        /// Whether another device's recording arrives between the save and the read.
        var syncs = false
        let events: Int
    }

    /// Only the save that holds the last place reports, in whichever order the reports run.
    @Test(
        arguments: [
            Overlap(testDescription: "two saves, the second in the last place", held: 3, saved: [0, 0], events: 1),
            Overlap(testDescription: "two saves, the first in the last place", held: 4, saved: [0, 0], events: 1),
            Overlap(
                testDescription: "a sync moves the save to the last place", held: 3, saved: [0], syncs: true, events: 1),
            Overlap(
                testDescription: "a sync takes the place after the save", held: 3, saved: [50], syncs: true, events: 0),
            Overlap(testDescription: "a sync takes the last place first", held: 4, saved: [0], syncs: true, events: 0),
        ], [false, true])
    func overlappingSavesReportTheLastPlaceOnce(overlap: Overlap, reversed: Bool) async throws {
        let store = try await store(held: overlap.held)
        let saved = overlap.saved.enumerated().map { index, serverSeq in
            row("saved-\(index)", secondsAfterNoon: 100 + index, serverSeq: serverSeq)
        }
        let synced = overlap.syncs ? [row("synced", secondsAfterNoon: 200, serverSeq: 99)] : []
        try await store.write { writer in for recording in saved + synced { try recording.insert(writer.db) } }
        let places = places(store)

        for id in reversed ? saved.map(\.id).reversed() : saved.map(\.id) { await places.saved([id]) }

        #expect(reports == overlap.events)
        #expect((places.banner != nil) == (overlap.events > 0))
    }

    private func row(_ id: String, secondsAfterNoon: Int, serverSeq: Int64) -> Recording {
        Recording(
            id: id, createdAt: Timestamp(noon.date.addingTimeInterval(Double(secondsAfterNoon))), serverSeq: serverSeq,
            tuneID: nil, source: "microphone", state: "ready")
    }

    enum LaterChange: CaseIterable {
        case none
        case anotherRecordingSynced
        case aRecordingDeleted
        case premiumBought
    }

    /// The banner can wait behind a sheet while the plan changes, and then says what is no longer true.
    @Test(arguments: LaterChange.allCases) func theBannerGoesOnceThePlanHasRoomOrNoLimit(_ change: LaterChange)
        async throws
    {
        let store = try await store(held: 4)
        let places = places(store)
        try await make(.upload, in: store, places)
        #expect(places.banner != nil)

        switch change {
        case .none: break
        case .anotherRecordingSynced:
            let synced = row("synced", secondsAfterNoon: 200, serverSeq: 99)
            try await store.write { writer in try synced.insert(writer.db) }
        case .aRecordingDeleted:
            try await store.write { writer in try deleted(acceptedRecordings(1)[0]).update(writer.db) }
        case .premiumBought: try await storeEntitlement(store, source: "comp")
        }
        await places.clearOutdatedBanner()

        #expect((places.banner != nil) == (change == .none || change == .anotherRecordingSynced))
    }

    /// The second press gives the recording the first one made, unless that one was deleted, when it
    /// fills the last place again.
    @Test(arguments: [false, true]) func aLinkSavedTwiceReportsOnceForEachRecordingItMakes(deletesBetween: Bool)
        async throws
    {
        let store = try await store(held: 4)
        let places = places(store)

        try await saveFromLink(in: store, places, presses: 2, deletesBetween: deletesBetween)

        #expect(try await recordingCount(store) == 5)
        #expect(reports == (deletesBetween ? 2 : 1))
        #expect(places.banner != nil)
    }

    @Test func aRecordingUnderWayIsSavedWhenAnotherDeviceFillsThePlan() async throws {
        let store = try await store(held: 4)
        let places = places(store)
        let model = RecordSheetModel(
            recorder: Recorder(store: store, input: input, channels: { .mono }), tuneID: nil, places: places)
        await model.begin()
        try input.play(seconds: 0.5)
        try await store.write { writer in try acceptedRecordings(5)[4].insert(writer.db) }
        try input.play(seconds: 0.5)
        #expect(model.phase == .recording)

        await model.stop()
        await model.placesReport?.value

        let saved = try #require(model.recorder.savedRecordingID)
        #expect(model.outcome == .saved(recordingID: saved))
        #expect(try await recordingCount(store) == 6)
        #expect(places.banner == nil)
    }

    /// The account holds two recordings, so three of the seven files fit.
    @Test func addsThePickedFilesThatFitInOrder() async throws {
        let store = try await store(held: 2)
        let places = places(store)
        let model = RecordingsModel(store: store, analytics: sink.client, places: places)
        let names = ["Reel", "Jig", "Air", "Hornpipe", "Polka", "Slide", "Waltz"]

        await model.importAudio(from: try names.map { try audioFile("\($0).m4a") })

        let labels = try await store.read { db in Set(try Recording.fetchAll(db).compactMap(\.label)) }
        #expect(labels == Set(names.prefix(3)))
        #expect(model.failure == PlanText.notAdded(4, 5))
        #expect(places.banner != nil)
        #expect(reports == 1)
    }

    @Test func aRefusedFileTakesNoPlaceAndIsNamedBesideTheOnesNotAdded() async throws {
        let store = try await store(held: 4)
        let model = RecordingsModel(store: store, places: places(store))

        await model.importAudio(from: [
            try audioFile("notes.txt"), try audioFile("Reel.m4a"), try audioFile("Jig.m4a"),
        ])

        #expect(try await recordingCount(store) == 5)
        let failure = try #require(model.failure)
        #expect(failure.contains(AudioFileCheck.refused("notes.txt", AudioFileCheck.notAudio)))
        #expect(failure.contains(PlanText.notAdded(1, 5)))
    }

    @Test(
        arguments: [
            (added: true, undo: false, sheet: false, turn: WindowBanner.Turn.added), (false, false, false, .lastPlace),
            (false, true, false, nil), (false, false, true, nil),
        ] as [(added: Bool, undo: Bool, sheet: Bool, turn: WindowBanner.Turn?)])
    func theLastPlaceBannerWaitsItsTurn(
        _ row: (added: Bool, undo: Bool, sheet: Bool, turn: WindowBanner.Turn?)
    ) {
        #expect(
            WindowBanner.turn(
                hasAdded: row.added, hasLastPlace: true, undoBannerShows: row.undo, sheetShows: row.sheet) == row.turn)
    }
}
