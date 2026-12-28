import CrosstuneVocabulary

/// A property value an event may carry. Every string comes from one of this module's own enums,
/// the vocabulary, or a row's ID, never from text the musician typed.
public enum AnalyticsValue: Sendable, Equatable {
    case string(String)
    case int(Int)
    case bool(Bool)
    case strings([String])
}

/// Something the musician did, named and shaped as `analytics/tracking-plan.json` says. The plan
/// is the contract every client is tested against, so a name or property key changes there
/// first. An ID is a row's own, and an optional one is left out when nil.
public enum AnalyticsEvent: Sendable, Equatable {
    /// A different user signed in, not a launch that restored the same one.
    case signedIn
    case signedOut
    case accountDeleted
    case accountDeletionStarted
    /// The confirmation closed without deleting.
    case accountDeletionCancelled
    /// This device's request created the account.
    case accountCreated
    /// The offer to create an account appeared at `place`.
    case accountOfferShown(place: AccountOfferPlace)
    /// The offer to create an account was answered at `place`. `dismissed` is a swipe or close
    /// without choosing, unlike `not_now`, a tap on Not now.
    case accountOfferAnswered(place: AccountOfferPlace, answer: AccountOfferAnswer)
    /// A page of the first-run walkthrough came on screen, on arrival or by paging either way.
    case walkthroughPageViewed(page: WalkthroughPageName)
    /// Skip was chosen on the walkthrough, on `page`, the page it left.
    case walkthroughSkipped(page: WalkthroughPageName)
    /// Sign in was chosen on the walkthrough, on `page`.
    case walkthroughSignInChosen(page: WalkthroughPageName)
    /// A one-time tip came on screen.
    case tipShown(tip: AppTipName)
    /// A one-time tip's close button was chosen.
    case tipClosed(tip: AppTipName)

    case tuneCreated(source: ActionSource, fieldsSet: [TuneField], tuneID: String)
    case tuneEdited(fieldsChanged: [TuneField], tuneID: String)
    case tuneStatusChanged(from: TuneStatus, to: TuneStatus, tuneID: String)
    case tuneArchived(tuneID: String)
    case tuneUnarchived(tuneID: String)
    /// What went with the tune, in buckets, and whether the musician chose to delete its
    /// recordings too.
    case tuneDeleted(tuneID: String, recordings: Int, links: Int, scans: Int, recordingsDeleted: Bool)
    /// `fieldsChanged` is nil for an action that writes no fields.
    case bulkEditApplied(action: BulkAction, count: Int, fieldsChanged: [TuneField]?, archived: Bool? = nil)

    case searchPerformed(resultCount: Int, createdTune: Bool)
    case catalogFiltered(filter: CatalogFilterKind)
    case catalogSorted(sort: CatalogSort)

    case lyricsOpened(tuneID: String)

    case listCreated(listID: String, count: Int)
    /// Never the name.
    case listRenamed(listID: String)
    case listDeleted(listID: String, count: Int)
    /// `source` is `.player` when the change comes from Up Next.
    case listReordered(listID: String, source: ActionSource? = nil)
    case tunesAddedToList(listID: String, count: Int)
    case tunesRemovedFromList(listID: String, count: Int, source: ActionSource? = nil)

    case importStarted(entry: ImportEntry)
    case importSourceChosen(source: ImportSourceKind)
    case importReadFailed(source: ImportSourceKind, reason: ImportReadFailure)
    /// The answer to the question that the import asks, not a change of the setting.
    case aiReadingAnswered(kind: AIReadingKind, allowed: Bool)
    case importReviewed(
        source: ImportSourceKind, reader: ImportReader, count: Int, duplicates: Int, hasWarnings: Bool)
    /// `added` is the tunes added; `merged` is the rows merged into tunes that the person already had;
    /// `skipped` is the rows not added, unchecked or with a blank title.
    case importCompleted(
        source: ImportSourceKind, reader: ImportReader, added: Int, merged: Int, skipped: Int, list: ImportList)

