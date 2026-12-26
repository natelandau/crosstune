@preconcurrency import AVFoundation
import CrosstuneAudio
import CrosstuneCommands
import CrosstuneDesign
import CrosstuneRecording
import CrosstuneShare
import CrosstuneStore
import CrosstuneSync
import CrosstuneTestSupport
import CrosstuneVocabulary
import CrosstuneWidgetData
import Foundation
import GRDB
import Testing

@testable import CrosstuneUI

private func view(_ id: String, tune: String?, minutes: Int64) -> RecordingView {
    RecordingView(
        recording: Recording(
            id: id, tuneID: tune, source: "microphone", addedAt: later(minutes * 60_000), state: "ready"),
        file: nil, tuneID: tune, tuneTitle: tune.map { "Tune \($0)" })
}

private func putRecording(
    _ store: CrosstuneStore, _ id: String, tuneID: String? = nil, label: String? = nil, minutes: Int64 = 0,
    state: String = "ready", file: RecordingFile? = nil, origin: String = "own", sourceName: String? = nil,
    players: [String] = [], key: String? = nil
) async throws {
    var draft = Recording(
        id: id, tuneID: tuneID, source: "microphone", addedAt: later(minutes * 60_000), state: state)
    draft.label = label
    draft.origin = origin
    draft.sourceName = sourceName
    draft.key = key
    draft.setPlayerNames(players)
    let recording = draft
    try await store.write { writer in
        try writer.put(recording, at: noon)
        try file?.upsert(writer.db)
    }
}

private func putInstruments(_ store: CrosstuneStore, _ instruments: [String]) async throws {
    let settings = UserSettings(
        id: settingsID(clerkUserID: store.userID), createdAt: noon, instruments: instruments)
    try await store.write { writer in try writer.put(settings, at: noon) }
}

private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

private func putDated(_ store: CrosstuneStore, _ id: String, at: Timestamp, precision: String) async throws {
    let recording = Recording(
        id: id, tuneID: nil, source: "microphone", addedAt: noon, recordedAt: at, recordedPrecision: precision,
        state: "ready")
    try await store.write { writer in try writer.put(recording, at: noon) }
}

/// The filed recordings of an arrangement, in order, whether flat or under their tunes.
private func filedViews(_ arrangement: RecordingArrangement) -> [RecordingView] {
    switch arrangement.filed {
    case .flat(let views): views
    case .byTune(let tunes): tunes.flatMap(\.views)
    }
}

/// A server that answers nothing, so a download fetches no audio.
private struct RefusingSyncAPI: SyncAPI {
    func push(_ changes: [Change]) async throws -> [PushResult] { [] }
    func pull(since: Int64) async throws -> PullPage { PullPage(rows: [], nextSince: since, hasMore: false) }
    func events(since: Int64) async throws -> EventsPage { EventsPage(rows: [], nextSince: since, hasMore: false) }
    func refreshBilling() async throws {}
    func account() async throws -> AccountSummary {
        AccountSummary(storage: StorageUsage(usedBytes: 0, quotaBytes: 0, maxFileBytes: 0))
    }
    func searchRecordings(q: String, providers: [String], country: String) async throws -> SearchResponse {
        throw URLError(.badURL)
    }
    func requestUploadSlot(recordingID: String, bytes: Int64, contentType: String) async throws -> UploadSlot {
        throw URLError(.badURL)
    }
    func confirmUpload(recordingID: String, token: String) async throws { throw URLError(.badURL) }
    func downloadURL(recordingID: String) async throws -> DownloadURL { throw URLError(.badServerResponse) }
    func peaksURL(recordingID: String) async throws -> PeaksURL { throw URLError(.badServerResponse) }
    func retryRecording(recordingID: String) async throws { throw URLError(.badURL) }
    func scanUploadSlot(scanID: String, bytes: Int64) async throws -> SignedURL { throw URLError(.badURL) }
    func scanUploaded(scanID: String) async throws { throw URLError(.badURL) }
    func scanDownload(scanID: String) async throws -> SignedURL { throw URLError(.badURL) }
    func putObject(_ url: URL, file: URL, contentType: String) async throws { throw URLError(.badURL) }
    func getObject(_ url: URL, to destination: URL) async throws { throw URLError(.badURL) }
}

struct RecordingDeleteMessageTests {
    @Test func warnsThatARecordingNeverUploadedCannotComeBack() {
        let waiting = RecordingView(
            recording: Recording(id: "r", tuneID: nil, source: "microphone", addedAt: noon, state: "pending_upload"),
            file: RecordingFile(id: "r", localState: .captured), tuneID: nil, tuneTitle: nil)
        #expect(RecordingsModel.deleteMessage(waiting) == RecordingsModel.deleteUnsyncedNote)
        let uploaded = RecordingView(
            recording: waiting.recording, file: RecordingFile(id: "r", localState: .uploaded), tuneID: nil,
            tuneTitle: nil)
        #expect(RecordingsModel.deleteMessage(uploaded) == RecordingsModel.deleteSyncedNote)
        #expect(RecordingsModel.deleteMessage(view("r", tune: nil, minutes: 0)) == RecordingsModel.deleteSyncedNote)
    }
}

struct RecordingsFilterTests {
    private static func recording(
        _ id: String, source: String? = nil, players: [String] = [], key: String? = nil, violin: String? = nil,
        banjo: String? = nil
    ) -> Recording {
        var recording = Recording(id: id, tuneID: nil, source: "microphone", addedAt: noon)
        for (instrument, tuning) in [("violin", violin), ("five_string_banjo", banjo)] {
            if let tuning { recording.tunings[instrument] = .object(["tuning": .string(tuning)]) }
        }
        recording.sourceName = source
        recording.key = key
        recording.setPlayerNames(players)
        return recording
    }

    private static let recordings = [
        recording("slippery", source: "Slippery-Hill", players: ["Tommy Jarrell", "Fred Cockerham"], key: "A"),
        recording("lesson", source: "slippery-hill ", players: ["Bruce"], key: "D"),
        recording("jam", source: "Clifftop", players: ["tommy jarrell"]),
        recording("bare"),
    ]

    private static func view(_ recording: Recording, shownPlace: String? = nil) -> RecordingView {
        RecordingView(recording: recording, file: nil, tuneID: nil, tuneTitle: nil, shownPlace: shownPlace)
    }

    /// A recording with a place's name, a point, both, or neither.
    private static func placed(_ id: String, name: String? = nil, at point: Bool, shownPlace: String? = nil)
        -> RecordingView
    {
        var recording = recording(id)
        recording.placeName = name
        if point {
            recording.placeLat = 40.7265
            recording.placeLon = -73.9815
        }
        return view(recording, shownPlace: shownPlace)
    }

    private static let placedViews = [
        placed("saved", name: "The back room", at: true, shownPlace: "Jalopy Theatre"),
        placed("own", name: "jalopy theatre ", at: true),
        placed("named only", name: "Clifftop", at: false),
        placed("point only", at: true),
        placed("nowhere", at: false),
    ]

    private static func located(_ location: RecordingsFilterPick) -> RecordingsFilters {
        RecordingsFilters(source: .any, players: .any, key: .any, location: location)
    }

    @Test(arguments: [
        (RecordingsFilterPick.any, ["saved", "own", "named only", "point only", "nowhere"]),
        (.notSet, ["named only", "nowhere"]),
        (.is("Jalopy Theatre"), ["saved", "own"]),
        (.is("CLIFFTOP"), ["named only"]),
        (.is("The back room"), []),
    ])
    func keepsTheRecordingsALocationFilterLetsThrough(_ location: RecordingsFilterPick, _ expected: [String]) {
        #expect(Self.placedViews.filter(Self.located(location).matches).map(\.id) == expected)
    }

    @Test func offersEachShownLocationNameOnceAToZ() {
        let choices = RecordingFilterChoices(
            Self.placedViews + [Self.placed("again", name: "Jalopy Theatre", at: true)])
        #expect(choices[.location] == ["Clifftop", "Jalopy Theatre"])
    }

    private static func tuned(_ violin: RecordingsFilterPick) -> RecordingsFilters {
        RecordingsFilters(source: .any, players: .any, key: .any, tunings: ["violin": violin])
    }

    private static let tunedRecordings = [
        recording("cross", violin: "Cross A (AEAE)", banjo: "Sawmill (gDGCD)"),
        recording("lower", violin: "cross a (aeae) "),
        recording("standard", violin: "Standard (GDAE)"),
        recording("banjo", banjo: "Open G (gDGBD)"),
        recording("blank", violin: "  "),
    ]

    @Test(arguments: [
        (RecordingsFilterPick.any, ["cross", "lower", "standard", "banjo", "blank"]),
        (.is("CROSS A (AEAE)"), ["cross", "lower"]),
        (.notSet, ["banjo", "blank"]),
    ])
    func keepsTheRecordingsATuningFilterLetsThrough(_ violin: RecordingsFilterPick, _ expected: [String]) {
        #expect(Self.tunedRecordings.map { Self.view($0) }.filter(Self.tuned(violin).matches).map(\.id) == expected)
    }

    @Test func offersEachTuningOnceAToZForItsInstrument() {
        let choices = RecordingFilterChoices(
            (Self.tunedRecordings + [Self.recording("g", violin: "Cross A (AEAE)")]).map { Self.view($0) })
        #expect(choices[.tuning("violin")] == ["Cross A (AEAE)", "Standard (GDAE)"])
        #expect(choices[.tuning("five_string_banjo")] == ["Open G (gDGBD)", "Sawmill (gDGCD)"])
        #expect(choices[.tuning("mandolin")] == [])
    }

