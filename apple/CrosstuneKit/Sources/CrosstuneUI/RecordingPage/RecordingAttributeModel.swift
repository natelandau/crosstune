import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import Observation
import os

/// The writes a recording page's rows make, one field at a time. Each reads the recording as
/// stored, writes only a value that differs from it, and reports the change once it lands. A
/// blank name, key, source, link, or notes clears the field. The page's title never sends a
/// blank name: an emptied title restores the stored one instead. An editor's write returns whether
/// the recording then holds the value.
@MainActor
@Observable
final class RecordingAttributeModel {
    /// A filing under a tune started from the tune picker, which fails after the tune is made.
    nonisolated static let filingFailed = "The recording could not be added to this tune."

    /// Where a failed write reports: under the title, under the details box, or under the Notes
    /// field alone.
    enum Place: Hashable, Sendable {
        /// Under the page's title, a rename's, which shows on every tab.
        case title
        /// Under the details box: the tune, the date, the players, the key, the source, or the
        /// location.
        case details
        /// Under the Notes field, so a notes write at typing speed never clears another failure.
        case notes
    }

    let recordingID: String
    /// Why the last rename did not land, cleared by the next.
    private var titleFailure: String?
    /// Why the last write under the details box did not land, cleared by the next write there.
    private var detailsFailure: String?
    /// Why the last notes write did not land, cleared by the next notes write.
    private var notesWriteFailure: String?