    case recordingStarted(source: ActionSource)
    case recordingPageOpened(recordingID: String, layout: RecordingPageLayout, source: ActionSource)
    case microphoneDenied(source: ActionSource)
    /// A recording saved with a tune is filed.
    case recordingSaved(seconds: Double, recordingID: String, tuneID: String?)
    case recordingDiscarded(seconds: Double)
    case audioImported(fileCount: Int, format: AudioFormat, via: AudioImportVia)
    case archiveRecordingSaved(source: ArchiveSource, recordingID: String, tuneID: String)
    case recordingFiled(from: FiledFrom, origin: RecordingOrigin, recordingID: String, tuneID: String)
    case recordingUnfiled(origin: RecordingOrigin, recordingID: String)
    /// Never the name.
    case recordingRenamed(origin: RecordingOrigin, recordingID: String)
    /// Never the values.
    case recordingDetailsEdited(fieldsChanged: [RecordingDetailField], origin: RecordingOrigin, recordingID: String)
    /// Never the name.
    case nameRenamed(scope: NameRenameScope, field: NameListField)
    /// Never the location itself.
    case recordingLocationSet(recordingID: String, method: LocationMethod, replaced: Bool)
    case recordingLocationCleared(recordingID: String)
    /// Never the name or the point.
    case savedLocationCreated(method: SavedLocationMethod)
    case savedLocationRenamed
    case savedLocationDeleted
    case savedLocationRecordingsMoved
    case locationOpenedInMaps
    case recordingsPlaceOpened(recordings: Int)
    case recordingDeleted(origin: RecordingOrigin, recordingID: String)
    case recordingTrimmed(recordingID: String)
    case recordingSplit(recordingID: String, pieceCount: Int, overLimit: Bool)

    case linkAdded(service: LinkService, via: LinkVia, linkID: String, tuneID: String)
    case linkRemoved(service: LinkService, linkID: String)
    case linkOpenedExternally(service: LinkService, linkID: String)
    case findRecordingsUsed(service: LinkService, resultCount: Int?)
    case appleMusicAuthorized(granted: Bool)

    case playbackEnded(PlaybackReport)
    case playlistStarted(shuffle: Bool, repeat: RepeatMode, count: Int, listID: String)
    /// The full player or the Now Playing panel opened.
    case playerOpened(presentation: PlayerPresentation, queue: PlaybackQueue, source: ActionSource)
    case upNextOpened(queue: PlaybackQueue)
    /// `count` is the tunes played.
    case playlistEnded(endedBy: QueueEnd, count: Int, listID: String)
    case shuffleChanged(shuffle: Bool, queue: PlaybackQueue)
    case repeatChanged(repeat: RepeatMode, queue: PlaybackQueue)
    case practiceEnded(PracticeReport)
    case loopSet(recordingID: String)
    case speedChanged(rate: Double, recordingID: String)
    case pitchChanged(semitones: Int, recordingID: String)
    case isolateChanged(effect: Vocabulary.IsolateEffect, usesStereo: Bool, usesFrequency: Bool, recordingID: String)

    case scanAdded(via: ScanVia, scanID: String, tuneID: String)
    case scanViewed(tuneID: String)
    case scanDeleted(scanID: String, tuneID: String)
    case scansReordered(tuneID: String)

    case settingChanged(SettingChange)
    /// Sent before sharing stops, so it is the last event a person sends.
    case usageSharingDisabled

    case storageLimitReached(bytesUsed: Int64)
    /// A saved recording filled the last place of the free plan.
    case recordingLimitReached
    case premiumOfferShown(reason: PremiumReason, action: PremiumAction)
    case purchaseStarted(period: PurchasePeriod, action: PremiumAction)
    case purchaseCompleted(period: PurchasePeriod, hasAccount: Bool)
    case purchaseFailed(period: PurchasePeriod, reason: PurchaseFailure)
    case purchaseRestored(outcome: RestoreOutcome)
    case uploadFailed(reason: FailureReason, origin: RecordingOrigin)
    case syncFailed(reason: FailureReason)

    case exportCompleted(format: ExportFormat)
    case exportFailed(format: ExportFormat, reason: FailureReason)
    case recordingExported(method: RecordingExportMethod, count: Int, fetched: Int, skipped: Int)