    @Test func filtersByEachPlayedInstrumentsTuningAfterKeyInInstrumentOrder() {
        #expect(
            RecordingsFilterField.visible(instruments: ["five_string_banjo", "violin", "theremin"])
                == [.source, .players, .key, .location, .tuning("violin"), .tuning("five_string_banjo")])
        #expect(RecordingsFilterField.visible(instruments: []) == [.source, .players, .key, .location])
    }

    @Test(arguments: [
        (RecordingsFilters.none, ["slippery", "lesson", "jam", "bare"]),
        (RecordingsFilters(source: .is("SLIPPERY-HILL"), players: .any, key: .any), ["slippery", "lesson"]),
        (RecordingsFilters(source: .notSet, players: .any, key: .any), ["bare"]),
        (RecordingsFilters(source: .any, players: .is("Tommy Jarrell"), key: .any), ["slippery", "jam"]),
        (RecordingsFilters(source: .any, players: .is("fred cockerham"), key: .any), ["slippery"]),
        (RecordingsFilters(source: .any, players: .notSet, key: .any), ["bare"]),
        (RecordingsFilters(source: .any, players: .any, key: .is("D")), ["lesson"]),
        (RecordingsFilters(source: .any, players: .any, key: .notSet), ["jam", "bare"]),
        (RecordingsFilters(source: .is("Slippery-Hill"), players: .any, key: .is("A")), ["slippery"]),
    ])
    func keepsTheRecordingsEverySetFilterLetsThrough(_ filters: RecordingsFilters, _ expected: [String]) {
        #expect(Self.recordings.map { Self.view($0) }.filter(filters.matches).map(\.id) == expected)
    }

    /// A key filter reads a flat or sharp in words; other fields read their value as it is.
    @Test func speaksAKeyValueInWords() {
        #expect(RecordingsFilterField.key.spoken("Bb") == "B flat")
        #expect(RecordingsFilterField.key.spoken("D") == "D")
        #expect(RecordingsFilterField.source.spoken("Bb") == "Bb")
    }

    @Test func offersEachValueOnceSourcesAndPlayersAToZKeysInKeyOrder() {
        let added = [
            Self.recording("g", players: ["\u{C1}sta"], key: "G"), Self.recording("bb", source: "  ", key: "Bb"),
        ]
        let choices = RecordingFilterChoices((Self.recordings + added).map { Self.view($0) })
        #expect(choices.sources == ["Clifftop", "Slippery-Hill"])
        #expect(choices.players == ["\u{C1}sta", "Bruce", "Fred Cockerham", "Tommy Jarrell"])
        #expect(choices.keys == ["A", "Bb", "D", "G"])
    }

    @Test func offersAnyTheValuesThenNotSetAndKeepsAPickedValueNoRecordingHolds() {
        let choices = RecordingFilterChoices(Self.recordings.map { Self.view($0) })
        let any = choices.options(for: .source, picked: .any)
        #expect(any.options == [.any, .is("Clifftop"), .is("Slippery-Hill"), .notSet])
        #expect(any.selected == .any)
        // A pick in another spelling selects the value the list offers.
        #expect(choices.options(for: .source, picked: .is("clifftop")).selected == .is("Clifftop"))
        let stale = choices.options(for: .source, picked: .is("Galax"))
        #expect(stale.options == [.any, .is("Clifftop"), .is("Slippery-Hill"), .is("Galax"), .notSet])
        #expect(stale.selected == .is("Galax"))
        #expect(RecordingFilterChoices.label(.any) == "Any")
        #expect(RecordingFilterChoices.label(.notSet) == "Not Set")
    }

    @Test func namesEachSetFilterOnItsCapsule() {
        let filters = RecordingsFilters(source: .notSet, players: .any, key: .is("D"))
        #expect(filters.tokens(played: []).map(\.label) == ["Source: Not Set", "Key: D"])
        #expect(filters.setCount == 2)
        #expect(Self.tuned(.is("Cross A (AEAE)")).setCount == 1)
    }

    @Test func namesATuningsInstrumentOnItsCapsuleAsTheTuneListDoes() {
        let field = RecordingsFilterField.tuning("tenor_banjo")
        #expect(field.capsuleLabel("Irish (GDAE)", played: ["tenor_banjo"]) == "Banjo: Irish (GDAE)")
    }

    @Test func speaksAKeysFlatOrSharpAndHoldsOnlyPeoplesWordsToFewerLines() {
        let filters = RecordingsFilters(source: .is("Slippery-Hill"), players: .is("Bruce"), key: .is("Bb"))
        #expect(filters.tokens(played: []).map(\.label) == ["Source: Slippery-Hill", "Players: Bruce", "Key: Bb"])
        #expect(
            filters.tokens(played: []).map(\.spokenLabel) == ["Source: Slippery-Hill", "Players: Bruce", "Key: B flat"])
        #expect(filters.tokens(played: []).map(\.author) == [.person, .person, .app])
        #expect(
            RecordingsFilters(source: .notSet, players: .notSet, key: .any).tokens(played: []).map(\.author) == [
                .app, .app,
            ])
        #expect(RecordingFilterChoices.spokenLabel(.is("F#"), field: .key) == "F sharp")
        #expect(RecordingFilterChoices.spokenLabel(.is("D"), field: .key) == "D")
        #expect(RecordingFilterChoices.spokenLabel(.is("Bb"), field: .players) == "Bb")
        #expect(RecordingFilterChoices.spokenLabel(.notSet, field: .key) == "Not Set")
    }

    @Test(arguments: [
        ("nothing stored", JSONValue.null, RecordingsFilters.none),
        ("a retired source choice", .string("slippery_hill"), .none),
        (
            "stored picks, with an unreadable one as Any",
            .object([
                "source": .object(["kind": .string("is"), "value": .string("Clifftop")]),
                "players": .object(["kind": .string("is")]),
                "key": .object(["kind": .string("not_set")]),
                "location": .object(["kind": .string("is"), "value": .string("Jalopy Theatre")]),
            ]),
            RecordingsFilters(source: .is("Clifftop"), players: .any, key: .notSet, location: .is("Jalopy Theatre"))
        ),
        (
            "tuning picks, with an unreadable one as Any",
            .object([
                "tuning:violin": .object(["kind": .string("is"), "value": .string("Cross A (AEAE)")]),
                "tuning:five_string_banjo": .string("Sawmill"),
            ]),
            RecordingsFilters(
                source: .any, players: .any, key: .any, tunings: ["violin": .is("Cross A (AEAE)")])
        ),
    ])
    @MainActor func readsStoredFilters(_ name: String, _ stored: JSONValue, _ expected: RecordingsFilters)
        async throws
    {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "mine")
        try await putInstruments(store, ["violin", "five_string_banjo"])
        try await store.setMeta(.recordingsFilters, to: stored)
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        #expect(model.filters == expected, "\(name)")
    }

    @Test func labelsTheFiltersControls() {
        #expect(FiltersButton.name(setCount: 1) == "Filters, 1 set")
        #expect(RemoveFilterCapsule.name("Slippery-Hill") == "Remove filter Slippery-Hill")
        #expect(RecordingRowActions.openOn("Slippery-Hill") == "Open on Slippery-Hill")
    }

    @Test func putsOwnRecordingsFirstOnATunesRows() {
        func rec(_ id: String, _ origin: String) -> TuneRecording {
            TuneRecording(
                recording: Recording(id: id, tuneID: "t", source: "microphone", origin: origin, addedAt: noon),
                file: nil)
        }
        let rows = TuneDetail.ownFirst([
            rec("a", "slippery_hill"), rec("b", "own"), rec("c", "slippery_hill"), rec("d", "own"),
        ])
        #expect(rows.map(\.id) == ["b", "d", "a", "c"])
    }
}

