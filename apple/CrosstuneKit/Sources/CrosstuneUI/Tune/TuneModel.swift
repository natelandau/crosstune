import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneSync
import Foundation
import GRDB
import Observation
import os

/// One attribute's change to a tune, applied to the form's values as the store holds them when the
/// write runs.
public typealias AttributePatch = @Sendable (inout TuneFormValues) -> Void

/// Queues the write of an attribute's change. The task's value is true when the change is stored.
typealias AttributeWriter = @MainActor (@escaping AttributePatch) -> Task<Bool, Never>

/// The tune screen's state: the live tune with its media and lists, and the writes the screen
/// makes against it.
@MainActor
@Observable
public final class TuneModel {
    /// The screen's progress with its tune.
    public enum Phase: Equatable {
        /// Nothing read yet, or a missing item waits for a sync, which the screen shows as
        /// silence.
        case loading
        case shown(TuneDetail)
        /// A confirmed delete is running, or has landed while the screen leaves. Holds the title,
        /// so the screen does not flash the tune as gone on its way out.
        case deleting(title: String)
        /// The tune is not in the catalog, or was deleted elsewhere.
        case gone

        var isShown: Bool {
            if case .shown = self { true } else { false }
        }
    }

    /// Where a failed write reports: beside the control that made it.
    public enum Place: Equatable, Sendable {
        /// Above the rows: an archive or delete.
        case screen
        /// Under the recordings and links.
        case media
        /// Under the lists.
        case lists
        /// Under the property buttons: a status, type, or tuning edit.
        case attributes
        /// In the Details section: an edit of one of its fields.
        case details
        /// Under the notes field.
        case notes

        /// Whether writes here keep their failure apart from every other place's: notes write at
        /// typing speed, and an attribute write must not clear another section's failure.
        var isField: Bool { self == .attributes || self == .details || self == .notes }
    }

    /// A failed write's message and where it shows.
    public struct Failure: Equatable, Sendable {
        public let message: String
        public let place: Place
    }

    public let tuneID: String
    /// Whether this is the page that opened as the tune was added, which offers its empty tunings
    /// under the title until the musician leaves it.
    let isNew: Bool
    /// The tune's scans and the writes the Scans section makes.
    public let scans: ScansModel
    /// The last write failure above the rows, under the media, or under the lists, cleared by the
    /// next write to any of those.
    public private(set) var failure: Failure?
    /// The offer to create an account the screen shows, set when a person with no account asks
    /// for something only an account can do. The screen clears it when the sheet closes.
    var accountOffer: AccountOffer?
    /// A request for focus to come back to the page as the Link Recording picker closes. The
    /// "+" menu ends it as it takes focus; otherwise it lapses.
    var linkRecordingFocus: LinkRecordingFocusRequest?
    /// The last attribute write's and notes write's failures, each cleared only by the next write to
    /// its own place.
    private var fieldFailures: [Place: String] = [:]