    public var name: String {
        switch self {
        case .signedIn: "signed_in"
        case .signedOut: "signed_out"
        case .accountDeleted: "account_deleted"
        case .accountDeletionStarted: "account_deletion_started"
        case .accountDeletionCancelled: "account_deletion_cancelled"
        case .accountCreated: "account_created"
        case .accountOfferShown: "account_offer_shown"
        case .accountOfferAnswered: "account_offer_answered"
        case .walkthroughPageViewed: "walkthrough_page_viewed"
        case .walkthroughSkipped: "walkthrough_skipped"
        case .walkthroughSignInChosen: "walkthrough_sign_in_chosen"
        case .tipShown: "tip_shown"
        case .tipClosed: "tip_closed"
        case .tuneCreated: "tune_created"
        case .tuneEdited: "tune_edited"
        case .tuneStatusChanged: "tune_status_changed"
        case .tuneArchived: "tune_archived"
        case .tuneUnarchived: "tune_unarchived"
        case .tuneDeleted: "tune_deleted"
        case .bulkEditApplied: "bulk_edit_applied"
        case .searchPerformed: "search_performed"
        case .catalogFiltered: "catalog_filtered"
        case .catalogSorted: "catalog_sorted"
        case .lyricsOpened: "lyrics_opened"
        case .listCreated: "list_created"
        case .listRenamed: "list_renamed"
        case .listDeleted: "list_deleted"
        case .listReordered: "list_reordered"
        case .tunesAddedToList: "tunes_added_to_list"
        case .tunesRemovedFromList: "tunes_removed_from_list"
        case .importStarted: "import_started"
        case .importSourceChosen: "import_source_chosen"
        case .importReadFailed: "import_read_failed"
        case .aiReadingAnswered: "ai_reading_answered"
        case .importReviewed: "import_reviewed"
        case .importCompleted: "import_completed"
        case .recordingStarted: "recording_started"
        case .recordingPageOpened: "recording_page_opened"
        case .microphoneDenied: "microphone_denied"
        case .recordingSaved: "recording_saved"
        case .recordingDiscarded: "recording_discarded"
        case .audioImported: "audio_imported"
        case .archiveRecordingSaved: "archive_recording_saved"
        case .recordingFiled: "recording_filed"
        case .recordingUnfiled: "recording_unfiled"
        case .recordingRenamed: "recording_renamed"
        case .recordingDetailsEdited: "recording_details_edited"
        case .nameRenamed: "name_renamed"
        case .recordingLocationSet: "recording_location_set"
        case .recordingLocationCleared: "recording_location_cleared"
        case .savedLocationCreated: "saved_location_created"
        case .savedLocationRenamed: "saved_location_renamed"
        case .savedLocationDeleted: "saved_location_deleted"
        case .savedLocationRecordingsMoved: "saved_location_recordings_moved"
        case .locationOpenedInMaps: "location_opened_in_maps"
        case .recordingsPlaceOpened: "recordings_place_opened"
        case .recordingDeleted: "recording_deleted"
        case .recordingTrimmed: "recording_trimmed"
        case .recordingSplit: "recording_split"
        case .linkAdded: "link_added"
        case .linkRemoved: "link_removed"
        case .linkOpenedExternally: "link_opened_externally"
        case .findRecordingsUsed: "find_recordings_used"
        case .appleMusicAuthorized: "apple_music_authorized"
        case .playbackEnded: "playback_ended"
        case .playlistStarted: "playlist_started"
        case .playerOpened: "player_opened"
        case .upNextOpened: "up_next_opened"
        case .playlistEnded: "playlist_ended"
        case .shuffleChanged: "shuffle_changed"
        case .repeatChanged: "repeat_changed"
        case .practiceEnded: "practice_ended"
        case .loopSet: "loop_set"
        case .speedChanged: "speed_changed"
        case .pitchChanged: "pitch_changed"
        case .isolateChanged: "isolate_changed"
        case .scanAdded: "scan_added"
        case .scanViewed: "scan_viewed"
        case .scanDeleted: "scan_deleted"
        case .scansReordered: "scans_reordered"
        case .settingChanged: "setting_changed"
        case .usageSharingDisabled: "usage_sharing_disabled"
        case .storageLimitReached: "storage_limit_reached"
        case .recordingLimitReached: "recording_limit_reached"
        case .premiumOfferShown: "premium_offer_shown"
        case .purchaseStarted: "purchase_started"
        case .purchaseCompleted: "purchase_completed"
        case .purchaseFailed: "purchase_failed"
        case .purchaseRestored: "purchase_restored"
        case .uploadFailed: "upload_failed"
        case .syncFailed: "sync_failed"
        case .exportCompleted: "export_completed"
        case .exportFailed: "export_failed"
        case .recordingExported: "recording_exported"
        }
    }

