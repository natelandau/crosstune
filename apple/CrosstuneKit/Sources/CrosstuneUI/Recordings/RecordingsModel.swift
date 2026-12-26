import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneRecording
import CrosstuneShare
import CrosstuneStore
import CrosstuneSync
import Foundation
import GRDB
import Observation
import os

/// A live recording with what its row needs: its local file and the tune it is filed under.
public struct RecordingView: Identifiable, Hashable, Sendable {
    public let recording: Recording
    public let file: RecordingFile?
    /// The recording's tune while it still exists. Nil files the recording as unfiled, even when
    /// its `tuneID` still names a tune deleted elsewhere.
    public let tuneID: String?
    public let tuneTitle: String?
    /// The location's name to show: its saved location's while that is live, else the recording's own.
    public let shownPlace: String?
    /// Whether a piece split from the recording still plays from its audio, which holds Delete.
    public let holdsSplitAudio: Bool

    public var id: String { recording.id }

    public init(
        recording: Recording, file: RecordingFile?, tuneID: String?, tuneTitle: String?, shownPlace: String? = nil,
        holdsSplitAudio: Bool = false
    ) {
        self.holdsSplitAudio = holdsSplitAudio
        self.shownPlace = shownPlace ?? recording.placeName
        self.recording = recording
        self.file = file
        self.tuneID = tuneID
        self.tuneTitle = tuneTitle
    }
}

/// What a capture recovery could not save shows in its row. The row answers a tap by asking to
/// delete it, since there is nothing else to do with it.
public struct UnfinishedCaptureRowContent: Hashable, Sendable {
    public static let note = "This recording could not be recovered."

    public let title: String
    /// What a tap on the row does, spoken before its title.
    public let actionLabel = RecordingRowActions.delete

    public init(capture: RecordingFile, locale: Locale = .current, timeZone: TimeZone = .current) {
        let started = RecordingText.recordedDate(
            capture.recordedAt ?? capture.updatedAt, precision: .time, locale: locale, timeZone: timeZone)
        title = "\(RecordingText.recording), \(started)"
    }
}

/// Everything the recordings screen reads from the store in one go.
struct RecordingsSnapshot: Equatable, Sendable {
    var views: [RecordingView]
    /// The views in the same order, with what the list sorts and searches by worked out.
    var recordings: [ArrangeableRecording]
    /// The values each filter offers, from every live recording.
    var filterChoices: RecordingFilterChoices
    /// Captures an earlier run left that recovery could not save, newest first.
    var unfinished: [RecordingFile]
    /// Every saved location, deleted ones included.
    var savedPlaces: [SavedPlace]
    /// Whether any live recording has a place on the map.
    var hasPlaces: Bool
}

/// The recordings screen's settings from the store's meta, read apart from the recordings so a
/// meta write never refetches every recording.
struct RecordingsSettings: Equatable, Sendable {
    var storage: StorageUsage?
    var filters: RecordingsFilters
    /// The instruments the musician plays, which each have a tuning filter.
    var instruments: Set<String>
}

/// The recordings screen's state: every live recording, captures left unfinished, the account's
/// storage, and the writes the screen makes. One model lives as long as the signed-in shell, so
/// the query lasts the app session, as the catalog's does.
@MainActor
@Observable
public final class RecordingsModel {
    nonisolated public static let deleteTitle = "Delete this recording?"
    nonisolated public static let deleteUnsyncedNote = "It has not been uploaded, so this cannot be undone."
    nonisolated public static let deleteSyncedNote = "It is removed from every device."

    /// Why the last write failed, until the next one.
    public private(set) var failure: String?
    /// Filters set here, shown before the store reports them back.
    private var chosen: RecordingsFilters?
    /// What the search box holds.
    public var query = ""