@MainActor
@Suite struct RecordingsModelTests {
    @Test func readsLiveRecordingsGroupedWithUnfinishedCapturesAndStorage() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (kept, _) = try await commands.createTune(
            TuneInput(title: "Kitchen Girl"), userTune: UserTuneInput(status: "known"))
        let (gone, _) = try await commands.createTune(
            TuneInput(title: "Gone Tune"), userTune: UserTuneInput(status: "known"))
        try await putRecording(store, "filed", tuneID: kept, minutes: 1)
        try await putRecording(store, "orphan", tuneID: gone, minutes: 2)
        try await putRecording(store, "loose", minutes: 3)
        try await putRecording(store, "deleted", minutes: 4)
        try await store.write { writer in
            // As a pull from another device leaves it: the tune gone, its recording still here.
            try writer.tombstone(Tune.self, id: gone, at: noon)
            try writer.tombstone(Recording.self, id: "deleted", at: noon)
            try RecordingFile(id: "stuck", localState: .capturing, fileName: "stuck.aac", recordedAt: noon)
                .insert(writer.db)
            try writer.setMeta(.storage, to: StorageUsage(usedBytes: 5, quotaBytes: 10, maxFileBytes: 4))
        }

        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        let arrangement = try #require(model.arrangement(.default))
        // A recording whose tune was deleted elsewhere reads as unfiled.
        #expect(arrangement.unfiled.map(\.id) == ["loose", "orphan"])
        #expect(arrangement.filed == .flat(filedViews(arrangement)))
        #expect(filedViews(arrangement).map(\.id) == ["filed"])
        #expect(filedViews(arrangement).first?.tuneTitle == "Kitchen Girl")
        #expect(model.hasNoRecordings == false)
        #expect(model.unfinished.map(\.id) == ["stuck"])
        // The header counts every live recording, whatever the source or search narrows it to.
        #expect(model.countLabel(arrangement, playing: .unknown) == RecordingsListText.recordings(3))
        // A free account's header counts against its limit until a search narrows the list.
        #expect(
            model.countLabel(arrangement, playing: .from(acceptedRecordings(3), limit: 5)) == PlanText.freeCount(3, 5))
        #expect(
            model.countLabel(arrangement, playing: .from(acceptedRecordings(7), limit: 5))
                == PlanText.overLimitCount(5, 7))
        model.query = "no recording is named this"
        let narrowed = try #require(model.arrangement(.default))
        #expect(
            model.countLabel(narrowed, playing: .from(acceptedRecordings(3), limit: 5))
                == RecordingsListText.countLabel(visible: 0, total: 3))
        #expect(model.storage(plan: .unknown)?.usedBytes == 5)
    }

    @Test func filtersTheListBySourceThenNotSetAndKeepsTheFilters() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let (tuneID, _) = try await Commands(store: store).createTune(
            TuneInput(title: "Kitchen Girl"), userTune: UserTuneInput(status: "known"))
        try await putRecording(store, "mine", minutes: 1)
        try await putRecording(
            store, "theirs", tuneID: tuneID, minutes: 2, origin: "slippery_hill", sourceName: "Slippery-Hill")
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default).map(filedViews)?.map(\.id) == ["theirs"] }
        #expect(model.arrangement(.default)?.unfiled.map(\.id) == ["mine"])
        #expect(model.filterChoices.sources == ["Slippery-Hill"])
        #expect(model.filters == .none)
        #expect(model.filterCount == 0)
        #expect(model.showsFilters)

        await model.setFilter(.source, to: .is("Slippery-Hill"))
        try await eventually { model.arrangement(.default)?.unfiled.isEmpty == true }
        #expect(model.arrangement(.default).map(filedViews)?.map(\.id) == ["theirs"])
        #expect(
            try await store.meta(.recordingsFilters, as: RecordingsFilters.self)
                == RecordingsFilters(source: .is("Slippery-Hill"), players: .any, key: .any))
        #expect(model.filterCount == 1)
        await model.setFilter(.source, to: .notSet)
        try await eventually { model.arrangement(.default).map(filedViews)?.isEmpty == true }
        #expect(model.arrangement(.default)?.unfiled.map(\.id) == ["mine"])
    }

    @Test func filtersByAnyPlayerAndByKey() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "duo", players: ["Tommy Jarrell", "Fred Cockerham"], key: "A")
        try await putRecording(store, "solo", minutes: 1, players: ["Fred Cockerham"], key: "D")
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default)?.unfiled.count == 2 }
        #expect(model.filterChoices.players == ["Fred Cockerham", "Tommy Jarrell"])
        #expect(model.filterChoices.keys == ["A", "D"])
        await model.setFilter(.players, to: .is("fred cockerham"))
        #expect(Set(model.arrangement(.default)?.unfiled.map(\.id) ?? []) == ["duo", "solo"])
        await model.setFilter(.key, to: .is("A"))
        #expect(model.arrangement(.default)?.unfiled.map(\.id) == ["duo"])
        #expect(model.filterCount == 2)
    }

    @Test func filtersByASavedLocationsName() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let place = try await Commands(store: store).createSavedPlace(
            name: "Jalopy Theatre", lat: 40.6855, lon: -74.0046, address: nil, applePlaceID: nil)
        try await store.write { writer in
            var recording = Recording(id: "linked", tuneID: nil, source: "microphone", addedAt: noon)
            recording.placeID = place.id
            recording.placeName = "Old name"
            try writer.put(recording, at: noon)
        }
        try await putRecording(store, "elsewhere", minutes: 1)
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default)?.unfiled.count == 2 }
        #expect(model.filterChoices[.location] == ["Jalopy Theatre"])
        await model.setFilter(.location, to: .is("Jalopy Theatre"))
        #expect(model.arrangement(.default)?.unfiled.map(\.id) == ["linked"])
    }

    @Test func resetReturnsEveryFilterToAny() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "theirs", sourceName: "Slippery-Hill", key: "D")
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        await model.setFilter(.source, to: .is("Slippery-Hill"))
        await model.setFilter(.key, to: .notSet)
        await model.resetFilters()
        #expect(model.filters == .none)
        #expect(model.filterCount == 0)
        #expect(try await store.meta(.recordingsFilters, as: RecordingsFilters.self) == RecordingsFilters.none)
    }

    @Test func keepsAPickedValueNoRecordingHoldsAndSaysNothingMatches() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "mine")
        try await store.setMeta(
            .recordingsFilters, to: RecordingsFilters(source: .is("Clifftop"), players: .any, key: .any))
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        #expect(model.filterCount == 1)
        #expect(model.filterChoices.options(for: .source, picked: model.filters.source).selected == .is("Clifftop"))
        let arrangement = model.arrangement(.default)
        #expect(arrangement?.isEmpty == true)
        #expect(model.showsNothingMatches(arrangement))
    }

    @Test func showsFiltersOnceARecordingExists() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        #expect(model.showsFilters == false)
        try await putRecording(store, "mine")
        try await eventually { model.showsFilters }
    }

    @Test func hidesFiltersUntilLoadedAndWithNoRecordings() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = RecordingsModel(store: store)
        #expect(model.showsFilters == false)
        try await eventually { model.arrangement(.default) != nil }
        #expect(model.showsFilters == false)
        #expect(model.showsNothingMatches(model.arrangement(.default)) == false)
    }

    @Test func saysNothingMatchesWhenASearchNarrowsToNothing() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "mine", label: "Waltz")
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        #expect(model.showsNothingMatches(model.arrangement(.default)) == false)
        model.query = "reel"
        #expect(model.showsNothingMatches(model.arrangement(.default)))
    }

    @Test func saysNothingMatchesWhenOnlyCapturesAreLeftOut() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.write { writer in
            try RecordingFile(id: "stuck", localState: .capturing, fileName: "stuck.aac", recordedAt: noon)
                .insert(writer.db)
        }
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        #expect(model.hasNoRecordings)
        #expect(model.showsNothingMatches(model.arrangement(.default)) == false)
        model.query = "waltz"
        #expect(model.showsNothingMatches(model.arrangement(.default)))
        model.query = ""
        await model.setFilter(.source, to: .is("Slippery-Hill"))
        #expect(model.showsNothingMatches(model.arrangement(.default)))
    }

    @Test func hidesNotSavedWhileAQueryIsSet() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "theirs", sourceName: "Slippery-Hill")
        try await store.write { writer in
            try RecordingFile(id: "stuck", localState: .capturing, fileName: "stuck.aac", recordedAt: noon)
                .insert(writer.db)
        }
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        // Captures match no search.
        #expect(model.showsUnfinished)
        model.query = "  "
        #expect(model.showsUnfinished)
        model.query = "waltz"
        #expect(model.showsUnfinished == false)
    }

    /// A capture holds no source, no players, and no key: Any and Not Set keep it, a value hides it.
    @Test(arguments: [
        (RecordingsFilters.none, true),
        (RecordingsFilters(source: .notSet, players: .any, key: .any), true),
        (RecordingsFilters(source: .any, players: .notSet, key: .notSet), true),
        (RecordingsFilters(source: .is("Slippery-Hill"), players: .any, key: .any), false),
        (RecordingsFilters(source: .any, players: .any, key: .is("D")), false),
        (RecordingsFilters(source: .any, players: .any, key: .any, location: .notSet), true),
        (RecordingsFilters(source: .any, players: .any, key: .any, location: .is("Jalopy Theatre")), false),
    ])
    func showsNotSavedOnlyUnderAnyOrNotSet(_ filters: RecordingsFilters, _ shows: Bool) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "theirs", sourceName: "Slippery-Hill")
        try await store.write { writer in
            try RecordingFile(id: "stuck", localState: .capturing, fileName: "stuck.aac", recordedAt: noon)
                .insert(writer.db)
        }
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        for field in RecordingsFilterField.visible(instruments: []) {
            await model.setFilter(field, to: filters[field])
        }
        #expect(model.showsUnfinished == shows)
    }

    /// A banjo filter saved before the musician stopped playing banjo hides nothing.
    @Test func forgetsATuningFilterForAnInstrumentNoLongerPlayed() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "mine")
        try await putInstruments(store, ["violin"])
        try await store.write { writer in
            try RecordingFile(id: "stuck", localState: .capturing, fileName: "stuck.aac", recordedAt: noon)
                .insert(writer.db)
        }
        try await store.setMeta(
            .recordingsFilters,
            to: RecordingsFilters(
                source: .any, players: .any, key: .any, tunings: ["five_string_banjo": .is("Sawmill (gDGCD)")]))
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        #expect(model.filterFields == [.source, .players, .key, .location, .tuning("violin")])
        #expect(model.filters == .none)
        #expect(model.filterCount == 0)
        #expect(model.filters.tokens(played: []).isEmpty)
        #expect(model.arrangement(.default)?.count == 1)
        #expect(model.showsUnfinished)
        // A later write drops it, so playing the banjo again does not bring it back.
        await model.setFilter(.tuning("violin"), to: .notSet)
        #expect(
            try await store.meta(.recordingsFilters, as: RecordingsFilters.self)
                == RecordingsFilters(source: .any, players: .any, key: .any, tunings: ["violin": .notSet]))
    }

    @Test func opensOnlyWebPagesOfAnImport() {
        func page(_ url: String?) -> URL? {
            RecordingRowActions.originPage(
                Recording(tuneID: nil, source: "import", origin: "slippery_hill", originURL: url, addedAt: noon))
        }
        #expect(page("http://example.com/a")?.absoluteString == "http://example.com/a")
        #expect(page("https://example.com/a") != nil)
        #expect(page("HTTPS://example.com/a") != nil)
        #expect(page("javascript:alert(1)") == nil)
        #expect(page(Vocabulary.tombstoneURL) == nil)
        #expect(page("file:///etc/passwd") == nil)
        #expect(page("not a url") == nil)
        #expect(page(nil) == nil)
    }

    @Test func readsAnUnreadableFilterAsAny() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "mine")
        try await store.setMeta(.recordingsFilters, to: 5)
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        #expect(model.filters == .none)
    }

    @Test func measuresStorageAgainstAKnownPlansQuota() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.setMeta(.storage, to: StorageUsage(usedBytes: 5, quotaBytes: 1_000, maxFileBytes: 4))
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        let premium = Plan(kind: .premium, quotaBytes: 50)
        #expect(model.storage(plan: premium) == StorageUsage(usedBytes: 5, quotaBytes: 50, maxFileBytes: 4))
        #expect(model.storage(plan: .unknown)?.quotaBytes == 1_000)
        #expect(model.storage(plan: Plan(kind: .free, quotaBytes: 100))?.quotaBytes == 100)
    }

    /// A free account's report from an older server holds no quota, and its plan's still shows.
    @Test func hidesStorageUntilSomethingSaysWhatTheQuotaIs() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.setMeta(.storage, to: StorageUsage(usedBytes: 0, quotaBytes: 0, maxFileBytes: 0))
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }
        #expect(model.storage(plan: .unknown) == nil)
        #expect(model.storage(plan: Plan(kind: .free, quotaBytes: 100))?.quotaBytes == 100)
        #expect(model.hasNoRecordings)
    }

    @Test func discardsAnUnfinishedCaptureAndItsAudio() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let audio = store.audioFolder.appending(path: "stuck.aac")
        try Data(repeating: 1, count: 16).write(to: audio)
        try await store.write { writer in
            try RecordingFile(id: "stuck", localState: .capturing, fileName: "stuck.aac", recordedAt: noon)
                .insert(writer.db)
        }
        let model = RecordingsModel(store: store)
        try await eventually { !model.unfinished.isEmpty }

        await model.discard(try #require(model.unfinished.first))
        #expect(model.failure == nil)
        try await eventually { model.unfinished.isEmpty }
        #expect(FileManager.default.fileExists(atPath: audio.path(percentEncoded: false)) == false)
    }

    @Test func deletesARecording() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let (tuneID, _) = try await Commands(store: store).createTune(
            TuneInput(title: "Kitchen Girl"), userTune: UserTuneInput(status: "known"))
        try await putRecording(store, "filed", tuneID: tuneID)
        try await putRecording(store, "loose", minutes: 1)
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default).map(filedViews)?.count == 1 }

        await model.delete("loose")
        try await eventually { model.arrangement(.default)?.unfiled.isEmpty == true }
        #expect(model.arrangement(.default).map(filedViews)?.count == 1)
        #expect(model.failure == nil)
    }

    @Test func searchingATunesTitleLeavesOnlyThatTunesRecordings() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        let (joy, _) = try await commands.createTune(
            TuneInput(title: "Soldier's Joy"), userTune: UserTuneInput(status: "known"))
        let (girl, _) = try await commands.createTune(
            TuneInput(title: "Kitchen Girl"), userTune: UserTuneInput(status: "known"))
        try await putRecording(store, "joy_old", tuneID: joy, minutes: 1)
        try await putRecording(store, "girl", tuneID: girl, minutes: 2)
        try await putRecording(store, "joy_new", tuneID: joy, minutes: 3)
        try await putRecording(store, "loose", minutes: 4)
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default) != nil }

        model.query = "soldier's joy"
        let arrangement = try #require(model.arrangement(.default))
        #expect(arrangement.unfiled.isEmpty)
        #expect(filedViews(arrangement).map(\.id) == ["joy_new", "joy_old"])
    }

    @Test func keepsTheQueryAcrossStoreWrites() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "jig", label: "Jig recording", minutes: 1)
        try await putRecording(store, "reel", label: "Reel recording", minutes: 2)
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default)?.unfiled.count == 2 }

        model.query = "jig"
        try await putRecording(store, "jig2", label: "Second jig", minutes: 3)
        try await eventually { model.arrangement(.default)?.unfiled.map(\.id) == ["jig2", "jig"] }
        #expect(model.query == "jig")
    }

    @Test func arrangesAgainWhenTheRecordingsSourceQueryOrOrderChange() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "b", label: "  Br\u{E9}e jig ", minutes: 1)
        try await putRecording(store, "a", label: "Air", minutes: 2)
        try await putRecording(store, "c", label: "Cove reel", minutes: 3, sourceName: "Slippery-Hill")
        let model = RecordingsModel(store: store)
        try await eventually { model.arrangement(.default)?.unfiled.count == 3 }
        let title = RecordingSortChoice(sort: .title, descending: false)

        #expect(model.arrangement(.default)?.unfiled.map(\.id) == ["c", "a", "b"])
        #expect(model.arrangement(title)?.unfiled.map(\.id) == ["a", "b", "c"])
        #expect(model.arrangement(.default)?.unfiled.map(\.id) == ["c", "a", "b"])

        model.query = " BREE "
        #expect(model.arrangement(title)?.unfiled.map(\.id) == ["b"])
        model.query = "\u{300}"
        #expect(model.arrangement(title)?.unfiled.map(\.id) == ["a", "b", "c"])
        model.query = ""

        await model.setFilter(.source, to: .is("Slippery-Hill"))
        #expect(model.arrangement(title)?.unfiled.map(\.id) == ["c"])
        await model.resetFilters()
        #expect(model.arrangement(title)?.unfiled.map(\.id) == ["a", "b", "c"])

        try await putRecording(store, "d", label: "Ash grove", minutes: 4)
        try await eventually { model.arrangement(title)?.unfiled.map(\.id) == ["a", "d", "b", "c"] }
    }

    @Test func reportsAWriteThatFails() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = RecordingsModel(store: store)
        _ = await model.run { try await $0.updateRecording("missing", tuneID: .value(nil)) }
        #expect(model.failure == CommandError.recordingNotFoundMessage)
    }

    @Test func clearsAFailureOnRequest() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = RecordingsModel(store: store)
        _ = await model.run { try await $0.updateRecording("missing", tuneID: .value(nil)) }
        #expect(model.failure != nil)
        model.clearFailure()
        #expect(model.failure == nil)
    }
}

@MainActor
struct RecordingsScreenPartsTests {
    #if os(macOS)
        @Test func recordingsColumnUsesTheColumnList() throws {
            let file = SourceScan.url(of: "Recordings/RecordingsScreen.swift")
            let mac = SourceScan.macOSRegions(of: SourceScan.withoutComments(try SourceScan.text(at: file)))
            #expect(mac.contains(".macColumnList()"))
            #expect(mac.contains(".listStyle(.plain)") == false)
        }
    #endif

    @Test func aTuneLineIsAControlOfItsOwnBesideTheRow() {
        let row = MediaRow(
            glyph: .play, title: "Recording 1", secondLine: .text("1:02"), actionLabel: "Play", action: {},
            tuneLine: MediaRow.TuneLine(title: "Soldier's Joy", action: {}))
        #expect(row.controlNames == ["Play Recording 1, 1:02", "Open Soldier's Joy"])

        let unfiled = MediaRow(
            glyph: .play, title: "Recording 1", secondLine: .text("1:02"), actionLabel: "Play", action: {})
        #expect(unfiled.controlNames == ["Play Recording 1, 1:02"])
    }

    @Test func aStuckRowShowsRetryInPlaceOfItsGlyph() {
        let stuck = MediaRow(
            glyph: .attention, title: "Recording 1", secondLine: .text("1:02"),
            retry: MediaRow.Retry(name: "Retry Recording 1", action: {}))
        #expect(stuck.controlNames == ["Recording 1, 1:02", "Retry Recording 1"])
        let plain = MediaRow(
            glyph: .play, title: "Recording 1", secondLine: .text("1:02"), actionLabel: "Play", action: {})
        #expect(plain.controlNames == ["Play Recording 1, 1:02"])
    }

    @Test func mediaGlyphsAreCircles() {
        #expect(MediaGlyph.play.systemName == RowGlyph.play)
        #expect(MediaGlyph.stop.systemName == RowGlyph.stop)
        #expect(MediaGlyph.download.systemName == RowGlyph.download)
    }

    @Test func drawsItsInnerControlsInReadingOrderWithRetryAtTheTrailingEdge() {
        let row = MediaRow(
            glyph: .play, title: "Recording 1", secondLine: .text("1:02"), actionLabel: "Play", action: {},
            tuneLine: MediaRow.TuneLine(title: "Soldier's Joy", action: {}),
            retry: MediaRow.Retry(name: "Retry Recording 1", action: {}))
        #expect(row.innerControls.map(\.name) == ["Open Soldier's Joy", "Retry Recording 1"])
        #expect(row.controlNames == ["Play Recording 1, 1:02", "Open Soldier's Joy", "Retry Recording 1"])
    }