    public var properties: [String: AnalyticsValue] {
        switch self {
        case .signedIn, .signedOut, .accountDeleted, .accountDeletionStarted, .accountDeletionCancelled,
            .usageSharingDisabled, .savedLocationRenamed, .savedLocationDeleted, .savedLocationRecordingsMoved,
            .locationOpenedInMaps, .recordingLimitReached, .accountCreated:
            [:]
        case .accountOfferShown(let place):
            ["place": .string(place.rawValue)]
        case .accountOfferAnswered(let place, let answer):
            ["place": .string(place.rawValue), "answer": .string(answer.rawValue)]
        case .walkthroughPageViewed(let page), .walkthroughSkipped(let page), .walkthroughSignInChosen(let page):
            ["page": .string(page.rawValue)]
        case .tipShown(let tip), .tipClosed(let tip):
            ["tip": .string(tip.rawValue)]
        case .tuneCreated(let source, let fields, let tuneID):
            ["source": .string(source.rawValue), "fields_set": .fields(fields), "tune_id": .string(tuneID)]
        case .tuneEdited(let fields, let tuneID):
            ["fields_changed": .fields(fields), "tune_id": .string(tuneID)]
        case .tuneStatusChanged(let from, let to, let tuneID):
            ["from": .string(from.rawValue), "to": .string(to.rawValue), "tune_id": .string(tuneID)]
        case .tuneArchived(let tuneID), .tuneUnarchived(let tuneID), .lyricsOpened(let tuneID),
            .scanViewed(let tuneID), .scansReordered(let tuneID):
            ["tune_id": .string(tuneID)]
        case .tuneDeleted(let tuneID, let recordings, let links, let scans, let recordingsDeleted):
            [
                "tune_id": .string(tuneID), "recordings_count": .count(recordings), "links_count": .count(links),
                "scans_count": .count(scans), "recordings_deleted": .bool(recordingsDeleted),
            ]
        case .bulkEditApplied(let action, let count, let fields, let archived):
            ["action": .string(action.rawValue), "count_bucket": .count(count)]
                .adding("fields_changed", fields.map(AnalyticsValue.fields))
                .adding("archived", archived.map(AnalyticsValue.bool))
        case .searchPerformed(let resultCount, let createdTune):
            ["result_count_bucket": .count(resultCount), "created_tune": .bool(createdTune)]
        case .catalogFiltered(let filter):
            ["filter": .string(filter.rawValue)]
        case .catalogSorted(let sort):
            ["sort": .string(sort.rawValue)]
        case .listCreated(let listID, let count), .listDeleted(let listID, let count),
            .tunesAddedToList(let listID, let count):
            ["list_id": .string(listID), "count_bucket": .count(count)]
        case .tunesRemovedFromList(let listID, let count, let source):
            ["list_id": .string(listID), "count_bucket": .count(count)]
                .adding("source", source.map { AnalyticsValue.string($0.rawValue) })
        case .listRenamed(let listID):
            ["list_id": .string(listID)]
        case .listReordered(let listID, let source):
            ["list_id": .string(listID)].adding("source", source.map { AnalyticsValue.string($0.rawValue) })
        case .importStarted(let entry):
            ["entry": .string(entry.rawValue)]
        case .importSourceChosen(let source):
            ["import_source": .string(source.rawValue)]
        case .importReadFailed(let source, let reason):
            ["import_source": .string(source.rawValue), "reason": .string(reason.rawValue)]
        case .aiReadingAnswered(let kind, let allowed):
            ["kind": .string(kind.rawValue), "allowed": .bool(allowed)]
        case .importReviewed(let source, let reader, let count, let duplicates, let hasWarnings):
            [
                "import_source": .string(source.rawValue), "reader": .string(reader.rawValue),
                "count_bucket": .count(count), "duplicate_bucket": .count(duplicates),
                "has_warnings": .bool(hasWarnings),
            ]
        case .importCompleted(let source, let reader, let added, let merged, let skipped, let list):
            [
                "import_source": .string(source.rawValue), "reader": .string(reader.rawValue),
                "count_bucket": .count(added), "merged_bucket": .count(merged),
                "skipped_bucket": .count(skipped), "list": .string(list.rawValue),
            ]
        case .recordingStarted(let source), .microphoneDenied(let source):
            ["source": .string(source.rawValue)]
        case .recordingPageOpened(let recordingID, let layout, let source):
            [
                "recording_id": .string(recordingID), "layout": .string(layout.rawValue),
                "source": .string(source.rawValue),
            ]
        case .recordingSaved(let seconds, let recordingID, let tuneID):
            [
                "duration_bucket": .string(Bucket.duration(seconds: seconds)), "filed": .bool(tuneID != nil),
                "recording_id": .string(recordingID),
            ]
            .adding("tune_id", tuneID.map(AnalyticsValue.string))
        case .recordingDiscarded(let seconds):
            ["duration_bucket": .string(Bucket.duration(seconds: seconds))]
        case .audioImported(let fileCount, let format, let via):
            [
                "count_bucket": .count(fileCount), "format": .string(format.rawValue),
                "via": .string(via.rawValue),
            ]
        case .archiveRecordingSaved(let source, let recordingID, let tuneID):
            [
                "source_archive": .string(source.rawValue), "recording_id": .string(recordingID),
                "tune_id": .string(tuneID),
            ]
        case .recordingFiled(let from, let origin, let recordingID, let tuneID):
            [
                "from": .string(from.rawValue), "origin": .string(origin.rawValue),
                "recording_id": .string(recordingID), "tune_id": .string(tuneID),
            ]
        case .recordingUnfiled(let origin, let recordingID), .recordingRenamed(let origin, let recordingID),
            .recordingDeleted(let origin, let recordingID):
            ["origin": .string(origin.rawValue), "recording_id": .string(recordingID)]
        case .recordingDetailsEdited(let fields, let origin, let recordingID):
            [
                "fields_changed": .strings(fields.map(\.rawValue)), "origin": .string(origin.rawValue),
                "recording_id": .string(recordingID),
            ]
        case .nameRenamed(let scope, let field):
            ["scope": .string(scope.rawValue), "field": .string(field.rawValue)]
        case .recordingLocationSet(let recordingID, let method, let replaced):
            ["recording_id": .string(recordingID), "method": .string(method.rawValue), "replaced": .bool(replaced)]
        case .savedLocationCreated(let method):
            ["method": .string(method.rawValue)]
        case .recordingsPlaceOpened(let recordings):
            ["recordings_count": .count(recordings)]
        case .recordingTrimmed(let recordingID), .recordingLocationCleared(let recordingID), .loopSet(let recordingID):
            ["recording_id": .string(recordingID)]
        case .recordingSplit(let recordingID, let pieceCount, let overLimit):
            ["recording_id": .string(recordingID), "piece_count": .count(pieceCount), "over_limit": .bool(overLimit)]
        case .linkAdded(let service, let via, let linkID, let tuneID):
            [
                "service": .string(service.rawValue), "via": .string(via.rawValue), "link_id": .string(linkID),
                "tune_id": .string(tuneID),
            ]
        case .linkRemoved(let service, let linkID), .linkOpenedExternally(let service, let linkID):
            ["service": .string(service.rawValue), "link_id": .string(linkID)]
        case .findRecordingsUsed(let service, let resultCount):
            ["service": .string(service.rawValue)].adding("result_count_bucket", resultCount.map(AnalyticsValue.count))
        case .appleMusicAuthorized(let granted):
            ["granted": .bool(granted)]
        case .playbackEnded(let report):
            report.properties
        case .playlistStarted(let shuffle, let repeatMode, let count, let listID):
            [
                "shuffle": .bool(shuffle), "repeat": .string(repeatMode.rawValue), "count_bucket": .count(count),
                "list_id": .string(listID),
            ]
        case .playerOpened(let presentation, let queue, let source):
            [
                "presentation": .string(presentation.rawValue), "queue": .string(queue.rawValue),
                "source": .string(source.rawValue),
            ]
        case .upNextOpened(let queue):
            ["queue": .string(queue.rawValue)]
        case .playlistEnded(let endedBy, let count, let listID):
            ["ended_by": .string(endedBy.rawValue), "count_bucket": .count(count), "list_id": .string(listID)]
        case .shuffleChanged(let shuffle, let queue):
            ["shuffle": .bool(shuffle), "queue": .string(queue.rawValue)]
        case .repeatChanged(let repeatMode, let queue):
            ["repeat": .string(repeatMode.rawValue), "queue": .string(queue.rawValue)]
        case .practiceEnded(let report):
            report.properties
        case .speedChanged(let rate, let recordingID):
            ["speed_bucket": .string(Bucket.speed(rate)), "recording_id": .string(recordingID)]
        case .pitchChanged(let semitones, let recordingID):
            ["semitones": .int(semitones), "recording_id": .string(recordingID)]
        case .isolateChanged(let effect, let usesStereo, let usesFrequency, let recordingID):
            [
                "effect": .string(effect.rawValue), "uses_stereo": .bool(usesStereo),
                "uses_frequency": .bool(usesFrequency), "recording_id": .string(recordingID),
            ]
        case .scanAdded(let via, let scanID, let tuneID):
            ["via": .string(via.rawValue), "scan_id": .string(scanID), "tune_id": .string(tuneID)]
        case .scanDeleted(let scanID, let tuneID):
            ["scan_id": .string(scanID), "tune_id": .string(tuneID)]
        case .settingChanged(let change):
            ["setting": .string(change.name), "value": change.value]
        case .storageLimitReached(let bytesUsed):
            ["storage_used": .string(Bucket.bytes(bytesUsed))]
        case .premiumOfferShown(let reason, let action):
            ["reason": .string(reason.rawValue), "action": .string(action.rawValue)]
        case .purchaseStarted(let period, let action):
            ["period": .string(period.rawValue), "action": .string(action.rawValue)]
        case .purchaseCompleted(let period, let hasAccount):
            ["period": .string(period.rawValue), "has_account": .bool(hasAccount)]
        case .purchaseFailed(let period, let reason):
            ["period": .string(period.rawValue), "reason": .string(reason.rawValue)]
        case .purchaseRestored(let outcome):
            ["outcome": .string(outcome.rawValue)]
        case .uploadFailed(let reason, let origin):
            ["failure_reason": .string(reason.rawValue), "origin": .string(origin.rawValue)]
        case .syncFailed(let reason):
            ["failure_reason": .string(reason.rawValue)]
        case .exportCompleted(let format):
            ["format": .string(format.rawValue)]
        case .exportFailed(let format, let reason):
            ["format": .string(format.rawValue), "failure_reason": .string(reason.rawValue)]
        case .recordingExported(let method, let count, let fetched, let skipped):
            [
                "method": .string(method.rawValue), "count_bucket": .count(count),
                "fetched_bucket": .count(fetched), "skipped_bucket": .count(skipped),
            ]
        }
    }