    private let store: CrosstuneStore
    private let analytics: AnalyticsClient
    /// How many more recordings the plan takes; nil takes every one.
    private let places: RecordingPlaces?
    private let recordings: LiveQuery<RecordingsSnapshot?>
    private let settings: LiveQuery<RecordingsSettings?>
    @ObservationIgnored private var arranged: (key: ArrangementKey, arrangement: RecordingArrangement)?
    /// The last arrangement narrowed to one place.
    @ObservationIgnored private var narrowed:
        (whole: RecordingArrangement, recordingIDs: [String], arrangement: RecordingArrangement)?
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "recordings")

    init(store: CrosstuneStore, analytics: AnalyticsClient = .noop, places: RecordingPlaces? = nil) {
        self.store = store
        self.places = places
        self.analytics = analytics
        recordings = LiveQuery(store, initial: nil, fetch: Self.fetch)
        let settingsRow = settingsID(clerkUserID: store.userID)
        settings = LiveQuery(store, initial: nil) { try Self.fetchSettings($0, settingsRow: settingsRow) }
    }

    /// The recordings once the settings are read too, so the list never shows unfiltered first.
    private var snapshot: RecordingsSnapshot? {
        settings.value == nil ? nil : recordings.value
    }

    /// The live recording `id`, filtered out or not.
    func view(_ id: String) -> RecordingView? {
        snapshot?.views.first { $0.id == id }
    }

    /// What an arrangement was worked out from.
    private struct ArrangementKey: Equatable {
        let recordings: [ArrangeableRecording]
        let filters: RecordingsFilters
        let query: String
        let sort: RecordingSortChoice
    }

    /// The recordings the filters let through in the chosen order, narrowed by ``query``. Nil
    /// until the store is read, so an unread store never shows as having no recordings. Worked out
    /// again only when the recordings, the filters, the query, or the order changes.
    public func arrangement(_ sort: RecordingSortChoice) -> RecordingArrangement? {
        guard let recordings = snapshot?.recordings else { return nil }
        let key = ArrangementKey(recordings: recordings, filters: filters, query: query, sort: sort)
        if let arranged, arranged.key == key { return arranged.arrangement }
        let arrangement = RecordingArrangement.arrange(shown(recordings), choice: sort, query: query)
        arranged = (key, arrangement)
        return arrangement
    }

    /// The recordings of `arrangement` made at `place`, as the list shows them. Worked out again only
    /// when either changes.
    func arrangement(_ arrangement: RecordingArrangement, in place: PlaceOfRecordings) -> RecordingArrangement {
        if let narrowed, narrowed.recordingIDs == place.recordingIDs, narrowed.whole == arrangement {
            return narrowed.arrangement
        }
        let atPlace = arrangement.narrowed(to: Set(place.recordingIDs))
        narrowed = (arrangement, place.recordingIDs, atPlace)
        return atPlace
    }

    /// The list header's count of what `arrangement` shows, out of every live recording whatever
    /// the filters or query. A limited account's whole list counts against the limit instead.
    func countLabel(_ arrangement: RecordingArrangement, playing: PlayingRecordings) -> String {
        let total = snapshot?.views.count ?? 0
        if arrangement.count == total, let count = PlanText.limitCount(playing, within: PlanText.freeCount) {
            return count
        }
        return RecordingsListText.countLabel(visible: arrangement.count, total: total)
    }

    /// Whether the store is read, so what the model says of the recordings is true.
    var isRead: Bool { snapshot != nil }

    /// Whether the store holds no live recordings at all, whatever the filters or query. False
    /// until the store is read.
    public var hasNoRecordings: Bool {
        snapshot?.views.isEmpty ?? false
    }

    /// The filters the list shows by, without any for an instrument the musician does not play.
    public var filters: RecordingsFilters {
        (chosen ?? settings.value?.filters ?? .none).clearingHidden(instruments: instruments)
    }

    /// The fields the filter sheet offers.
    var filterFields: [RecordingsFilterField] { RecordingsFilterField.visible(instruments: instruments) }

    /// The instruments the musician plays, which decide the tuning filters and their names.
    var instruments: Set<String> { settings.value?.instruments ?? [] }

    /// The values each filter offers, from every live recording.
    public var filterChoices: RecordingFilterChoices { snapshot?.filterChoices ?? .none }

    /// Every saved location, deleted ones included, for the map's places.
    var savedPlaces: [SavedPlace] { snapshot?.savedPlaces ?? [] }

    /// Whether any live recording has a place on the map, whatever the filters or query.
    var hasPlaces: Bool { snapshot?.hasPlaces ?? false }

    /// How many filters are set.
    public var filterCount: Int { filters.setCount }

    /// Whether the screen shows its Filters control: once the store is read, while a recording
    /// exists or a filter is set, so a set filter keeps its way back to Any.
    var showsFilters: Bool {
        guard let views = snapshot?.views else { return false }
        return filterCount > 0 || !views.isEmpty
    }

    /// Whether the captures never saved show. They hold no label or tune for a search to match,
    /// so a query hides them. They hold no details either, so they pass a filter as a recording
    /// with every field empty does: shown under Any and Not Set, hidden by a picked value.
    public var showsUnfinished: Bool {
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return !searching && filters.passesEmpty && !unfinished.isEmpty
    }

    /// Whether recordings or unsaved captures exist but the filters, the search, or both leave
    /// nothing on screen.
    public func showsNothingMatches(_ arrangement: RecordingArrangement?) -> Bool {
        guard let arrangement, !(hasNoRecordings && unfinished.isEmpty) else { return false }
        return arrangement.isEmpty && !showsUnfinished
    }

    private func shown(_ recordings: [ArrangeableRecording]) -> [ArrangeableRecording] {
        let filters = filters
        guard filters.setCount > 0 else { return recordings }
        let matches = filters.matcher()
        return recordings.filter { matches($0.view) }
    }

    /// Lists every recording again, whatever the filters.
    public func resetFilters() async {
        await saveFilters(.none)
    }

    /// Sets one filter and keeps every filter on this device.
    public func setFilter(_ field: RecordingsFilterField, to pick: RecordingsFilterPick) async {
        var next = filters
        next[field] = pick
        await saveFilters(next)
    }

    private func saveFilters(_ next: RecordingsFilters) async {
        let previous = chosen
        chosen = next
        failure = nil
        do {
            try await store.setMeta(.recordingsFilters, to: next)
        } catch {
            chosen = previous
            report(error)
        }
    }

    /// Captures recovery could not save. A capture this app is recording right now is not one.
    public var unfinished: [RecordingFile] {
        (snapshot?.unfinished ?? []).filter { !Recorder.isRecording($0.id) }
    }

    /// The server's per-file upload caps, nil until it has reported them.
    public var uploadLimits: StorageUsage? { settings.value?.storage }

    /// The account's storage measured against the plan's quota when the plan is known, nil until
    /// there is a quota to measure against.
    public func storage(plan: Plan) -> StorageUsage? {
        guard let usage = settings.value?.storage?.measured(against: plan), usage.quotaBytes > 0 else { return nil }
        return usage
    }

    /// What a delete costs: a recording the server has never seen exists only on this device.
    nonisolated public static func deleteMessage(_ view: RecordingView) -> String {
        existsOnlyHere(view) ? deleteUnsyncedNote : deleteSyncedNote
    }

    /// Whether the server has never seen the recording, so a delete cannot be undone.
    nonisolated static func existsOnlyHere(_ view: RecordingView) -> Bool {
        view.recording.state == "pending_upload" && (view.file?.localState.isNotUploaded ?? false)
    }

    nonisolated static func fetch(_ db: Database) throws -> RecordingsSnapshot {
        let files = try RecordingFile.fetchAll(db)
        let savedPlaces = try SavedPlace.fetchAll(db)
        let views = try fetchViews(db, files: files, savedPlaces: savedPlaces)
        let unfinished = files.filter { $0.localState == .capturing }
            .sorted { ($0.recordedAt?.milliseconds ?? 0) > ($1.recordedAt?.milliseconds ?? 0) }
        return RecordingsSnapshot(
            views: views, recordings: views.map(ArrangeableRecording.init),
            filterChoices: RecordingFilterChoices(views), unfinished: unfinished, savedPlaces: savedPlaces,
            hasPlaces: hasPlacesOfRecordings(views, saved: savedPlaces))
    }

    /// Every recording not deleted, with its file, tune, and place, for a list that sorts and
    /// searches the views itself.
    nonisolated static func fetchViews(_ db: Database) throws -> [RecordingView] {
        try fetchViews(db, files: RecordingFile.fetchAll(db), savedPlaces: SavedPlace.fetchAll(db))
    }

    nonisolated private static func fetchViews(
        _ db: Database, files: [RecordingFile], savedPlaces: [SavedPlace]
    ) throws -> [RecordingView] {
        let live = try Recording.filter(Recording.CodingKeys.deletedAt == nil).fetchAll(db)
        let filesByID = Dictionary(files.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tuneIDs = Set(live.compactMap(\.tuneID))
        let tunes = try Tune.fetchAll(db, keys: tuneIDs).filter { $0.deletedAt == nil }
        let places = Dictionary(savedPlaces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let titles = Dictionary(tunes.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let waiting = RecordingLimits.waitingParentIDs(in: live)
        return live.map { recording in
            let tuneID = recording.tuneID.flatMap { titles[$0] == nil ? nil : $0 }
            return RecordingView(
                recording: recording, file: filesByID[recording.id], tuneID: tuneID,
                tuneTitle: tuneID.flatMap { titles[$0] }, shownPlace: shownPlaceName(recording, places: places),
                holdsSplitAudio: RecordingLimits.holdsSplitAudio(recording, waitingParentIDs: waiting))
        }
    }

    nonisolated static func fetchSettings(_ db: Database, settingsRow: String) throws -> RecordingsSettings {
        let row = try StoredSettings.liveRow(db, settingsRow: settingsRow)
        return RecordingsSettings(
            storage: try? MetaKey.storage.value(in: db, as: StorageUsage.self),
            // Unreadable filters read as none, so a damaged setting never blanks the screen.
            filters: (try? MetaKey.recordingsFilters.value(in: db, as: RecordingsFilters.self)) ?? .none,
            instruments: Set(row?.instruments ?? []))
    }

    /// Deletes a recording and its audio on this device.
    public func delete(_ recordingID: String) async {
        let recording = view(recordingID)?.recording
        let deleted = await run { commands in try await commands.deleteRecording(recordingID) }
        if deleted, let recording { analytics.recordingDeleted(recording) }
    }

    /// Throws away a capture recovery could not save.
    public func discard(_ capture: RecordingFile) async {
        let store = store
        await run { _ in try await Recorder.discardUnfinishedCapture(capture.id, in: store) }
    }

    /// Adds audio files picked or dropped from the device as unfiled recordings, each in turn,
    /// so one refusal never costs the rest of the batch. Keeps the first refusal, named for its
    /// file when there were several, and how many files the plan had no room left for.
    public func importAudio(from urls: [URL]) async {
        failure = nil
        var refusal: String?
        var notAdded: String?
        var added: [AudioFormat: Int] = [:]
        var addedIDs: [String] = []
        for (index, url) in urls.enumerated() {
            // Read for each file, since a file refused above took no place and a sync can fill one.
            if let playing = await places?.current(), playing.room == 0, let limit = playing.limit {
                notAdded = PlanText.notAdded(urls.count - index, limit)
                break
            }
            do {
                addedIDs.append(try await RecordingImport.add(url, to: store, tuneID: nil))
                added[AudioFormat(pathExtension: url.pathExtension), default: 0] += 1
            } catch {
                Self.logger.warning("An audio import failed: \(error)")
                let message = failureMessage(error)
                refusal =
                    refusal ?? (urls.count > 1 ? AudioFileCheck.refused(url.lastPathComponent, message) : message)
            }
        }
        let problems = [refusal, notAdded].compactMap(\.self)
        if !problems.isEmpty { failure = problems.joined(separator: " ") }
        for format in AudioFormat.allCases {
            if let count = added[format] {
                analytics.send(.audioImported(fileCount: count, format: format, via: .files))
            }
        }
        await places?.saved(addedIDs)
    }

    /// Shows the first of the files shared from other apps that were refused, as an import names
    /// a refused file.
    public func sharedFilesRefused(_ refusals: [SharedFileRefusal]) {
        guard let first = refusals.first else { return }
        failure = AudioFileCheck.refused(first.fileName, first.message)
    }

    /// Drops a failure the musician has left the screen without dismissing, so it is not
    /// waiting when they return.
    public func clearFailure() {
        failure = nil
    }

    /// Keeps the failure of a write made elsewhere on this screen, such as a Retry.
    public func report(_ error: any Error) {
        Self.logger.warning("A recordings write failed: \(error)")
        failure = failureMessage(error)
    }

    /// Runs a write the screen started, keeping its failure's message to show.
    /// - Returns: Whether the write landed.
    @discardableResult
    public func run(_ write: (CrosstuneCommands.Commands) async throws -> Void) async -> Bool {
        failure = nil
        do {
            try await write(CrosstuneCommands.Commands(store: store))
            return true
        } catch {
            report(error)
            return false
        }
    }
}