    @Test func anImportsSourceLineComesBeforeTheTuneLine() throws {
        let page = try #require(URL(string: "https://www.slippery-hill.com/content/bear-creek-sally-goodin"))
        let row = MediaRow(
            glyph: .play, title: "Recording 1", secondLine: .text("1:02"), actionLabel: "Play", action: {},
            sourceLine: MediaRow.SourceLine(title: "Slippery-Hill", url: page),
            tuneLine: MediaRow.TuneLine(title: "Soldier's Joy", action: {}),
            retry: MediaRow.Retry(name: "Retry Recording 1", action: {}))
        #expect(
            row.controlNames == [
                "Play Recording 1, 1:02", "Open on Slippery-Hill", "Open Soldier's Joy", "Retry Recording 1",
            ])
        #expect(row.stacksLineControls, "two padded line targets would overlap")
        let sourceOnly = MediaRow(
            glyph: .play, title: "Recording 1", secondLine: .text("1:02"), actionLabel: "Play", action: {},
            sourceLine: MediaRow.SourceLine(title: "Slippery-Hill", url: page),
            retry: MediaRow.Retry(name: "Retry Recording 1", action: {}))
        #expect(sourceOnly.stacksLineControls == false, "one line reaches into the row's space without growing it")
        let tuneOnly = MediaRow(
            glyph: .play, title: "Recording 1", secondLine: .text("1:02"), actionLabel: "Play", action: {},
            tuneLine: MediaRow.TuneLine(title: "Soldier's Joy", action: {}))
        #expect(tuneOnly.stacksLineControls == false)
        #expect(
            MediaRow.SourceLine(title: "Slippery-Hill", url: page).name == RecordingRowActions.openOn("Slippery-Hill"))
    }
}

@MainActor
@Suite struct RecordingFieldWriteTests {
    @Test func savesATrimmedNameAndClearsItWhenLeftBlank() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "r1")
        let fields = RecordingAttributeModel(store: store, recordingID: "r1", analytics: .noop)
        await fields.rename("  Recording 2  ")
        let label = try await store.read { db in try Recording.fetchOne(db, key: "r1")?.label }
        #expect(label == "Recording 2")

        await fields.rename("   ")
        let cleared = try await store.read { db in try Recording.fetchOne(db, key: "r1") }
        #expect(cleared?.label == nil)
    }

    @Test func savesNotesPlayersAndAPlaceAndClearsBlankText() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "r1")
        let fields = RecordingAttributeModel(store: store, recordingID: "r1", analytics: .noop)
        await fields.setNotes("  Played it fast.  ")
        await fields.setPlayerNames(["Tommy Jarrell"])
        let stored = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        let edit = RecordingLocationEdit(store: store, recording: stored)
        let spot = RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.661_234_5, lon: -80.923_456_7))
        edit.setPlace(spot, method: .search)
        #expect(edit.isEdited)
        #expect(await edit.save())
        let saved = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(saved.notes == "Played it fast.")
        #expect(saved.playerNames == ["Tommy Jarrell"])
        #expect(saved.place == spot)
        #expect(saved.placeAccuracyM == nil)

        await fields.setNotes("   ")
        await fields.setPlayerNames([])
        let clear = RecordingLocationEdit(store: store, recording: saved)
        #expect(clear.place == spot)
        clear.clearPlace()
        #expect(await clear.save())
        let cleared = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(cleared.notes == nil)
        #expect(cleared.playerNames.isEmpty)
        #expect(cleared.placeName == nil)
        #expect(cleared.placeLat == nil)
        #expect(cleared.placeLon == nil)
    }

    /// The location editor writes the location alone, so a rename, notes, or players that sync in
    /// while it is open survive its save.
    @Test func aLocationSaveKeepsAFieldThatSyncedInMeanwhile() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let opened = Recording(
            id: "r1", tuneID: nil, source: "microphone", addedAt: noon, label: "Recording 1", state: "ready",
            notes: "Old notes", players: "Tommy Jarrell")
        try await store.write { writer in try writer.put(opened, at: noon) }
        let edit = RecordingLocationEdit(store: store, recording: opened)
        try await store.write { writer in
            try writer.updateRecording(
                "r1", label: .value("Synced name"), notes: .value("Synced notes"),
                playerNames: .value(["Fred Cockerham"]))
        }
        let galax = RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.66, lon: -80.92))
        edit.setPlace(galax, method: .search)
        #expect(await edit.save())
        let saved = try await store.read { db in try Recording.fetchOne(db, key: "r1") }
        #expect(saved?.label == "Synced name")
        #expect(saved?.notes == "Synced notes")
        #expect(saved?.playerNames == ["Fred Cockerham"])
        #expect(saved?.placeName == "Galax, VA")
    }

    @Test func keepsACapturedPlacesAccuracyWhenThePlaceIsLeftAlone() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let captured = Recording(
            id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready", placeName: "Galax, VA",
            placeLat: 36.66, placeLon: -80.92, placeAccuracyM: 12)
        try await store.write { writer in try writer.put(captured, at: noon) }
        let edit = RecordingLocationEdit(store: store, recording: captured)
        #expect(edit.isEdited == false)
        #expect(await edit.save())
        let saved = try await store.read { db in try Recording.fetchOne(db, key: "r1") }
        #expect(saved?.placeAccuracyM == 12)
    }

    @Test func clearsCoordinatesThatHaveNoName() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let captured = Recording(
            id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready", placeLat: 36.66,
            placeLon: -80.92, placeAccuracyM: 12)
        try await store.write { writer in try writer.put(captured, at: noon) }
        let edit = RecordingLocationEdit(store: store, recording: captured)
        #expect(edit.place == nil)
        #expect(edit.canClearPlace)
        #expect(edit.isEdited == false)
        edit.clearPlace()
        #expect(edit.canClearPlace == false)
        #expect(edit.isEdited)
        #expect(await edit.save())
        let saved = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(saved.placeLat == nil)
        #expect(saved.placeLon == nil)
        #expect(saved.placeAccuracyM == nil)
    }

    @Test func offersClearOnlyForAPlaceNamedOrNot() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let bare = Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready")
        #expect(RecordingLocationEdit(store: store, recording: bare).canClearPlace == false)
        let named = Recording(
            id: "r2", tuneID: nil, source: "microphone", addedAt: noon, state: "ready", placeName: "Galax, VA",
            placeLat: 36.66, placeLon: -80.92)
        #expect(RecordingLocationEdit(store: store, recording: named).canClearPlace)
    }

    @Test func loadsPlaceSuggestionsFromEveryRecordingItsOwnIncluded() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let other = Recording(
            id: "r2", tuneID: nil, source: "microphone", addedAt: noon, state: "ready", players: "Tommy Jarrell",
            placeName: "Galax, VA", placeLat: 36.66, placeLon: -80.92)
        let own = Recording(
            id: "r1", tuneID: nil, source: "microphone", addedAt: later(60_000), state: "ready",
            placeName: "Mount Airy, NC", placeLat: 36.5, placeLon: -80.6)
        try await store.write { writer in
            try writer.put(other, at: noon)
            try writer.put(own, at: noon)
        }
        let stored = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        let edit = RecordingLocationEdit(store: store, recording: stored)
        await edit.load()
        #expect(edit.recentPlaces.map(\.name) == ["Mount Airy, NC", "Galax, VA"])
    }

    @Test func showsANameThatArrivesForUnnamedCoordinatesWithoutCountingAsAnEdit() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let recording = Recording(
            id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready", placeLat: 36.66,
            placeLon: -80.92, placeAccuracyM: 14)
        try await store.write { writer in try writer.put(recording, at: noon) }
        let edit = RecordingLocationEdit(store: store, recording: recording)
        await edit.load()
        #expect(edit.place == nil)

        var named = recording
        named.placeName = "Galax, VA"
        let synced = named
        try await store.write { writer in try writer.put(synced, at: later(1_000)) }

        try await eventually { edit.place?.name == "Galax, VA" }
        #expect(edit.isEdited == false)
        #expect(edit.canClearPlace)
        #expect(await edit.save())
        let saved = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        #expect(saved.placeName == "Galax, VA")
        #expect(saved.placeAccuracyM == 14)
    }

    @Test func thePlaceSearchShowsANameThatArrivesWhileItIsOpen() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let recording = Recording(
            id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready", placeLat: 36.66,
            placeLon: -80.92, placeAccuracyM: 14)
        try await store.write { writer in try writer.put(recording, at: noon) }
        let edit = RecordingLocationEdit(store: store, recording: recording)
        let galax = RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.66, lon: -80.92))
        let search = LocationEditorModel(edit: edit, search: { FakePlaceSearch(near: $0) })
        #expect(search.edit.place == nil)
        #expect(search.isCurrent(galax) == false)

        var named = recording
        named.placeName = "Galax, VA"
        let synced = named
        try await store.write { writer in try writer.put(synced, at: later(1_000)) }

        try await eventually { search.edit.place?.name == "Galax, VA" }
        #expect(search.isCurrent(galax))
    }

    @Test func aNameThatArrivesAfterAPickOrAClearChangesNothing() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let recording = Recording(
            id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready", placeLat: 36.66,
            placeLon: -80.92, placeAccuracyM: 14)
        try await store.write { writer in try writer.put(recording, at: noon) }
        let picked = RecordingLocationEdit(store: store, recording: recording)
        let cleared = RecordingLocationEdit(store: store, recording: recording)
        await picked.load()
        await cleared.load()
        let spot = RecordingPlace(name: "Ennis, Ireland", coordinate: Coordinate(lat: 52.84, lon: -8.98))
        picked.setPlace(spot, method: .search)
        cleared.clearPlace()

        var named = recording
        named.placeName = "Galax, VA"
        let synced = named
        try await store.write { writer in try writer.put(synced, at: later(1_000)) }
        let watcher = RecordingLocationEdit(store: store, recording: recording)
        try await eventually { watcher.place?.name == "Galax, VA" }

        #expect(picked.place == spot)
        #expect(cleared.place == nil)
        #expect(cleared.canClearPlace == false)
        #expect(cleared.isEdited)
    }

    @Test func takesAPickAndAClearFromThePlaceSearch() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "r1")
        let stored = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        let edit = RecordingLocationEdit(store: store, recording: stored)
        let spot = RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.66, lon: -80.92))
        let search = LocationEditorModel(edit: edit, search: { FakePlaceSearch(near: $0) })
        #expect(search.pickRecent(spot))
        #expect(edit.place == spot)
        #expect(edit.locationMethod == .suggestion)
        #expect(edit.isEdited)
        #expect(search.clear())
        #expect(edit.place == nil)
        #expect(edit.locationMethod == nil)
    }

    @Test func reportsAnEditThatFails() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let opened = Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon)
        try await store.write { writer in try writer.put(opened, at: noon) }
        try await store.write { writer in
            try writer.db.execute(
                sql: """
                    CREATE TRIGGER refuse_places BEFORE UPDATE ON recordings
                    BEGIN SELECT RAISE(ABORT, 'refused'); END
                    """)
        }
        let edit = RecordingLocationEdit(store: store, recording: opened)
        let galax = RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.66, lon: -80.92))
        edit.setPlace(galax, method: .search)
        #expect((await edit.save()) == false)
        #expect(edit.failure == CatalogModel.actionFailed)
        edit.clearPlace()
        #expect(edit.failure == nil)
    }

    @Test func keepsARecordingsExactTimeWhenOnlyTheNameChanges() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let taken = try #require(Timestamp(iso: "2026-10-04T01:30:12.345Z"))
        try await putDated(store, "r1", at: taken, precision: RecordingPrecision.time.rawValue)
        let stored = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        let fields = RecordingAttributeModel(store: store, recordingID: "r1", analytics: .noop)
        let draft = RecordingDateDraft(recording: stored, timeZone: losAngeles)
        await fields.rename("Jam at Tom's")
        await fields.setRecorded(draft)
        let saved = try await store.read { db in try Recording.fetchOne(db, key: "r1") }
        #expect(saved?.label == "Jam at Tom's")
        #expect(saved?.recordedAt == taken)
        #expect(saved?.recordedPrecision == RecordingPrecision.time.rawValue)
    }

    @Test func writesNoDateWhenTheDateIsLeftAlone() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        // A precision newer than this build opens as no date; leaving it alone must not clear it.
        let stored = try #require(Timestamp(iso: "1998-06-21T00:00:00.000Z"))
        try await putDated(store, "r1", at: stored, precision: "season")
        let recording = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        let fields = RecordingAttributeModel(store: store, recordingID: "r1", analytics: .noop)
        await fields.setRecorded(RecordingDateDraft(recording: recording, timeZone: losAngeles))
        let saved = try await store.read { db in try Recording.fetchOne(db, key: "r1") }
        #expect(saved?.recordedAt == stored)
        #expect(saved?.recordedPrecision == "season")
    }

    @Test func clearsTheDateToUnknown() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let year = try #require(Timestamp(iso: "1937-01-01T00:00:00.000Z"))
        try await putDated(store, "r1", at: year, precision: RecordingPrecision.year.rawValue)
        let recording = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        let fields = RecordingAttributeModel(store: store, recordingID: "r1", analytics: .noop)
        var draft = RecordingDateDraft(recording: recording, timeZone: losAngeles)
        draft.clear()
        await fields.setRecorded(draft)
        let saved = try await store.read { db in try Recording.fetchOne(db, key: "r1") }
        #expect(saved?.recordedAt == nil)
        #expect(saved?.recordedPrecision == nil)
    }

    @Test func refusesAFutureDateAndWritesNothing() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let future = try #require(Timestamp(iso: "2030-05-01T00:00:00.000Z"))
        try await putDated(store, "r1", at: future, precision: RecordingPrecision.month.rawValue)
        let recording = try #require(try await store.read { db in try Recording.fetchOne(db, key: "r1") })
        let now = try #require(Timestamp(iso: "2026-10-04T12:00:00.000Z"))
        let fields = RecordingAttributeModel(store: store, recordingID: "r1", analytics: .noop, now: { now })
        let opened = RecordingDateDraft(recording: recording, timeZone: losAngeles)
        await fields.setRecorded(opened.switched(to: .year))
        #expect(fields.failure(at: .details) == CommandError.recordedDateFutureMessage)
        let saved = try await store.read { db in try Recording.fetchOne(db, key: "r1") }
        #expect(saved?.recordedPrecision == RecordingPrecision.month.rawValue)
        var past = opened.switched(to: .year)
        past.pickYear(1998, latest: 2026)
        await fields.setRecorded(past)
        #expect(fields.failure(at: .details) == nil)
    }

    @Test func theTunePickerFindsATuneToFileUnder() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let (tuneID, _) = try await Commands(store: store).createTune(
            TuneInput(title: "Kitchen Girl"), userTune: UserTuneInput(status: "known"))
        var picked: [String] = []
        let model = RecordingTunePickerModel(store: store, chosenID: nil, onPick: { picked.append($0.tune.id) })
        try await model.load()
        #expect(model.results?.rows.isEmpty == true)

        model.query = "kitchen"
        let row = try #require(model.results?.rows.first)
        #expect(row.name.hasPrefix("\(RecordingsListText.linkTo) Kitchen Girl, "), "the action, then the whole row")
        #expect(row.state == .open)
        #expect(await model.submit() == .picked)
        #expect(picked == [tuneID])
    }

    @Test func theTunePickerListsTheCatalogWhenIdle() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let commands = Commands(store: store)
        _ = try await commands.createTune(TuneInput(title: "Kitchen Girl"), userTune: UserTuneInput(status: "known"))
        _ = try await commands.createTune(
            TuneInput(title: "Ashokan Farewell"), userTune: UserTuneInput(status: "learning"))
        let archived = try await commands.createTune(
            TuneInput(title: "Big Scioty"), userTune: UserTuneInput(status: "known"))
        try await commands.setArchived(archived.userTuneID, archived: true)
        let model = RecordingTunePickerModel(store: store, chosenID: archived.tuneID)
        try await model.load()
        #expect(model.idleResults?.map(\.entry.tune.title) == ["Ashokan Farewell", "Big Scioty", "Kitchen Girl"])
        #expect(model.idleResults?.map(\.state) == [.open, .chosen, .open], "the filed tune shows as chosen")
        model.query = "kitchen"
        #expect(model.idleResults?.isEmpty == true, "typing hands the rows to the search")
    }

    @Test func readsAnEmptyCatalogWithoutTyping() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = RecordingTunePickerModel(store: store, chosenID: nil)
        try await model.load()
        #expect(model.results != nil)
        #expect(model.idleResults?.isEmpty == true)
    }

    @Test func offersToStartATuneWhenNothingMatches() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = RecordingTunePickerModel(store: store, chosenID: nil)
        try await model.load()
        model.query = "Sally Goodin"
        #expect(model.results?.outcome.addTypedTitleLabel == "Add \"Sally Goodin\"")
        #expect(await model.submit() == .create(title: "Sally Goodin"))
    }
}