    /// The person properties the event sets as it is sent: a setting change keeps the person's
    /// current choice, and every other event sets none.
    public var personProperties: [String: AnalyticsValue] {
        guard case .settingChanged(let change) = self else { return [:] }
        return [change.personProperty: change.value]
    }
}

/// One play, reported as it ends so its time listened is known.
public struct PlaybackReport: Sendable, Equatable {
    public var source: ActionSource
    public var queue: PlaybackQueue
    public var trigger: PlaybackTrigger
    public var kind: PlaybackKind
    /// A link's service; nil for a recording.
    public var service: LinkService?
    /// Sent only as its bucket.
    public var listenedMs: Int64
    public var completed: Bool
    public var endedBy: PlaybackEnd
    /// Whether any play, pause, skip, or seek in this play came from outside the app.
    public var systemControlled: Bool
    public var tuneID: String?
    public var recordingID: String?
    public var linkID: String?
    public var listID: String?

    public init(
        source: ActionSource, queue: PlaybackQueue, trigger: PlaybackTrigger, kind: PlaybackKind,
        service: LinkService?, listenedMs: Int64, completed: Bool, endedBy: PlaybackEnd,
        systemControlled: Bool, tuneID: String?, recordingID: String?, linkID: String?, listID: String?
    ) {
        self.source = source
        self.queue = queue
        self.trigger = trigger
        self.kind = kind
        self.service = service
        self.listenedMs = listenedMs
        self.completed = completed
        self.endedBy = endedBy
        self.systemControlled = systemControlled
        self.tuneID = tuneID
        self.recordingID = recordingID
        self.linkID = linkID
        self.listID = listID
    }