    private let store: CrosstuneStore
    private let analytics: AnalyticsClient
    private let detail: LiveQuery<TuneDetail??>
    /// The sync the screen waits for before it calls a missing tune gone.
    private let syncSinceOpen: SyncSinceOpen
    private var deletingTitle: String?
    /// The last attribute write or notes step queued. Each waits for the one before, so writes land in
    /// the order they were made and a notes session ends after its last keystroke has landed.
    private var attributeSteps: (@MainActor () async -> Void)?
    private var notesSessionOpen = false
    /// The stored notes when the open session began, or nil when they could not be read.
    private var notesAtSessionStart: String??
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "tune")

    init(
        store: CrosstuneStore, tuneID: String, isNew: Bool = false, analytics: AnalyticsClient = .noop,
        syncSinceOpen: SyncSinceOpen = SyncSinceOpen()
    ) {
        self.store = store
        self.syncSinceOpen = syncSinceOpen
        self.tuneID = tuneID
        self.isNew = isNew
        self.analytics = analytics
        let settingsRow = settingsID(clerkUserID: store.userID)
        detail = LiveQuery(store, initial: nil) { db in
            .some(try TuneDetail.fetch(db, tuneID: tuneID, settingsID: settingsRow))
        }
        scans = ScansModel(store: store, tuneID: tuneID, analytics: analytics)
        let detail = detail
        syncSinceOpen.follow { detail.value.map { $0 != nil } }
    }

    public var phase: Phase {
        if let deletingTitle { return .deleting(title: deletingTitle) }
        switch detail.value {
        case nil: return .loading
        case .some(nil): return syncSinceOpen.presence(foundLocally: false) == .gone ? .gone : .loading
        case .some(.some(let detail)): return .shown(detail)
        }
    }

    /// True once the tune's read has failed, which leaves the phase loading for good.
    public var readFailed: Bool { detail.error != nil }

    /// The tune as last read, or nil while loading, deleting, or gone.
    public var shown: TuneDetail? {
        if case .shown(let detail) = phase { return detail }
        return nil
    }

    /// Archives the tune, or brings it back.
    public func setArchived(_ archived: Bool) async {
        guard let userTuneID = shown?.userTune.id else { return }
        let landed = await run(.screen) { try await $0.setArchived(userTuneID, archived: archived) }
        if landed { analytics.send(archived ? .tuneArchived(tuneID: tuneID) : .tuneUnarchived(tuneID: tuneID)) }
    }

    /// Deletes the tune with its links and list entries. Its recordings stay, unfiled, unless
    /// the musician chose `deleteRecordings`. True once the delete has landed, when the screen
    /// should leave.
    public func delete(deleteRecordings: Bool) async -> Bool {
        guard let title = shown?.tune.title, deletingTitle == nil else { return false }
        deletingTitle = title
        let deleted = await run(.screen) {
            try await Self.deleteTune(
                tuneID, deleteRecordings: deleteRecordings, commands: $0, store: store, analytics: analytics)
        }
        if !deleted { deletingTitle = nil }
        return deleted
    }

    /// Deletes the tune and reports it with what went along, counted before the delete.
    static func deleteTune(
        _ tuneID: String, deleteRecordings: Bool, commands: Commands, store: CrosstuneStore,
        analytics: AnalyticsClient
    ) async throws {
        let counts = await Result { try await store.read { db in try deletionCounts(db, tuneID: tuneID) } }
        try await commands.deleteTune(tuneID, deleteRecordings: deleteRecordings)
        if let event = deletedEvent(tuneID: tuneID, counts: counts, recordingsDeleted: deleteRecordings) {
            analytics.send(event)
        }
    }

    /// What a delete reaches: the tune's live recordings, links, and scans.
    typealias DeletionCounts = (recordings: Int, links: Int, scans: Int)

    /// The report of a landed delete, or nil when its counts were not read, since the plan
    /// requires them.
    static func deletedEvent(
        tuneID: String, counts: Result<DeletionCounts, any Error>, recordingsDeleted: Bool
    ) -> AnalyticsEvent? {
        switch counts {
        case .success(let counts):
            return .tuneDeleted(
                tuneID: tuneID, recordings: counts.recordings, links: counts.links, scans: counts.scans,
                recordingsDeleted: recordingsDeleted)
        case .failure(let error):
            logger.error("A deleted tune's counts were not read, so it is not reported: \(error)")
            return nil
        }
    }

    nonisolated private static func deletionCounts(_ db: Database, tuneID: String) throws -> DeletionCounts {
        (
            try Recording.filter(Recording.CodingKeys.tuneID == tuneID && Recording.CodingKeys.deletedAt == nil)
                .fetchCount(db),
            try RecordingLink.filter(
                RecordingLink.CodingKeys.tuneID == tuneID && RecordingLink.CodingKeys.deletedAt == nil
            ).fetchCount(db),
            try ScanRecord.filter(ScanRecord.CodingKeys.tuneID == tuneID && ScanRecord.CodingKeys.deletedAt == nil)
                .fetchCount(db)
        )
    }

    /// Takes the tune out of one list.
    public func removeFromList(itemID: String, listID: String) async {
        if await run(.lists, { try await $0.removeFromList(itemID) }) {
            analytics.send(.tunesRemovedFromList(listID: listID, count: 1))
        }
    }

    /// Removes one of the tune's links.
    public func removeLink(_ linkID: String) async {
        let link = shown?.links.first { $0.id == linkID }
        let removed = await run(.media) { try await $0.removeLink(linkID) }
        if removed, let link {
            analytics.send(.linkRemoved(service: LinkService(provider: link.provider), linkID: link.id))
        }
    }

    /// Saves a link's audio as one of the tune's recordings. Without an account the server
    /// cannot download it, so the account offer opens instead.
    func addRecordingFromLink(_ linkID: String, places: RecordingPlaces? = nil) async {
        guard !store.isDevice else {
            accountOffer = .saveArchiveRecording
            return
        }
        let source = shown?.links.first { $0.id == linkID }.flatMap { ArchiveSource(rawValue: $0.provider) }
        var recordingID: String?
        let saved = await run(.media) { recordingID = try await $0.addRecordingFromLink(linkID) }
        if saved, let source, let recordingID {
            analytics.send(.archiveRecordingSaved(source: source, recordingID: recordingID, tuneID: tuneID))
        }
        if let recordingID { await places?.saved([recordingID]) }
    }

    /// Takes one of the tune's recordings out of the tune and keeps it, unfiled. Only the
    /// Recordings screen and the recording's page delete a recording.
    public func removeFromTune(_ recording: Recording) async {
        var unfiled = false
        await run(.media) { commands in
            // A second press finds the recording already out of the tune, with nothing to report.
            let current = try await store.read { db in try Recording.fetchOne(db, key: recording.id) }
            if let current, current.deletedAt == nil, current.tuneID == nil { return }
            try await commands.updateRecording(recording.id, tuneID: .value(nil))
            unfiled = true
        }
        if unfiled { analytics.recordingUnfiled(recording) }
    }

    /// Takes a row off the tune once the musician confirms: a link is deleted, and a recording
    /// stays in Recordings, unfiled.
    func remove(_ row: TunePageRow) async {
        switch row {
        case .link(let link, _, _): await removeLink(link.id)
        case .recording(let entry, _, _): await removeFromTune(entry.recording)
        }
    }

    /// Reports a link followed out to its provider's own site.
    public func reportOpened(_ link: RecordingLink) {
        analytics.linkOpened(link)
    }

    /// Pins a recording or link as the one lists play first for this tune. The pin moves only to
    /// another row; nothing clears it. True when it landed.
    @discardableResult
    public func setPlaySource(_ pin: PlaySourcePin) async -> Bool {
        guard let userTuneID = shown?.userTune.id else { return false }
        return await run(.media) { try await $0.setPlaySource(userTuneID, to: pin) }
    }

    /// Runs something the screen starts but another part of the app owns, such as a recording's
    /// retry, reporting its failure under the media.
    /// True when it landed.
    @discardableResult
    public func runMediaAction(_ action: @MainActor () async throws -> Void) async -> Bool {
        await run(.media) { _ in try await action() }
    }

    /// Shows a write another part of the app made for this tune, and that failed once its own
    /// place to show it had gone, under the media.
    func reportMediaFailure(_ message: String) {
        failure = Failure(message: message, place: .media)
    }

    /// What a tap on the tune menu's Find recordings item does. Offline it does nothing, since the
    /// item shows its reason; a service's own search page opens through `open`, and why it could
    /// not shows under the media.
    public func chooseFindRecordings(
        _ entry: FindRecordingsEntry, tuneID: String, query: String, offline: Bool,
        search: FindRecordingsModel.Search?,
        openSheet: (@MainActor (_ tuneID: String, _ service: String?) -> Void)?,
        open: @MainActor (URL) -> Void
    ) async {
        guard !offline else { return }
        switch entry {
        case .sheet(let service): openSheet?(tuneID, service)
        case .searchPage(let provider):
            await runMediaAction {
                switch await FindRecordingsModel.searchPage(for: provider, query: query, search: search) {
                case .success(let url): open(url)
                case .failure(let reason): throw reason
                case nil: break
                }
            }
        }
    }

    /// Writes one attribute to this tune under the tune form's rules: a type fills an unset time
    /// signature, a title never empties, and only a whole learned-on date saves. Reports the
    /// fields it changed once it lands, leaving notes typed in an open session to that session.
    ///
    /// - Returns: The queued write, whose value is true when the change is stored.
    @discardableResult
    public func write(_ change: @escaping AttributePatch) -> Task<Bool, Never> {
        write(change, at: .attributes)
    }

    /// Writes one Details field, reporting a refusal in the Details section, which sits apart from
    /// the property buttons.
    ///
    /// - Returns: The queued write, whose value is true when the change is stored.
    @discardableResult
    public func writeDetail(_ change: @escaping AttributePatch) -> Task<Bool, Never> {
        write(change, at: .details)
    }

    /// Writes the notes as typed, reporting a refusal under the notes field.
    public func writeNotes(_ notes: String) {
        write({ $0.notes = notes }, at: .notes)
    }

    @discardableResult
    private func write(_ change: @escaping AttributePatch, at place: Place) -> Task<Bool, Never> {
        let tuneID = tuneID
        let inNotesSession = notesSessionOpen
        return enqueueAttributeStep { [self] in
            var landed: AttributeWrite?
            await run(place) { _ in
                landed = try await store.write { writer in
                    try Self.applyAttribute(writer, tuneID: tuneID, change: change)
                }
            }
            guard let landed else { return false }
            var after = landed.after
            if inNotesSession { after.notes = landed.before.notes }
            reportEdit(
                analytics: analytics, before: landed.before, after: after, storedTunings: landed.storedTunings,
                tuneID: tuneID)
            return true
        }
    }

    /// Opens or closes a notes editing session. Closing it reports the notes once, when they differ
    /// from where the session began.
    public func noteEditing(began: Bool) {
        guard began != notesSessionOpen else { return }
        notesSessionOpen = began
        let tuneID = tuneID
        enqueueAttributeStep { [self] in
            let notes = await storedNotes(tuneID)
            if began {
                notesAtSessionStart = notes
            } else if let notes, let start = notesAtSessionStart, notes != start {
                analytics.send(.tuneEdited(fieldsChanged: [.notes], tuneID: tuneID))
            }
        }
    }

    @discardableResult
    private func enqueueAttributeStep<Outcome: Sendable>(
        _ step: @escaping @MainActor () async -> Outcome
    ) -> Task<Outcome, Never> {
        let previous = attributeSteps
        let next = Task {
            await previous?()
            return await step()
        }
        attributeSteps = { _ = await next.value }
        return next
    }

    /// The tune's stored notes, or nil when they could not be read.
    private func storedNotes(_ tuneID: String) async -> String?? {
        do {
            return try await store.read { db in try UserTune.live(tuneID: tuneID, in: db)?.notes }
        } catch {
            Self.logger.warning("A tune's notes could not be read: \(error)")
            return nil
        }
    }

    /// A landed attribute write: the form's values before and after it, and the tunings it wrote over.
    private struct AttributeWrite: Sendable {
        let before: TuneFormValues
        let after: TuneFormValues
        let storedTunings: JSONObject
    }

    /// An attribute write the form's rules refuse, in the form's own words.
    private struct AttributeRefusal: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Reads the tune and applies `change` in the write's own transaction, so a keystroke or a
    /// sync pull that landed since the screen last read is never written over.
    nonisolated private static func applyAttribute(_ writer: StoreWriter, tuneID: String, change: AttributePatch) throws
        -> AttributeWrite
    {
        guard let tune = try Tune.fetchOne(writer.db, key: tuneID), tune.deletedAt == nil,
            let userTune = try UserTune.live(tuneID: tuneID, in: writer.db)
        else { throw CommandError.tuneNotFound }
        let before = TuneFormValues(tune: tune, userTune: userTune)
        var after = before
        change(&after)
        if after.tuneType != before.tuneType {
            after.setType(after.tuneType)
        }
        guard !after.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AttributeRefusal(message: TuneFormModel.titleRequired)
        }
        let patches = after.patches(from: before, storedTunings: tune.tunings)
        try writer.updateTuneEntry(
            tuneID: tuneID, userTuneID: userTune.id, tune: patches.tune, userTune: patches.userTune)
        return AttributeWrite(before: before, after: after, storedTunings: tune.tunings)
    }

    /// Runs a write, keeping its failure's message for the screen to show at `place`. True
    /// when it landed.
    @discardableResult
    private func run(_ place: Place, _ write: (Commands) async throws -> Void) async -> Bool {
        if place.isField { fieldFailures[place] = nil } else { failure = nil }
        do {
            try await write(Commands(store: store))
            return true
        } catch {
            Self.logger.warning("A tune screen write failed: \(error)")
            let message = failureMessage(error)
            if place.isField {
                fieldFailures[place] = message
            } else {
                failure = Failure(message: message, place: place)
            }
            return false
        }
    }

    /// The failure to show at `place`, if the last write failed there.
    public func failure(at place: Place) -> String? {
        if place.isField { return fieldFailures[place] }
        return failure?.place == place ? failure?.message : nil
    }
}

extension TuneModel {
    /// Starts Find recordings for the tune, as the Recordings add menu and the start card both
    /// do: the sheet, or a service's own search page.
    func findRecordings(
        _ entry: FindRecordingsEntry, for detail: TuneDetail, offline: Bool, search: FindRecordingsModel.Search?,
        openSheet: (@MainActor (_ tuneID: String, _ service: String?) -> Void)?,
        open: @escaping @MainActor (URL) -> Void
    ) {
        let tuneID = detail.tune.id
        let query = FindRecordingsSnapshot.prefill(detail.tune)
        Task {
            await chooseFindRecordings(
                entry, tuneID: tuneID, query: query, offline: offline, search: search, openSheet: openSheet, open: open)
        }
    }
}