/// The location editor's picks, which its edit holds until it saves and writes in one go.
@MainActor
@Suite struct LocationPickTests {
    private let spot = Coordinate(lat: 36.66, lon: -80.92, accuracyM: 12)
    private let street = "1 Main St, Galax, VA"

    private func put(_ store: CrosstuneStore, _ recordings: [Recording], places: [SavedPlace] = []) async throws {
        try await store.write { writer in
            for place in places { try writer.put(place, at: noon) }
            for recording in recordings { try writer.put(recording, at: noon) }
        }
    }

    private func captured(_ id: String = "r1", name: String? = nil, placeID: String? = nil) -> Recording {
        Recording(
            id: id, tuneID: nil, source: "microphone", addedAt: noon, state: "ready", placeName: name,
            placeLat: spot.lat, placeLon: spot.lon, placeAccuracyM: spot.accuracyM, placeID: placeID,
            placeOrigin: "device")
    }

    private func stored(_ store: CrosstuneStore, _ id: String = "r1", sourceLocation: SourceLocation = #_sourceLocation)
        async throws -> Recording
    {
        try #require(try await store.read { db in try Recording.fetchOne(db, key: id) }, sourceLocation: sourceLocation)
    }

    private func savedPlaces(_ store: CrosstuneStore) async throws -> [SavedPlace] {
        try await store.read { db in try SavedPlace.fetchAll(db) }
    }

    @Test func namingCreatesASavedPlaceAndLinksTheRecording() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let sink = RecordingAnalyticsSink()
        let recording = captured(name: street)
        try await put(store, [recording])
        let edit = RecordingLocationEdit(store: store, recording: recording, analytics: sink.client)
        await edit.load()
        #expect(edit.canNamePlace)
        edit.nameLocation("  Tom’s kitchen  ")
        #expect(edit.place?.name == "Tom’s kitchen")
        #expect(edit.placeAddress == street)
        #expect(edit.isEdited)
        #expect(try await savedPlaces(store).isEmpty)

        #expect(await edit.save())
        let place = try #require(try await savedPlaces(store).first)
        #expect(place.name == "Tom’s kitchen")
        #expect(place.address == street)
        #expect(place.lat == spot.lat && place.lon == spot.lon)
        let saved = try await stored(store)
        #expect(saved.placeID == place.id)
        #expect(saved.placeOrigin == "picked")
        #expect(saved.placeName == street)
        #expect(saved.placeAccuracyM == 12)
        #expect(
            sink.captures.map(\.name).sorted() == ["recording_location_set", "saved_location_created"])
        #expect(
            sink.captures.first { $0.name == "saved_location_created" }?.properties == ["method": .string("custom")])
        #expect(sink.captures.first { $0.name == "recording_location_set" }?.properties["method"] == .string("saved"))
    }

    @Test func namingOnALinkedRecordingRelinksOnlyThatRecording() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let barn = SavedPlace(id: "p1", createdAt: noon, name: "The barn", lat: spot.lat, lon: spot.lon)
        let recording = captured("r1", name: street, placeID: "p1")
        try await put(store, [recording, captured("r2", name: street, placeID: "p1")], places: [barn])
        let edit = RecordingLocationEdit(store: store, recording: recording)
        await edit.load()
        try await eventually { edit.place?.name == "The barn" }
        edit.nameLocation("Upstairs flat")
        #expect(await edit.save())
        let places = try await savedPlaces(store)
        let flat = try #require(places.first { $0.name == "Upstairs flat" })
        #expect(places.first { $0.id == "p1" }?.name == "The barn")
        #expect(try await stored(store, "r1").placeID == flat.id)
        #expect(try await stored(store, "r2").placeID == "p1")
    }

    @Test func pickingAVenueCreatesASavedPlace() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let sink = RecordingAnalyticsSink()
        let recording = captured(name: street)
        try await put(store, [recording])
        let edit = RecordingLocationEdit(store: store, recording: recording, analytics: sink.client)
        await edit.load()
        let venue = NearbyPlace(
            name: "Rex Theater", address: "113 E Grayson St, Galax, VA", lat: 36.660_3, lon: -80.920_1,
            applePlaceID: "I1234")
        edit.pickNearby(.venue(venue))
        #expect(edit.place?.name == "Rex Theater")
        #expect(edit.placeAddress == "113 E Grayson St, Galax, VA")
        #expect(edit.locationMethod == .nearby)
        #expect(await edit.save())

        let place = try #require(try await savedPlaces(store).first)
        #expect(place.name == "Rex Theater")
        #expect(place.address == "113 E Grayson St, Galax, VA")
        #expect(place.lat == venue.lat && place.lon == venue.lon)
        #expect(place.applePlaceID == "I1234")
        let saved = try await stored(store)
        #expect(saved.placeID == place.id)
        #expect(saved.placeLat == spot.lat && saved.placeLon == spot.lon)
        #expect(saved.placeAccuracyM == 12)
        #expect(saved.placeName == street)
        #expect(
            sink.captures.first { $0.name == "saved_location_created" }?.properties == ["method": .string("nearby")])
        #expect(sink.captures.first { $0.name == "recording_location_set" }?.properties["method"] == .string("nearby"))
    }

    @Test func pickingASearchedVenueCreatesASavedPlaceAndMovesTheRecording() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let sink = RecordingAnalyticsSink()
        let recording = captured(name: street)
        try await put(store, [recording])
        let edit = RecordingLocationEdit(store: store, recording: recording, analytics: sink.client)
        let jalopy = RecordingPlace(
            name: "Jalopy Theatre, 315 Columbia St, Brooklyn, NY", coordinate: Coordinate(lat: 40.684_5, lon: -74.001_9)
        )
        edit.pickSearch(
            PickedPlace(
                place: jalopy,
                saving: SavedPlaceDraft(
                    name: "Jalopy Theatre", address: "315 Columbia St, Brooklyn, NY", lat: 40.684_5, lon: -74.001_9,
                    applePlaceID: "J1")))
        #expect(await edit.save())
        let place = try #require(try await savedPlaces(store).first)
        #expect(place.name == "Jalopy Theatre")
        #expect(place.applePlaceID == "J1")
        let saved = try await stored(store)
        #expect(saved.place == jalopy)
        #expect(saved.placeID == place.id)
        #expect(
            sink.captures.first { $0.name == "saved_location_created" }?.properties == ["method": .string("search")])
    }

    @Test func pickingATownCreatesNoSavedPlace() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let sink = RecordingAnalyticsSink()
        let recording = captured(name: street)
        try await put(store, [recording])
        let edit = RecordingLocationEdit(store: store, recording: recording, analytics: sink.client)
        let town = RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.661, lon: -80.923))
        edit.pickSearch(PickedPlace(place: town, saving: nil))
        #expect(await edit.save())
        #expect(try await savedPlaces(store).isEmpty)
        let saved = try await stored(store)
        #expect(saved.place == town)
        #expect(saved.placeID == nil)
        #expect(saved.placeOrigin == "picked")
        #expect(sink.captures.map(\.name) == ["recording_location_set"])
    }

    @Test func aPickAndTheSavedPlaceItMakesWaitForSave() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let recording = captured(name: street)
        try await put(store, [recording])
        let before = try await stored(store)
        let edit = RecordingLocationEdit(store: store, recording: before)
        edit.pickNearby(
            .venue(NearbyPlace(name: "Rex Theater", address: nil, lat: 36.660_3, lon: -80.920_1, applePlaceID: nil)))
        edit.nameLocation("Tom’s kitchen")
        #expect(try await savedPlaces(store).isEmpty)
        #expect(try await stored(store) == before)
    }

    @Test func linkedRecordingWithoutItsOwnNameShowsTheSavedName() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let barn = SavedPlace(
            id: "p1", createdAt: noon, name: "The barn", lat: spot.lat, lon: spot.lon, address: street)
        let recording = captured(placeID: "p1")
        try await put(store, [recording], places: [barn])
        let edit = RecordingLocationEdit(store: store, recording: recording)
        await edit.load()
        try await eventually { edit.place?.name == "The barn" }
        #expect(edit.placeAddress == street)
        #expect(edit.canClearPlace)
        #expect(edit.isEdited == false)
        #expect(await edit.save())
        let saved = try await stored(store)
        #expect(saved.placeID == "p1")
        #expect(saved.placeName == nil)
        #expect(saved.placeAccuracyM == 12)
    }

    private let jalopy = RecordingPlace(
        name: "Jalopy Theatre, 315 Columbia St, Brooklyn, NY", coordinate: Coordinate(lat: 40.684_5, lon: -74.001_9))

    @Test func namingOverAStagedSearchPickSavesAtThePickedPoint() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let recording = captured(name: street)
        try await put(store, [recording])
        let edit = RecordingLocationEdit(store: store, recording: recording)
        await edit.load()
        edit.pickSearch(PickedPlace(place: jalopy, saving: nil))
        #expect(edit.placeCoordinate == jalopy.coordinate)
        #expect(edit.mapsPoint == jalopy.coordinate)
        edit.nameLocation("Back room")
        #expect(edit.placeCoordinate == jalopy.coordinate)
        #expect(await edit.save())
        let place = try #require(try await savedPlaces(store).first)
        let saved = try await stored(store)
        #expect(place.lat == jalopy.coordinate.lat && place.lon == jalopy.coordinate.lon)
        #expect(saved.placeLat == place.lat && saved.placeLon == place.lon)
        #expect(saved.placeAccuracyM == nil)
        #expect(saved.placeID == place.id)
        #expect(saved.placeName == jalopy.name)
    }

    @Test func aNearbyVenueOverAStagedSearchPickKeepsThePickedPoint() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let recording = captured(name: street)
        try await put(store, [recording])
        let edit = RecordingLocationEdit(store: store, recording: recording)
        await edit.load()
        edit.pickSearch(PickedPlace(place: jalopy, saving: nil))
        let venue = NearbyPlace(
            name: "Pete’s Candy Store", address: "709 Lorimer St, Brooklyn, NY", lat: 40.684_6, lon: -74.001_8,
            applePlaceID: "P1")
        edit.pickNearby(.venue(venue))
        #expect(edit.placeCoordinate == jalopy.coordinate)
        #expect(await edit.save())
        let place = try #require(try await savedPlaces(store).first)
        #expect(place.lat == venue.lat && place.lon == venue.lon)
        let saved = try await stored(store)
        #expect(saved.placeLat == jalopy.coordinate.lat && saved.placeLon == jalopy.coordinate.lon)
        #expect(saved.placeID == place.id)
    }

    @Test func aSearchPickOfAVenueSavedAlreadyLinksIt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let existing = SavedPlace(
            id: "p1", createdAt: noon, name: "Jalopy", lat: 40.684_5, lon: -74.001_9, applePlaceID: "J1")
        let recording = captured(name: street)
        try await put(store, [recording], places: [existing])
        let edit = RecordingLocationEdit(store: store, recording: recording)
        await edit.load()
        try await eventually { !edit.savedPlaces.isEmpty }
        edit.pickSearch(
            PickedPlace(
                place: jalopy,
                saving: SavedPlaceDraft(
                    name: "Jalopy Theatre", address: "315 Columbia St, Brooklyn, NY", lat: 40.684_5, lon: -74.001_9,
                    applePlaceID: "J1")))
        #expect(edit.place?.name == "Jalopy")
        #expect(await edit.save())
        #expect(try await savedPlaces(store).map(\.id) == ["p1"])
        let saved = try await stored(store)
        #expect(saved.placeID == "p1")
        #expect(saved.place == jalopy)
    }

    @Test func namingARecordingPickedAsAVenueKeepsNoAddress() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let recording = Recording(
            id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready", placeName: jalopy.name,
            placeLat: jalopy.coordinate.lat, placeLon: jalopy.coordinate.lon, placeOrigin: "picked")
        try await put(store, [recording])
        let edit = RecordingLocationEdit(store: store, recording: recording)
        await edit.load()
        edit.nameLocation("Back room")
        #expect(edit.placeAddress == nil)
        #expect(await edit.save())
        #expect(try await savedPlaces(store).first?.address == nil)
    }

    @Test func aStreetAddressSearchPickNamedKeepsItsAddressLine() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let recording = captured(name: street)
        try await put(store, [recording])
        let edit = RecordingLocationEdit(store: store, recording: recording)
        let center = RecordingPlace(name: "1038 Center St, Newton, MA", coordinate: Coordinate(lat: 42.33, lon: -71.2))
        edit.pickSearch(
            PickedPlace(
                place: center,
                saving: SavedPlaceDraft(name: center.name, address: nil, lat: 42.33, lon: -71.2, applePlaceID: nil)))
        edit.nameLocation("Grandma’s")
        #expect(edit.placeAddress == center.name)
    }

    @Test func aPickedSavedPlaceDeletedMeanwhileFallsBackToTheRecordingsOwn() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let barn = SavedPlace(id: "p1", createdAt: noon, name: "The barn", lat: spot.lat, lon: spot.lon)
        let recording = captured(name: street)
        try await put(store, [recording], places: [barn])
        let edit = RecordingLocationEdit(store: store, recording: recording)
        await edit.load()
        edit.pickSaved(barn)
        try await eventually { edit.place?.name == "The barn" }
        try await store.write { writer in try writer.deleteSavedPlace("p1", at: later(1_000)) }
        try await eventually { edit.place?.name == street }
        #expect(edit.isEdited == false)
        #expect(await edit.save())
        let saved = try await stored(store)
        #expect(saved.placeID == nil)
        #expect(saved.placeAccuracyM == 12)
    }

    @Test func aSavedPickOverAStagedSearchPickKeepsTheRecordingsOwn() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let barn = SavedPlace(id: "p1", createdAt: noon, name: "The barn", lat: 36.67, lon: -80.93)
        let recording = captured(name: street)
        try await put(store, [recording], places: [barn])
        let edit = RecordingLocationEdit(store: store, recording: recording)
        await edit.load()
        edit.pickSearch(PickedPlace(place: jalopy, saving: nil))
        edit.pickSaved(barn)
        #expect(edit.placeCoordinate == spot)
        #expect(await edit.save())
        let saved = try await stored(store)
        #expect(saved.placeLat == spot.lat && saved.placeLon == spot.lon)
        #expect(saved.placeAccuracyM == 12)
        #expect(saved.placeName == street)
        #expect(saved.placeID == "p1")
    }

    @Test func aLinkOverAPickWhoseLocationIsDeletedFallsBackToThePick() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let sink = RecordingAnalyticsSink()
        let barn = SavedPlace(id: "p1", createdAt: noon, name: "The barn", lat: 40.684_6, lon: -74.001_8)
        let recording = captured(name: street)
        try await put(store, [recording], places: [barn])
        let edit = RecordingLocationEdit(store: store, recording: recording, analytics: sink.client)
        await edit.load()
        edit.pickSearch(PickedPlace(place: jalopy, saving: nil))
        edit.pickNearby(.saved(barn))
        try await eventually { edit.place?.name == "The barn" }
        try await store.write { writer in try writer.deleteSavedPlace("p1", at: later(1_000)) }
        try await eventually { edit.place == jalopy }
        #expect(edit.isEdited)
        #expect(await edit.save())
        let saved = try await stored(store)
        #expect(saved.place == jalopy)
        #expect(saved.placeID == nil)
        // The search pick is what was written, so it is what the event says.
        #expect(sink.captures.first { $0.name == "recording_location_set" }?.properties["method"] == .string("search"))
    }

    @Test func aSearchPickLinkedToASavedPlaceDeletedMeanwhileSavesItsOwn() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let sink = RecordingAnalyticsSink()
        let existing = SavedPlace(
            id: "p1", createdAt: noon, name: "Jalopy", lat: 40.684_5, lon: -74.001_9, applePlaceID: "J1")
        let recording = captured(name: street)
        try await put(store, [recording], places: [existing])
        let edit = RecordingLocationEdit(store: store, recording: recording, analytics: sink.client)
        await edit.load()
        try await eventually { !edit.savedPlaces.isEmpty }
        edit.pickSearch(
            PickedPlace(
                place: jalopy,
                saving: SavedPlaceDraft(
                    name: "Jalopy Theatre", address: "315 Columbia St, Brooklyn, NY", lat: 40.684_5, lon: -74.001_9,
                    applePlaceID: "J1")))
        try await eventually { edit.linkedPlace?.id == "p1" }
        try await store.write { writer in try writer.deleteSavedPlace("p1", at: later(1_000)) }
        try await eventually { edit.linkedPlace == nil }
        #expect(edit.place == jalopy)
        #expect(await edit.save())
        let made = try #require(try await savedPlaces(store).first { $0.deletedAt == nil })
        #expect(made.name == "Jalopy Theatre")
        #expect(made.address == "315 Columbia St, Brooklyn, NY")
        let saved = try await stored(store)
        #expect(saved.place == jalopy)
        #expect(saved.placeID == made.id)
        #expect(
            sink.captures.first { $0.name == "saved_location_created" }?.properties == ["method": .string("search")])
    }

    @Test func aSearchPickWithAnAppleIDLinksASavedPlaceOfItsNameThatHasNone() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        // Saved on a client whose search gives no Apple id, about 11 m north of the pick.
        let existing = SavedPlace(
            id: "p1", createdAt: noon, name: "  jalopy THEATRE ", lat: 40.684_6, lon: -74.001_9)
        let recording = captured(name: street)
        try await put(store, [recording], places: [existing])
        let edit = RecordingLocationEdit(store: store, recording: recording)
        edit.pickSearch(
            PickedPlace(
                place: jalopy,
                saving: SavedPlaceDraft(
                    name: "Jalopy Theatre", address: nil, lat: 40.684_5, lon: -74.001_9, applePlaceID: "J1")))
        #expect(await edit.save())
        #expect(try await savedPlaces(store).map(\.id) == ["p1"])
        #expect(try await stored(store).placeID == "p1")
    }

    @Test func aNearbyVenueOrATypedNameSavedAlreadyLinksThatPlace() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let sink = RecordingAnalyticsSink()
        let barn = SavedPlace(id: "p1", createdAt: noon, name: "The Barn", lat: spot.lat, lon: spot.lon)
        let recording = captured(name: street)
        try await put(store, [recording], places: [barn])

        let venue = RecordingLocationEdit(store: store, recording: recording, analytics: sink.client)
        venue.pickNearby(
            .venue(NearbyPlace(name: "the barn", address: nil, lat: spot.lat, lon: spot.lon, applePlaceID: "B1")))
        #expect(await venue.save())
        #expect(try await savedPlaces(store).map(\.id) == ["p1"])
        #expect(try await stored(store).placeID == "p1")

        let named = RecordingLocationEdit(store: store, recording: try await stored(store), analytics: sink.client)
        await named.load()
        named.nameLocation(" THE BARN ")
        #expect(await named.save())
        #expect(try await savedPlaces(store).map(\.id) == ["p1"])
        #expect(sink.captures.map(\.name).contains("saved_location_created") == false)
    }

    @Test func aSearchPickBeforeTheSavedPlacesAreReadStillLinksASavedVenue() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let sink = RecordingAnalyticsSink()
        let existing = SavedPlace(
            id: "p1", createdAt: noon, name: "Jalopy", lat: 40.684_5, lon: -74.001_9, applePlaceID: "J1")
        let recording = captured(name: street)
        try await put(store, [recording], places: [existing])
        let edit = RecordingLocationEdit(store: store, recording: recording, analytics: sink.client)
        #expect(edit.savedPlaces.isEmpty)
        edit.pickSearch(
            PickedPlace(
                place: jalopy,
                saving: SavedPlaceDraft(
                    name: "Jalopy Theatre", address: nil, lat: 40.684_5, lon: -74.001_9, applePlaceID: "J1")))
        #expect(await edit.save())
        #expect(try await savedPlaces(store).map(\.id) == ["p1"])
        #expect(try await stored(store).placeID == "p1")
        #expect(sink.captures.map(\.name).contains("saved_location_created") == false)
    }

    @Test func replacedReadsTheCurrentLocation() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let sink = RecordingAnalyticsSink()
        let recording = Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready")
        try await put(store, [recording])
        let edit = RecordingLocationEdit(store: store, recording: recording, analytics: sink.client)
        var named = recording
        named.placeName = street
        named.placeLat = spot.lat
        named.placeLon = spot.lon
        let synced = named
        try await store.write { writer in try writer.put(synced, at: later(1_000)) }
        try await eventually { edit.place?.name == street }
        edit.pickSearch(PickedPlace(place: jalopy, saving: nil))
        #expect(await edit.save())
        #expect(sink.captures.first { $0.name == "recording_location_set" }?.properties["replaced"] == .bool(true))
    }

    @Test func aLinkedRecordingLeavesTheRecentLocations() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let barn = SavedPlace(id: "p1", createdAt: noon, name: "The barn", lat: spot.lat, lon: spot.lon)
        let other = Recording(
            id: "r2", tuneID: nil, source: "microphone", addedAt: later(60_000), state: "ready", placeName: "Galax, VA",
            placeLat: 36.661, placeLon: -80.923, placeOrigin: "picked")
        try await put(store, [captured("r1", name: street, placeID: "p1"), other], places: [barn])
        let edit = RecordingLocationEdit(store: store, recording: other)
        await edit.load()
        #expect(edit.recentPlaces.map(\.name) == ["Galax, VA"])
    }
}