    var properties: [String: AnalyticsValue] {
        [
            "source": .string(source.rawValue), "queue": .string(queue.rawValue), "trigger": .string(trigger.rawValue),
            "kind": .string(kind.rawValue), "listened_bucket": .string(Bucket.listened(ms: listenedMs)),
            "completed": .bool(completed), "ended_by": .string(endedBy.rawValue),
            "system_controlled": .bool(systemControlled),
        ]
        .adding("service", service.map { .string($0.rawValue) })
        .adding("tune_id", tuneID.map(AnalyticsValue.string))
        .adding("recording_id", recordingID.map(AnalyticsValue.string))
        .adding("link_id", linkID.map(AnalyticsValue.string))
        .adding("list_id", listID.map(AnalyticsValue.string))
    }
}

/// One visit to a recording's screen, reported as it closes.
public struct PracticeReport: Sendable, Equatable {
    public var source: ActionSource
    /// Sent only as its bucket.
    public var durationMs: Int64
    public var usedLoops: Bool
    public var usedSpeed: Bool
    public var usedPitch: Bool
    public var usedIsolate: Bool
    public var kind: PlaybackKind
    public var recordingID: String
    public var tuneID: String?

    public init(
        source: ActionSource, durationMs: Int64, usedLoops: Bool, usedSpeed: Bool, usedPitch: Bool,
        usedIsolate: Bool, kind: PlaybackKind, recordingID: String, tuneID: String?
    ) {
        self.source = source
        self.durationMs = durationMs
        self.usedLoops = usedLoops
        self.usedSpeed = usedSpeed
        self.usedPitch = usedPitch
        self.usedIsolate = usedIsolate
        self.kind = kind
        self.recordingID = recordingID
        self.tuneID = tuneID
    }