    @ObservationIgnored private let store: CrosstuneStore
    @ObservationIgnored private let analytics: AnalyticsClient
    @ObservationIgnored private let now: () -> Timestamp
    /// The notes typed since the running notes write began, which the write saves next. Later
    /// typing replaces it, so only the newest text is ever saved.
    @ObservationIgnored private var pendingNotes: String?
    /// The notes write under way, which saves the pending notes until none are left.
    @ObservationIgnored private var notesWrite: Task<Void, Never>?
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "recording-attributes")

    /// `now` decides which dates are still to come.
    init(
        store: CrosstuneStore, recordingID: String, analytics: AnalyticsClient,
        now: @escaping () -> Timestamp = { .now }
    ) {
        self.store = store
        self.recordingID = recordingID
        self.analytics = analytics
        self.now = now
    }

    /// Why the last write at `place` did not land, or nil.
    func failure(at place: Place) -> String? {
        switch place {
        case .title: titleFailure
        case .details: detailsFailure
        case .notes: notesWriteFailure
        }
    }

    /// Sets the failure at `place` only when it changes, so a notes write at typing speed does not
    /// redraw what reads either failure.
    private func setFailure(_ failure: String?, at place: Place) {
        switch place {
        case .title: if titleFailure != failure { titleFailure = failure }
        case .details: if detailsFailure != failure { detailsFailure = failure }
        case .notes: if notesWriteFailure != failure { notesWriteFailure = failure }
        }
    }

    func rename(_ name: String) async {
        let label = name.nilIfBlank
        await write(
            at: .title,
            when: { $0.label != label },
            { writer, id, time in try writer.updateRecording(id, label: .value(label), at: time) },
            reported: { analytics, before in analytics.recordingRenamed(before) })
    }

    /// Files the recording under `tuneID`, or takes it out of its tune with nil.
    func file(_ tuneID: String?) async {
        await write(
            when: { $0.tuneID != tuneID },
            { writer, id, time in try writer.updateRecording(id, tuneID: .value(tuneID), at: time) },
            reported: { analytics, before in
                if let tuneID {
                    analytics.recordingFiled(before, under: tuneID)
                } else {
                    analytics.recordingUnfiled(before)
                }
            })
    }

    /// Makes a tune by `title` alone and files the recording under it. A filing refused once the
    /// tune is made says so here, and the tune stays.
    func fileUnderNewTune(_ title: String) async {
        setFailure(nil, at: .details)
        do {
            let created = try await Commands(store: store).createTitleOnly(
                title: title, source: .recording, recordingID: recordingID, analytics: analytics)
            if created.filingError != nil { setFailure(Self.filingFailed, at: .details) }
        } catch {
            fail(error)
        }
    }

    @discardableResult
    func setPlayerNames(_ names: [String]) async -> Bool {
        await write(
            when: { $0.playerNames != names },
            { writer, id, time in try writer.updateRecording(id, playerNames: .value(names), at: time) },
            reported: { analytics, before in analytics.recordingDetailsEdited(before, fields: [.players]) })
    }

    /// Sets the key and its mode, or clears either with an empty one. A change to either reports
    /// the key, as its row shows them together.
    @discardableResult
    func setKey(_ draft: RecordingKeyDraft) async -> Bool {
        let key = draft.key.nilIfBlank
        let mode = draft.mode.nilIfBlank
        return await write(
            when: { $0.key != key || $0.mode != mode },
            { writer, id, time in try writer.updateRecording(id, key: .value(key), mode: .value(mode), at: time) },
            reported: { analytics, before in analytics.recordingDetailsEdited(before, fields: [.key]) })
    }

    /// Sets one instrument's tuning, capo, or both, leaving the fields `change` keeps.
    @discardableResult
    func setTuning(_ change: TuningChange) async -> Bool {
        await write(
            when: {
                let entry = tuningEntry($0.tunings, instrument: change.instrument)
                return change.tuning.resolved(from: entry.tuning) != entry.tuning
                    || change.capo.resolved(from: entry.capo) != entry.capo
            },
            { writer, id, time in try writer.updateRecordingTuning(id, change, at: time) },
            reported: { analytics, before in analytics.recordingDetailsEdited(before, fields: [.tunings]) })
    }

    /// Sets the source and its link together, as the Source editor saves them, reporting each
    /// that changed.
    @discardableResult
    func setSource(_ source: RecordingSourceDraft) async -> Bool {
        let name = source.name.nilIfBlank
        let link = source.link.nilIfBlank
        func changed(_ recording: Recording) -> [RecordingDetailField] {
            (recording.sourceName != name ? [.source] : []) + (recording.sourceURL != link ? [.sourceLink] : [])
        }
        return await write(
            when: { !changed($0).isEmpty },
            { writer, id, time in
                try writer.updateRecording(id, sourceName: .value(name), sourceURL: .value(link), at: time)
            },
            reported: { analytics, before in analytics.recordingDetailsEdited(before, fields: changed(before)) })
    }

    /// Reports a rename made in the Players editor, which renames names but writes no recording
    /// of its own.
    func reportRename(_ scope: NameRenameScope) {
        analytics.send(.nameRenamed(scope: scope, field: .players))
    }

    /// Saves `notes` when they differ from the stored notes, checked in the same transaction as
    /// the write so no read goes before it.
    func setNotes(_ notes: String) async {
        setFailure(nil, at: .notes)
        let value = notes.nilIfBlank
        let id = recordingID
        let time = now()
        do {
            try await store.write { writer in
                // A deleted recording takes no notes, as no other field writes to one.
                guard let stored = try Recording.fetchOne(writer.db, key: id), stored.deletedAt == nil,
                    stored.notes != value
                else { return }
                try writer.updateRecording(id, notes: .value(value), at: time)
            }
        } catch {
            fail(error, at: .notes)
        }
    }

    /// Waits until every note typed so far is saved.
    func settleNotesWrites() async {
        while let notesWrite { await notesWrite.value }
    }

    /// Writes the recorded date as `draft` resolves it. A draft left as it opened writes nothing,
    /// so a recording's exact time survives an editor opened and closed.
    @discardableResult
    func setRecorded(_ draft: RecordingDateDraft) async -> Bool {
        setFailure(nil, at: .details)
        let id = recordingID
        guard draft.isChanged else { return true }
        guard await read() != nil else { return false }
        let resolved: (at: Timestamp?, precision: RecordingPrecision?)
        do {
            resolved = try draft.resolved(now: now())
        } catch {
            setFailure(failureMessage(error), at: .details)
            return false
        }
        let time = now()
        do {
            try await store.write { writer in
                try writer.updateRecordingDate(id, recordedAt: resolved.at, precision: resolved.precision, at: time)
            }
            return true
        } catch {
            fail(error)
            return false
        }
    }

    /// Shows why a write made elsewhere for this recording, such as the location editor's, failed.
    func report(_ failure: String) {
        setFailure(failure, at: .details)
    }

    /// The recording as stored, nil once it is deleted, so nothing writes to a recording that is
    /// gone.
    private func read(failingAt place: Place = .details) async -> Recording? {
        let id = recordingID
        do {
            return try await store.read { db in
                try Recording.fetchOne(db, key: id).flatMap { $0.deletedAt == nil ? $0 : nil }
            }
        } catch {
            fail(error, at: place)
            return nil
        }
    }

    /// One write of the recording, made only when `changed` holds for it as stored, then reported
    /// with the recording as it was before. A failure shows at `place`. True when the recording then
    /// holds what `apply` writes.
    @discardableResult
    private func write(
        at place: Place = .details,
        when changed: (Recording) -> Bool,
        _ apply: @escaping @Sendable (StoreWriter, String, Timestamp) throws -> Void,
        reported: ((AnalyticsClient, Recording) -> Void)? = nil
    ) async -> Bool {
        setFailure(nil, at: place)
        guard let before = await read(failingAt: place) else { return false }
        guard changed(before) else { return true }
        let id = recordingID
        let time = now()
        do {
            try await store.write { writer in try apply(writer, id, time) }
            reported?(analytics, before)
            return true
        } catch {
            fail(error, at: place)
            return false
        }
    }

    private func fail(_ error: any Error, at place: Place = .details) {
        Self.logger.warning("A recording edit failed: \(error)")
        setFailure(failureMessage(error), at: place)
    }
}

extension RecordingAttributeModel: NotesFieldModel {
    var notesFailure: String? { failure(at: .notes) }

    /// Saves the notes as typed. One write runs at a time, and text typed during it waits as the
    /// one pending value, which newer typing replaces, so a burst of typing writes once or twice
    /// and the last text typed is always the one saved. Notes of this recording only: the model
    /// is bound to one recording, so a page that moves to another recording never writes the
    /// old field's text there.
    func writeNotes(_ notes: String) {
        pendingNotes = notes
        guard notesWrite == nil else { return }
        notesWrite = Task { [self] in
            while let next = pendingNotes {
                pendingNotes = nil
                await setNotes(next)
            }
            notesWrite = nil
        }
    }

    /// A recording's notes report no edit event, so the session has nothing to open or close.
    func noteEditing(began: Bool) {}
}