@MainActor
@Suite struct RecordingImportTests {
    private func write(_ name: String, bytes: Int = 0, decodable: Bool = false, in root: TemporaryRoot) throws -> URL {
        let folder = root.url.appending(path: "picked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try writeTestAudio(to: url, decodable: decodable, bytes: bytes)
        return url
    }

    /// A real, decodable tone, unlike ``write(_:bytes:in:)``'s garbage bytes, for the tests that
    /// need an import to actually decode.
    private func writeTone(_ name: String, seconds: Double, in root: TemporaryRoot) throws -> URL {
        let folder = root.url.appending(path: "picked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        let writer = try CaptureWriter(url: url, bitrate: 64_000, channels: 1)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let frames = AVAudioFrameCount(seconds * 48_000)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        for frame in 0..<Int(frames) { samples[frame] = 0.5 * Float(sin(2 * .pi * 440 * Double(frame) / 48_000)) }
        try writer.write(buffer)
        writer.close()
        return url
    }

    @Test func copiesAnAudioFileInAsAnUnfiledRecordingNamedForIt() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let picked = try write("Jam at Tom's.m4a", decodable: true, in: root)
        let id = try await RecordingImport.add(picked, to: store, tuneID: nil, at: noon)

        let (recording, file) = try await store.read { db in
            (try Recording.fetchOne(db, key: id), try RecordingFile.fetchOne(db, key: id))
        }
        #expect(recording?.label == "Jam at Tom's")
        #expect(recording?.source == "upload")
        #expect(recording?.tuneID == nil)
        #expect(file?.localState == .captured)
        #expect(file?.bytes == Int64(try #require(picked.resourceValues(forKeys: [.fileSizeKey]).fileSize)))
        #expect(file?.contentType?.hasPrefix("audio/") == true)
        let name = try #require(file?.fileName)
        #expect(
            FileManager.default.fileExists(atPath: store.audioFolder.appending(path: name).path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: picked.path(percentEncoded: false)))
    }