    var properties: [String: AnalyticsValue] {
        [
            "source": .string(source.rawValue),
            "duration_bucket": .string(Bucket.duration(seconds: Double(durationMs) / 1000)),
            "used_loops": .bool(usedLoops), "used_speed": .bool(usedSpeed), "used_pitch": .bool(usedPitch),
            "used_isolate": .bool(usedIsolate),
            "kind": .string(kind.rawValue), "recording_id": .string(recordingID),
        ]
        .adding("tune_id", tuneID.map(AnalyticsValue.string))
    }
}

/// One of the vocabulary's tune statuses. The app keeps a status as a string, so this checks
/// it against the vocabulary rather than keeping a second list of statuses.
public struct TuneStatus: Sendable, Equatable {
    public let rawValue: String

    public init?(_ rawValue: String) {
        guard Vocabulary.statuses.contains(rawValue) else { return nil }
        self.rawValue = rawValue
    }
}

extension AnalyticsValue {
    fileprivate static func count(_ n: Int) -> AnalyticsValue { .string(Bucket.count(n)) }
    fileprivate static func fields(_ fields: [TuneField]) -> AnalyticsValue { .strings(fields.map(\.rawValue)) }
}

extension [String: AnalyticsValue] {
    /// These properties with `key` set to `value`, or left out when it is nil.
    fileprivate func adding(_ key: String, _ value: AnalyticsValue?) -> Self {
        var properties = self
        properties[key] = value
        return properties
    }
}