    @Test func writesTheImportedFilesWaveformBesideItsAudio() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let picked = try writeTone("Jam.m4a", seconds: 1, in: root)

        let id = try await RecordingImport.add(picked, to: store, tuneID: nil, at: noon)

        let file = try #require(try await store.read { db in try RecordingFile.fetchOne(db, key: id) })
        let name = try #require(file.peaksFileName)
        let peaks = try Peaks(file: Data(contentsOf: store.audioFolder.appending(path: name)))
        #expect(peaks.pointsPerSecond == Peaks.pointsPerSecond)
        #expect(peaks.values.isEmpty == false)
    }

    @Test func aFailureAfterWritingBothFilesRemovesBoth() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try Data([1, 2, 3]).write(to: store.audioFolder.appending(path: "r1-import.m4a"))
        try Data([1, 0, 50]).write(to: store.audioFolder.appending(path: "r1-import.peaks"))

        RecordingImport.cleanUpAfterFailure(fileName: "r1-import.m4a", peaksFileName: "r1-import.peaks", in: store)

        let left = try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path(percentEncoded: false))
        #expect(left.isEmpty, "a failed import leaves neither the audio nor its peaks file behind")
    }

    @Test func aFailureWithNoPeaksFileRemovesOnlyTheAudio() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try Data([1, 2, 3]).write(to: store.audioFolder.appending(path: "r1-import.m4a"))

        RecordingImport.cleanUpAfterFailure(fileName: "r1-import.m4a", peaksFileName: nil, in: store)

        let left = try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path(percentEncoded: false))
        #expect(left.isEmpty)
    }

    @Test func anImportedAACFileSurvivesRecoveryAndTheSweep() async throws {
        let root = TemporaryRoot()
        let first = try root.open()
        let id = try await RecordingImport.add(try write("Jam.aac", decodable: true, in: root), to: first, tuneID: nil)
        try first.close()

        let store = try root.open()
        await Recorder.recoverLeftoverCaptures(in: store)

        let file = try #require(try await store.read { db in try RecordingFile.fetchOne(db, key: id) })
        #expect(file.localState == .captured)
        let name = try #require(file.fileName)
        #expect(name != CaptureFiles.captureName(id), "an import never takes a capture's name")
        #expect(
            FileManager.default.fileExists(atPath: store.audioFolder.appending(path: name).path(percentEncoded: false)))
    }

    @Test func importsEveryFileOfABatchAndNamesTheOneItRefused() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = RecordingsModel(store: store)
        let urls = [
            try write("Jam.m4a", decodable: true, in: root),
            try write("notes.txt", bytes: 10, in: root),
            try write("Reel.wav", decodable: true, in: root),
        ]

        await model.importAudio(from: urls)

        #expect(model.failure == AudioFileCheck.refused("notes.txt", AudioFileCheck.notAudio))
        let labels = try await store.read { db in try Recording.fetchAll(db).map(\.label) }
        #expect(Set(labels) == ["Jam", "Reel"])
    }

    @Test(arguments: ["qta", "mov"])
    func importsQuickTimeAudioAsM4A(fileExtension: String) async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let (source, quickTime) = try await quickTimeFile(named: "Voice memo.\(fileExtension)", in: root)

        let id = try await RecordingImport.add(quickTime, to: store, tuneID: nil)

        let (recording, file) = try await store.read { db in
            (try Recording.fetchOne(db, key: id), try RecordingFile.fetchOne(db, key: id))
        }
        let name = try #require(file?.fileName)
        #expect(file?.contentType == "audio/mp4")
        #expect(name.hasSuffix(".m4a"))
        let stored = store.audioFolder.appending(path: name)
        #expect(fileExists(stored))
        #expect(file?.bytes == Int64(try stored.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? -1))
        #expect(recording?.label == "Voice memo")
        let expected = try await duration(of: source)
        let actual = try await duration(of: stored)
        #expect(abs(actual - expected) < 0.1)
    }

    @Test func refusesAQuickTimeMovieWithVideoAndLeavesNothingBehind() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let folder = root.url.appending(path: "picked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let movie = folder.appending(path: "Clip.mov")
        try await writeVideoMovie(to: movie)

        await #expect(throws: AudioFileCheck.Reason.notAudio) {
            try await RecordingImport.add(movie, to: store, tuneID: nil)
        }
        let count = try await store.read { db in try Recording.fetchCount(db) }
        #expect(count == 0)
        let left = try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path(percentEncoded: false))
        #expect(left.isEmpty)
    }

    /// A conversion stopped short, as when the app leaves the foreground, is not a refusal, so a
    /// shared file stays for a later try.
    @Test func aCancelledQuickTimeImportIsNoRefusalAndLeavesNothing() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let (_, quickTime) = try await quickTimeFile(named: "Memo.qta", in: root)

        // A child added to a cancelled group starts cancelled.
        let thrown = await withTaskGroup(of: (any Error)?.self) { group in
            group.cancelAll()
            group.addTask {
                do {
                    try await RecordingImport.add(quickTime, to: store, tuneID: nil)
                    return nil
                } catch {
                    return error
                }
            }
            return await group.next()!
        }

        #expect(thrown is CancellationError)
        #expect(try await store.read { db in try Recording.fetchCount(db) } == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path()).isEmpty)
    }

    /// The stored file is the converted M4A, so the limit holds against its size, not the source's.
    @Test func refusesAQuickTimeFileWhoseConversionIsOverTheLimit() async throws {
        let root = TemporaryRoot()
        // A low bitrate source, so the conversion comes out larger.
        let (_, quickTime) = try await quickTimeFile(named: "Memo.qta", in: root, bitrate: 32_000)
        let measuring = try root.open("user_measure")
        let measured = try await RecordingImport.add(quickTime, to: measuring, tuneID: nil)
        let converted = try #require(
            try await measuring.read { db in try RecordingFile.fetchOne(db, key: measured) }?.bytes)
        let sourceBytes = try #require(try quickTime.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        try #require(converted > Int64(sourceBytes))
        let store = try root.open()
        try await store.setMeta(
            .storage, to: StorageUsage(usedBytes: 0, quotaBytes: 10_000_000, maxFileBytes: sourceBytes))

        await #expect(throws: AudioFileCheck.Reason.tooLarge(maxFileBytes: sourceBytes)) {
            try await RecordingImport.add(quickTime, to: store, tuneID: nil)
        }
        #expect(try await store.read { db in try Recording.fetchCount(db) } == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path()).isEmpty)
    }

    /// A one-second tone exported as a QuickTime file, returning the source tone and the export.
    private func quickTimeFile(
        named name: String, in root: TemporaryRoot, bitrate: Int = 64_000
    ) async throws -> (URL, URL) {
        let folder = root.url.appending(path: "picked", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appending(path: "source.m4a")
        _ = try CrosstuneTestSupport.writeTone(to: source, seconds: 1, bitrate: bitrate)
        let quickTime = folder.appending(path: name)
        let session = try #require(
            AVAssetExportSession(asset: AVURLAsset(url: source), presetName: AVAssetExportPresetPassthrough))
        try await session.export(to: quickTime, as: .mov)
        return (source, quickTime)
    }

    /// A short QuickTime movie with one video track and no audio.
    private func writeVideoMovie(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32ARGB, nil, &buffer)
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
            adaptor.append(try #require(buffer), withPresentationTime: CMTime(value: Int64(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }

    @Test func aSingleRefusedFileKeepsTheBareMessage() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let model = RecordingsModel(store: store)

        await model.importAudio(from: [try write("notes.txt", bytes: 10, in: root)])

        #expect(model.failure == AudioFileCheck.notAudio)
    }

    @Test func refusesWhatTheServerWouldNeverTake() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await store.setMeta(.storage, to: StorageUsage(usedBytes: 0, quotaBytes: 10_000, maxFileBytes: 2_000_000))
        let cases: [(URL, AudioFileCheck.Reason)] = [
            (try write("notes.txt", bytes: 10, in: root), .notAudio),
            (try write("empty.mp3", bytes: 0, in: root), .emptyFile),
            (try write("huge.wav", bytes: 2_000_001, in: root), .tooLarge(maxFileBytes: 2_000_000)),
        ]
        for (url, reason) in cases {
            await #expect(throws: reason) {
                try await RecordingImport.add(url, to: store, tuneID: nil)
            }
        }
        let count = try await store.read { db in try Recording.fetchCount(db) }
        #expect(count == 0)
        let copied = try FileManager.default.contentsOfDirectory(atPath: store.audioFolder.path(percentEncoded: false))
        #expect(copied.isEmpty)
    }
}

@MainActor
@Suite struct RecordingTransferTests {
    @Test func remembersADownloadThatFetchedNothing() async throws {
        let root = TemporaryRoot()
        let store = try root.open()
        try await putRecording(store, "r1")
        let engine = SyncEngine(
            store: store, api: RefusingSyncAPI(), uploads: UploadsDisabled(), isOffline: { false }, sleep: { _ in })
        let transfers = RecordingTransferActions(engine: engine, store: store)

        await transfers.download("r1")
        #expect(transfers.failedDownloads == ["r1"])
        #expect(transfers.isDownloading("r1") == false)

        await transfers.download("r1")
        #expect(transfers.failedDownloads == ["r1"])
    }

    @Test func dimsAPlayWhileARecordingIsRecordedAndSaysWhy() throws {
        let recording = Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready")
        let held = RecordingFile(id: "r1", localState: .downloaded, fileName: "r1.m4a")
        let blocked = RecordingRowContent(
            recording: recording, file: held, uploadLimits: nil, tuneTitle: nil, playBlocked: true)
        #expect(blocked.isDimmed)
        #expect(blocked.notice == MediaText.stopRecordingToPlay)
        // The tap stays, and the player refuses it.
        #expect(blocked.tap == .play)
        let free = RecordingRowContent(recording: recording, file: held, uploadLimits: nil, tuneTitle: nil)
        #expect(free.isDimmed == false)
        #expect(free.notice == nil)
        // Only a play is refused; a download row carries on as it was.
        let download = RecordingRowContent(
            recording: recording, file: nil, uploadLimits: nil, tuneTitle: nil, playBlocked: true)
        #expect(download.notice == nil && !download.isDimmed)

        var link = RecordingLink(id: "l1", tuneID: "t1", url: "https://example.com/x", provider: "youtube")
        link.providerRef = "dQw4w9WgXcQ"
        let linkRow = LinkRowContent(link: link, embeddable: true, playBlocked: true)
        #expect(linkRow.isDimmed && linkRow.notice == MediaText.stopRecordingToPlay && linkRow.tap == .play)
        let opened = LinkRowContent(link: link, embeddable: false, playBlocked: true)
        #expect(opened.isDimmed == false)
        #expect(opened.notice == nil)
    }

    /// The group heading's note asks this of each row, so it shows only where a row has it.
    @Test func onlyARowOfferingPlayIsDisabledByARecording() {
        let recording = Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready")
        let held = RecordingFile(id: "r1", localState: .downloaded, fileName: "r1.m4a")
        #expect(RecordingRowContent.blocksPlay(recording, file: held, loaded: false, downloading: false))
        #expect(RecordingRowContent.blocksPlay(recording, file: held, loaded: true, downloading: false) == false)
        #expect(RecordingRowContent.blocksPlay(recording, file: nil, loaded: false, downloading: false) == false)
        // The row and the heading agree.
        let row = RecordingRowContent(
            recording: recording, file: held, uploadLimits: nil, tuneTitle: nil, playBlocked: true)
        #expect(
            (row.notice != nil)
                == RecordingRowContent.blocksPlay(
                    recording, file: held, loaded: false, downloading: false))
    }

    @Test func asksToDeleteAnUnfinishedCaptureWhenItsRowIsTapped() {
        let capture = RecordingFile(id: "c1", localState: .capturing, recordedAt: noon)
        let row = UnfinishedCaptureRowContent(
            capture: capture, locale: Locale(identifier: "en_US"), timeZone: TimeZone(identifier: "UTC")!)
        #expect(row.actionLabel == RecordingRowActions.delete)
        #expect(row.title == "Recording, Sep 25, 2026 at 12:00\u{202F}PM")
    }

    @Test func saysCouldNotDownloadOnlyWhileTheRowStillOffersADownload() {
        let recording = Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready")
        let failed = RecordingRowContent(
            recording: recording, file: nil, uploadLimits: nil, tuneTitle: nil, downloadFailed: true)
        #expect(failed.error == RecordingText.downloadFailed)
        #expect(failed.tap == .download)

        let fetchedSince = RecordingRowContent(
            recording: recording, file: RecordingFile(id: "r1", localState: .downloaded, fileName: "r1.m4a"),
            uploadLimits: nil, tuneTitle: nil, downloadFailed: true)
        #expect(fetchedSince.error == nil)
        #expect(fetchedSince.tap == .play)
    }
}

@MainActor
struct RecorderHostCaptureTests {
    @Test func holdsPlaybackBackWhileARecordSheetHasTheRecorder() throws {
        let root = TemporaryRoot()
        let store = try root.open()
        let host = RecorderHost()
        #expect(host.isCapturing == false)
        _ = try #require(host.claim(for: store))
        #expect(host.isCapturing)
        host.release()
        #expect(host.isCapturing == false)
    }
}

struct RecordingsSectionOrderTests {
    @Test func storageSummaryFollowsTheGroups() {
        #expect(
            RecordingArrangement.sectionOrder(hasUnfinished: true, hasUnfiled: true, tuneCount: 2)
                == [.unfinished, .unfiled, .tunes, .storage])
        #expect(
            RecordingArrangement.sectionOrder(hasUnfinished: false, hasUnfiled: true, tuneCount: 0)
                == [.unfiled, .storage])
        #expect(
            RecordingArrangement.sectionOrder(hasUnfinished: true, hasUnfiled: false, tuneCount: 1)
                == [.unfinished, .tunes, .storage])
        #expect(
            RecordingArrangement.sectionOrder(hasUnfinished: false, hasUnfiled: false, tuneCount: 0) == [.storage])
        #expect(
            RecordingArrangement.sectionOrder(
                hasUnfinished: true, hasUnfiled: false, tuneCount: 0, showsCountAlone: true)
                == [.unfinished, .count, .storage])
    }

    @Test func theStorageRowHidesForAnEmptyState() {
        #expect(
            RecordingArrangement.sectionOrder(
                hasUnfinished: false, hasUnfiled: false, tuneCount: 0, showsEmptyState: true)
                == [])
        #expect(
            RecordingArrangement.sectionOrder(
                hasUnfinished: false, hasUnfiled: false, tuneCount: 0, showsCountAlone: true, showsEmptyState: true)
                == [.count])
    }
}

struct RecordingRowPremiumTests {
    private let recording = Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "ready")
    private let held = RecordingFile(id: "r1", localState: .downloaded, fileName: "r1.m4a")

    @Test func aFreePlanDimsTheRowAndSendsItsTapToTheGate() {
        let row = RecordingRowContent(
            recording: recording, file: held, uploadLimits: nil, tuneTitle: nil, playing: .none)
        #expect(row.isDimmed)
        #expect(row.tap == .premium)
    }

    @Test(arguments: [("r5", RecordingRowContent.Tap.play), ("r6", .premium)])
    func theFifthRecordingPlaysAndTheSixthOffersPremium(id: String, tap: RecordingRowContent.Tap) throws {
        let rows = acceptedRecordings(7)
        let row = RecordingRowContent(
            recording: try #require(rows.first { $0.id == id }), file: held, uploadLimits: nil, tuneTitle: nil,
            playing: .from(rows, limit: 5))
        #expect(row.tap == tap)
        #expect(row.isDimmed == (tap == .premium))
    }

    /// A row still on show after its recording is deleted elsewhere.
    @Test func aDeletedRecordingsRowOffersNoPremium() {
        let recording = acceptedRecordings(1)[0]
        let row = RecordingRowContent(
            recording: recording, file: held, uploadLimits: nil, tuneTitle: nil,
            playing: .from([deleted(recording)], limit: nil))
        #expect(row.tap == .play)
    }

    /// The row alone says it is locked, whether or not this device holds the audio. Its slot keeps
    /// its name, and the recording the player holds is not locked.
    @MainActor
    @Test(arguments: [true, false]) func onlyALockedRowSaysLocked(downloaded: Bool) {
        let names = { (loaded: Bool, playing: PlayingRecordings) in
            let row = RecordingRowContent(
                recording: recording, file: downloaded ? held : nil, uploadLimits: nil, tuneTitle: nil,
                loaded: loaded, playing: playing)
            #expect(row.notice == nil)
            return MediaRow(recording: row, open: {}, perform: { _ in }, onRetry: { _ in }).controlNames
        }
        let plays = names(false, .unknown)
        let locked = names(false, .none)
        #expect(locked[0].hasSuffix(", \(RecordingLabels.locked)"))
        #expect(locked[0].contains(RecordingText.overFreeLimit))
        #expect(Array(locked.dropFirst()) == Array(plays.dropFirst()))
        #expect(names(true, .none.keeping(loaded: recording.id)) == names(true, .unknown))
    }

    @Test func aFreePlanStillDownloadsFromATap() {
        let row = RecordingRowContent(
            recording: recording, file: nil, uploadLimits: nil, tuneTitle: nil, playing: .none)
        #expect(row.isDimmed == false)
        #expect(row.tap == .download)
        #expect(row.actionLabel == RecordingRowContent.download)
        let busy = RecordingRowContent(
            recording: recording, file: nil, uploadLimits: nil, tuneTitle: nil, downloading: true,
            playing: .none)
        #expect(busy.glyph == .downloading)
        #expect(busy.isDimmed == false)
    }

    @Test func aStuckUploadStillRetriesOnAFreePlan() {
        let stuck = RecordingFile(id: "r1", localState: .failedUpload)
        let pending = Recording(id: "r1", tuneID: nil, source: "microphone", addedAt: noon, state: "pending")
        let row = RecordingRowContent(
            recording: pending, file: stuck, uploadLimits: nil, tuneTitle: nil, playing: .none)
        #expect(row.tap == .retry(.upload))
    }

    @Test func aPlanThatPlaysLeavesTheRowAsItWas() {
        let row = RecordingRowContent(
            recording: recording, file: held, uploadLimits: nil, tuneTitle: nil)
        #expect(row.isDimmed == false)
        #expect(row.tap == .play)
    }
}

struct RecordingSuggestionsTests {
    private func placed(
        _ id: String, _ name: String?, minutes: Int64, lat: Double = 36.66, lon: Double = -80.92,
        accuracyM: Int? = nil, deleted: Bool = false
    ) -> Recording {
        var recording = Recording(
            id: id, tuneID: nil, source: "microphone", addedAt: later(minutes * 60_000), state: "ready",
            placeName: name, placeLat: lat, placeLon: lon, placeAccuracyM: accuracyM)
        if deleted { recording.deletedAt = noon }
        return recording
    }

    private func sourced(_ id: String, _ source: String?, minutes: Int64, deleted: Bool = false) -> Recording {
        var recording = Recording(
            id: id, updatedAt: later(minutes * 60_000), tuneID: nil, source: "microphone", addedAt: noon,
            sourceName: source)
        if deleted { recording.deletedAt = noon }
        return recording
    }

    @Test func listsEachPlaceOnceMostRecentlyAddedFirstWithoutAccuracy() {
        let recordings = [
            placed("a", "Galax, VA", minutes: 1, accuracyM: 12),
            placed("b", "Mount Airy, NC", minutes: 3, lat: 36.5, lon: -80.6),
            placed("c", "Galax, VA", minutes: 2),
        ]
        #expect(
            RecordingSuggestions.recentPlaces(recordings) == [
                RecordingPlace(name: "Mount Airy, NC", coordinate: Coordinate(lat: 36.5, lon: -80.6)),
                RecordingPlace(name: "Galax, VA", coordinate: Coordinate(lat: 36.66, lon: -80.92)),
            ])
    }

    @Test func keepsOneNameAtTwoSpotsApart() {
        let recordings = [
            placed("a", "Springfield, IL", minutes: 1, lat: 39.8),
            placed("b", "Springfield, MO", minutes: 2, lat: 37.2),
            placed("c", "Springfield, IL", minutes: 3, lat: 37.2),
        ]
        let places = RecordingSuggestions.recentPlaces(recordings)
        #expect(places.map(\.name) == ["Springfield, IL", "Springfield, MO", "Springfield, IL"])
        #expect(places.map(\.coordinate.lat) == [37.2, 37.2, 39.8])
    }

    @Test func skipsUnnamedAndDeletedButKeepsEveryLiveRecordingsPlace() {
        let recordings = [
            placed("a", nil, minutes: 4),
            placed("b", "Floyd, VA", minutes: 3, deleted: true),
            placed("c", "Hillsville, VA", minutes: 2),
            placed("d", "Galax, VA", minutes: 1),
        ]
        #expect(RecordingSuggestions.recentPlaces(recordings).map(\.name) == ["Hillsville, VA", "Galax, VA"])
    }

    @Test func listsEachSourceOnceMostRecentlyEditedFirst() {
        let recordings = [
            sourced("a", "slippery-hill", minutes: 1), sourced("b", " Slippery-Hill ", minutes: 4),
            sourced("c", "Field Recorders' Collective", minutes: 3), sourced("d", "  ", minutes: 5),
            sourced("e", nil, minutes: 6), sourced("f", "Library of Congress", minutes: 7, deleted: true),
        ]
        #expect(
            RecordingSuggestions.sources(recordings, excluding: "e")
                == ["Slippery-Hill", "Field Recorders' Collective"])
    }

    @Test func leavesOutTheEditedRecordingsOwnSource() {
        let recordings = [
            sourced("own", "Library of Congress", minutes: 2), sourced("other", "Slippery-Hill", minutes: 1),
        ]
        #expect(RecordingSuggestions.sources(recordings, excluding: "own") == ["Slippery-Hill"])
    }
}
