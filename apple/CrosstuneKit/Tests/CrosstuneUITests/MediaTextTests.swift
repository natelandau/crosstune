import CrosstuneRecordingActivity
import CrosstuneStore
import CrosstuneSync
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneUI

private let locale = Locale(identifier: "en_US")
private let utc = TimeZone(identifier: "UTC")!
// Foundation puts a narrow no-break space before the day period.
private let recordedAtText = "Mar 14, 2026 at 8:05\u{202F}PM"
private let takenAt = "2026-03-14T20:05:00.000Z"

private func at(_ iso: String) -> Timestamp { Timestamp(iso: iso)! }

/// A recording by default: added and recorded at one instant, to the minute.
private func recording(
    label: String? = nil, state: String = "ready", durationMs: Int64? = 42_000, origin: String = "own",
    source: String = "microphone", addedAt: String = takenAt,
    recorded: (at: String, precision: String)? = (takenAt, "time")
) -> Recording {
    Recording(
        id: "r1", tuneID: "t1", source: source, origin: origin, addedAt: at(addedAt),
        recordedAt: recorded.map { at($0.at) }, recordedPrecision: recorded?.precision, label: label, state: state,
        durationMs: durationMs)
}

private func file(_ state: LocalFileState, fileName: String? = "r1.m4a", error: String? = nil) -> RecordingFile {
    RecordingFile(id: "r1", localState: state, fileName: fileName, error: error)
}

struct DurationAndSizeTests {
    @Test(arguments: [(0, "0:00"), (42_000, "0:42"), (61_499, "1:01"), (61_500, "1:02"), (3_600_000, "60:00")])
    func readsMinutesAndPaddedSeconds(milliseconds: Int64, text: String) {
        #expect(RecordingText.duration(milliseconds: milliseconds) == text)
    }

    @Test(arguments: [Int64(0), 499, 500, 999, 1000, 1499, 1500, 61_499, 61_500])
    func theWholeSecondChangesExactlyWhenTheShownTimeDoes(milliseconds: Int64) {
        let second = RecordingActivityText.wholeSeconds(of: milliseconds)
        #expect(RecordingActivityText.duration(of: second * 1000) == RecordingActivityText.duration(of: milliseconds))
        #expect(
            (second == RecordingActivityText.wholeSeconds(of: milliseconds - 1))
                == (RecordingActivityText.duration(of: milliseconds)
                    == RecordingActivityText.duration(of: milliseconds - 1)))
    }

    @Test func saysNothingForAnUnknownLength() {
        #expect(RecordingText.duration(milliseconds: nil) == nil)
    }
}

struct RecordingTitleTests {
    @Test func prefersTheLabelThenTheTuneThenTheDate() {
        #expect(RecordingText.title(recording(label: "Jam"), tuneTitle: "Cluck Old Hen") == "Jam")
        #expect(RecordingText.title(recording(), tuneTitle: "Cluck Old Hen") == "Cluck Old Hen")
        #expect(
            RecordingText.title(recording(), tuneTitle: nil, locale: locale, timeZone: utc)
                == "Recording, \(recordedAtText)")
    }

    @Test func dropsTheTuneAHeadingAboveAlreadyNames() {
        #expect(
            RecordingText.title(
                recording(), tuneTitle: "Cluck Old Hen", tuneNamedAbove: true, locale: locale, timeZone: utc)
                == "Recording, \(recordedAtText)")
        #expect(RecordingText.title(recording(label: "Jam"), tuneTitle: "Cluck Old Hen", tuneNamedAbove: true) == "Jam")
    }

    @Test func titlesAnUntitledRecordingWithAnUnknownRecordedDateByWhenItWasAdded() {
        let unknown = recording(addedAt: "2026-10-04T15:00:00.000Z", recorded: nil)
        #expect(RecordingText.title(unknown, tuneTitle: nil, locale: locale, timeZone: utc) == "Recording, Oct 4, 2026")
    }

    @Test func titlesAnUntitledRecordingWithAPartialRecordedDateAtItsPrecision() {
        let year = recording(recorded: ("1937-01-01T00:00:00.000Z", "year"))
        #expect(RecordingText.title(year, tuneTitle: nil, locale: locale, timeZone: utc) == "Recording, 1937")
    }

    @Test func aFallbackTitleIsNeverSavedAsAName() {
        let shown = RecordingText.title(
            recording(), tuneTitle: "Cluck Old Hen", tuneNamedAbove: true, locale: locale, timeZone: utc)
        #expect(RenamableTitle.renamed(shown, from: shown) == nil)
        #expect(RenamableTitle.renamed("", from: shown) == nil)
        #expect(RenamableTitle.renamed("Jam", from: shown) == "Jam")
    }

    @Test func isADateOnlyWhenItFallsThroughToOne() {
        #expect(RecordingText.titleIsDate(recording(), tuneTitle: nil))
        #expect(RecordingText.titleIsDate(recording(), tuneTitle: "Cluck Old Hen") == false)
        #expect(RecordingText.titleIsDate(recording(), tuneTitle: "Cluck Old Hen", tuneNamedAbove: true))
        #expect(RecordingText.titleIsDate(recording(label: "Jam"), tuneTitle: nil) == false)
    }
}

struct RecordingMetaTests {
    @Test func namesNoSiteForAnImportedRecording() {
        let imported = recording(durationMs: 192_000, origin: "slippery_hill", source: "import")
        #expect(RecordingText.meta(imported, file: file(.downloaded), splits: true, dateInTitle: true) == ["3:12"])
        #expect(
            RecordingText.meta(imported, file: nil, splits: true, offline: true) == ["3:12", SyncStatus.offlineLabel])
        #expect(RecordingText.originLabel("own") == nil)
        #expect(RecordingText.originLabel("future_site") == LinkText.providerLabel("other"))
    }

    @Test func showsWhenARecordingWasAddedUnderDateAdded() {
        let year = recording(addedAt: "2026-10-04T15:00:00.000Z", recorded: ("1937-01-01T00:00:00.000Z", "year"))
        let meta = RecordingText.meta(
            year, file: file(.downloaded), splits: true, sort: .added, locale: locale, timeZone: utc)
        #expect(meta == ["0:42", "Added Oct 4, 2026"])
    }

    @Test func showsTheRecordedDateOrWhenItWasAddedIfUnknownUnderDateRecorded() {
        let added = "2026-10-04T15:00:00.000Z"
        let month = recording(durationMs: nil, addedAt: added, recorded: ("1998-05-01T00:00:00.000Z", "month"))
        #expect(
            RecordingText.meta(
                month, file: file(.downloaded), splits: true, sort: .recorded, locale: locale, timeZone: utc) == [
                    "May 1998"
                ])
        let unknown = recording(durationMs: nil, addedAt: added, recorded: nil)
        #expect(
            RecordingText.meta(
                unknown, file: file(.downloaded), splits: true, sort: .recorded, locale: locale, timeZone: utc) == [
                    "Added Oct 4, 2026"
                ])
    }

    @Test func keepsTheAddedDateUnderDateAddedWhenTheTitleShowsTheRecordedDate() {
        let year = recording(
            durationMs: nil, addedAt: "2026-10-04T15:00:00.000Z", recorded: ("1937-01-01T00:00:00.000Z", "year"))
        let meta = RecordingText.meta(
            year, file: file(.downloaded), splits: true, dateInTitle: true, sort: .added, locale: locale, timeZone: utc)
        #expect(meta == ["Added Oct 4, 2026"])
    }

    @Test func leavesTheAddedDateOutUnderDateAddedWhenTheTitleAlreadyShowsIt() {
        let unknown = recording(durationMs: nil, recorded: nil)
        #expect(
            RecordingText.meta(unknown, file: file(.downloaded), splits: true, dateInTitle: true, sort: .added).isEmpty)
    }

    @Test func treatsARecordedDateWhosePrecisionThisClientPredatesAsUnknown() {
        let newer = recording(
            durationMs: nil, addedAt: "2026-10-04T15:00:00.000Z", recorded: ("1930-01-01T00:00:00.000Z", "decade"))
        #expect(
            RecordingText.meta(
                newer, file: file(.downloaded), splits: true, sort: .recorded, locale: locale, timeZone: utc) == [
                    "Added Oct 4, 2026"
                ])
        #expect(RecordingText.title(newer, tuneTitle: nil, locale: locale, timeZone: utc) == "Recording, Oct 4, 2026")
    }

    @Test func showsTheDateWhenNothingNeedsAttention() {
        let meta = RecordingText.meta(recording(), file: file(.downloaded), splits: true, locale: locale, timeZone: utc)
        #expect(meta == ["0:42", recordedAtText])
    }

    @Test func leavesTheDateOutWhenTheTitleCarriesIt() {
        #expect(RecordingText.meta(recording(), file: file(.downloaded), splits: true, dateInTitle: true) == ["0:42"])
        #expect(
            RecordingText.meta(recording(state: "processing"), file: nil, splits: true, dateInTitle: true) == [
                "0:42", RecordingText.processing,
            ])
    }

    @Test func showsAStatusInPlaceOfTheDate() {
        #expect(
            RecordingText.meta(recording(state: "pending_upload"), file: file(.captured), splits: true) == [
                "0:42", RecordingText.waitingToUpload,
            ])
        #expect(
            RecordingText.meta(recording(state: "processing"), file: nil, splits: true) == [
                "0:42", RecordingText.processing,
            ])
        #expect(
            RecordingText.meta(recording(state: "failed", durationMs: nil), file: nil, splits: true) == [
                RecordingText.processFailed
            ])
    }

    /// With no account there is nothing to upload to, so a recording shows its length alone.
    @Test func aRecordingWithoutAnAccountShowsOnlyItsLength() {
        var waiting = file(.captured)
        waiting.uploadAttempts = 1
        #expect(
            RecordingText.meta(recording(state: "pending_upload"), file: waiting, splits: false, isDevice: true) == [
                "0:42"
            ])
    }

    /// A recording the free plan holds back says so after its length.
    @Test func aHeldBackRecordingSaysItIsOverTheFreeLimit() {
        let held = recording()
        let row = RecordingRowContent(
            recording: held, file: file(.downloaded), uploadLimits: nil, tuneTitle: "Jam",
            playing: .from([held], limit: 0))
        #expect(row.meta.hasPrefix("0:42 · \(RecordingText.overFreeLimit) · "))
        let playing = RecordingRowContent(
            recording: held, file: file(.downloaded), uploadLimits: nil, tuneTitle: "Jam",
            playing: .from([held], limit: 1))
        #expect(playing.meta.contains(RecordingText.overFreeLimit) == false)
    }

    @Test func addsStorageUsageWhenBlockedByTheQuota() {
        let storage = StorageUsage(usedBytes: 1_950_000_000, quotaBytes: 2_000_000_000, maxFileBytes: 100_000_000)
        let meta = RecordingText.meta(
            recording(state: "pending_upload"), file: file(.blockedQuota), splits: true, storage: storage)
        #expect(meta == ["0:42", RecordingText.storageFull, "1.9\u{00A0}GB of 2\u{00A0}GB used"])
    }

    @Test func theRecordingPlanWordsMatchTheWeb() throws {
        try expectMatchesWeb(
            "web/src/features/recordings/recordingCopy.ts",
            [("WAITS_FOR_ROOM", RecordingText.waitsForRoom), ("OVER_FREE_LIMIT", RecordingText.overFreeLimit)])
        try expectMatchesWeb("web/src/text/format.ts", [("MUST_SPLIT_FREE", RecordingText.mustSplitFree)])
    }

    @Test func saysALocalOnlyRecordingWaitsInPlaceOfItsStatus() {
        var waiting = file(.captured)
        waiting.uploadAttempts = 2
        let localOnly = RecordingText.meta(
            recording(state: "pending_upload"), file: waiting, splits: true, isLocalOnly: true)
        #expect(localOnly == ["0:42", RecordingText.waitsForRoom])
        let pending = recording(state: "pending_upload")
        let row = RecordingRowContent(
            recording: pending, file: file(.captured), uploadLimits: nil, tuneTitle: nil, isLocalOnly: true,
            playing: .from([pending], limit: 1))
        #expect(row.meta == "0:42 · \(RecordingText.waitsForRoom)")
    }

    /// Too long to sync on any plan, so room for it would not help.
    @Test(arguments: [false, true]) func aRecordingTooLongForAFreePlanPlaysAndSaysItStaysHere(isLocalOnly: Bool) {
        let recording = recording(state: "pending_upload")
        var long = file(.captured)
        long.localDurationMs = RecordingLimits.maxRecordingMs + 1
        let row = RecordingRowContent(
            recording: recording, file: long, uploadLimits: nil, tuneTitle: nil, isLocalOnly: isLocalOnly,
            playing: .from([recording], limit: 5))
        #expect(row.meta.contains(RecordingText.mustSplitFree))
        #expect(row.tap == .play)
    }

    @Test func leavesTheLocalOnlyLabelOffWithoutALimit() {
        let row = RecordingRowContent(
            recording: recording(state: "pending_upload"), file: file(.captured), uploadLimits: nil, tuneTitle: nil,
            isLocalOnly: true,
            playing: .unknown)
        #expect(row.meta.contains(RecordingText.waitsForRoom) == false)
    }

    @Test func saysOfflineForADownloadThatCannotStart() {
        #expect(
            RecordingText.meta(recording(), file: nil, splits: true, offline: true) == [
                "0:42", SyncStatus.offlineLabel,
            ])
    }

    @Test(arguments: [
        (LocalFileState.capturing, RecordingText.recording), (.captured, RecordingText.waitingToUpload),
        (.uploading, RecordingText.uploading), (.blockedQuota, RecordingText.storageFull),
        (.failedUpload, RecordingText.uploadFailed), (.downloading, RecordingText.downloading),
    ])
    func namesEachLocalState(state: LocalFileState, label: String) {
        #expect(RecordingText.fileState(recording(), file: file(state), splits: true) == label)
    }

    @Test func callsAnImportWithNoFileYetProcessing() {
        let pending = recording(state: "pending_upload", origin: "slippery_hill", source: "import")
        #expect(RecordingText.fileState(pending, file: nil, splits: true) == RecordingText.processing)
        #expect(RecordingText.fileState(recording(state: "pending_upload"), file: nil, splits: true) == nil)
    }

    @Test func saysNothingForAPlayableRecording() {
        #expect(RecordingText.fileState(recording(), file: file(.downloaded), splits: true) == nil)
        #expect(RecordingText.fileState(recording(), file: file(.uploaded), splits: true) == nil)
        #expect(RecordingText.fileState(recording(), file: nil, splits: true) == nil)
    }

    @Test func countsFailedTriesOnAnUploadStillWaiting() {
        var waiting = file(.captured)
        waiting.uploadAttempts = 1
        #expect(
            RecordingText.meta(recording(state: "pending_upload"), file: waiting, splits: true) == [
                "0:42", RecordingText.waitingToUpload, "1 failed try",
            ])
        waiting.localState = .uploading
        waiting.uploadAttempts = 3
        #expect(
            RecordingText.meta(recording(state: "pending_upload"), file: waiting, splits: true) == [
                "0:42", RecordingText.uploading, "3 failed tries",
            ])
        var refused = file(.failedUpload)
        refused.uploadAttempts = 2
        #expect(
            RecordingText.meta(recording(state: "pending_upload"), file: refused, splits: true) == [
                "0:42", RecordingText.uploadFailed,
            ])
    }

    @Test func showsTheFilesOwnLengthUntilTheServerReportsOne() {
        var captured = file(.captured)
        captured.localDurationMs = 65_000
        #expect(
            RecordingText.meta(recording(state: "pending_upload", durationMs: nil), file: captured, splits: true).first
                == "1:05")
        #expect(RecordingText.meta(recording(durationMs: 42_000), file: captured, splits: true).first == "0:42")
    }
}

struct RecordingDateTextTests {
    @Test func formatsAPartialDateAtItsPrecision() {
        #expect(RecordingText.recordedDate(at("1937-01-01T00:00:00Z"), precision: .year, locale: locale) == "1937")
        #expect(
            RecordingText.recordedDate(at("1998-05-01T00:00:00Z"), precision: .month, locale: locale) == "May 1998")
        #expect(
            RecordingText.recordedDate(at("1998-09-01T00:00:00Z"), precision: .month, locale: locale) == "Sep 1998")
        #expect(
            RecordingText.recordedDate(at("1998-10-03T00:00:00Z"), precision: .day, locale: locale) == "Oct 3, 1998")
    }

    @Test func formatsARecordingWithItsDateAndTime() {
        #expect(
            RecordingText.recordedDate(at("2026-10-03T16:12:00Z"), precision: .time, locale: locale, timeZone: utc)
                == "Oct 3, 2026 at 4:12\u{202F}PM")
    }

    @Test func keepsAPartialDateInItsOwnPeriodWestOfUTC() throws {
        let west = try #require(TimeZone(identifier: "America/Los_Angeles"))
        // Proves the zone bites: local time reads the stored instant as the year before.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = west
        #expect(calendar.component(.year, from: at("1937-01-01T00:00:00Z").date) == 1936)
        #expect(
            RecordingText.recordedDate(at("1937-01-01T00:00:00Z"), precision: .year, locale: locale, timeZone: west)
                == "1937")
        #expect(
            RecordingText.recordedDate(at("1998-05-01T00:00:00Z"), precision: .month, locale: locale, timeZone: west)
                == "May 1998")
        #expect(
            RecordingText.recordedDate(at("1998-10-03T00:00:00Z"), precision: .day, locale: locale, timeZone: west)
                == "Oct 3, 1998")
    }

    @Test func readsARecordingAndTheAddedDayInTheGivenZone() throws {
        let west = try #require(TimeZone(identifier: "America/Los_Angeles"))
        #expect(
            RecordingText.recordedDate(at("2026-10-03T16:12:00Z"), precision: .time, locale: locale, timeZone: west)
                == "Oct 3, 2026 at 9:12\u{202F}AM")
        #expect(RecordingText.added(at("2026-10-04T03:00:00Z"), locale: locale, timeZone: west) == "Added Oct 3, 2026")
    }

    @Test func showsTheRecordedDateWhenKnownAndWhenItWasAddedOtherwise() {
        let added = "2026-10-04T15:00:00Z"
        let year = recording(addedAt: added, recorded: ("1937-01-01T00:00:00Z", "year"))
        #expect(RecordingText.date(year, locale: locale, timeZone: utc) == "1937")
        #expect(
            RecordingText.date(recording(addedAt: added, recorded: nil), locale: locale, timeZone: utc)
                == "Added Oct 4, 2026")
    }
}

struct RecordingSourceLineTests {
    private func imported(_ url: String?, origin: String = "slippery_hill") -> Recording {
        Recording(id: "r1", tuneID: nil, source: "import", origin: origin, originURL: url, addedAt: at(takenAt))
    }

    @Test func namesTheSiteAnImportCameFromAndOpensItsPage() throws {
        let page = "https://www.slippery-hill.com/content/bear-creek-sally-goodin"
        let line = try #require(MediaRow.SourceLine(recording: imported(page)))
        #expect(line.title == "Slippery-Hill")
        #expect(line.url == URL(string: page))
        #expect(line.name.contains(line.title))
    }

    @Test func showsNoSourceForAnOwnRecordingOrAPageItCannotOpen() {
        #expect(MediaRow.SourceLine(recording: recording()) == nil)
        #expect(MediaRow.SourceLine(recording: imported(nil)) == nil)
        #expect(MediaRow.SourceLine(recording: imported("javascript:alert(1)")) == nil)
    }
}

struct RecordingControlTests {
    @Test func closeBeatsPlayForALoadedItem() {
        #expect(RecordingText.control(recording(), file: nil, loaded: true, downloading: false) == .close)
    }

    @Test func playsAudioThisDeviceHolds() {
        #expect(RecordingText.control(recording(), file: file(.downloaded), loaded: false, downloading: false) == .play)
        #expect(
            RecordingText.control(
                recording(state: "pending_upload"), file: file(.captured), loaded: false, downloading: false) == .play)
    }

    @Test func downloadsOnlyAReadyServerCopy() {
        #expect(RecordingText.control(recording(), file: nil, loaded: false, downloading: false) == .download)
        #expect(RecordingText.control(recording(), file: nil, loaded: false, downloading: true) == .downloading)
        #expect(
            RecordingText.control(
                recording(), file: file(.downloading, fileName: nil), loaded: false, downloading: false)
                == .downloading)
        #expect(
            RecordingText.control(recording(state: "processing"), file: nil, loaded: false, downloading: false) == .none
        )
    }

    @Test func aCaptureStillBeingWrittenIsNotPlayable() {
        #expect(
            RecordingText.control(
                recording(state: "pending_upload"), file: file(.capturing), loaded: false, downloading: false) == .none)
    }

    @Test func retriesAStuckUploadOrAFailedTranscode() {
        #expect(RecordingText.retry(recording(state: "pending_upload"), file: file(.failedUpload)) == .upload)
        #expect(RecordingText.retry(recording(state: "failed"), file: nil) == .transcode)
        #expect(RecordingText.retry(recording(), file: file(.downloaded)) == nil)
    }

    @Test func retriesAnUploadTheLoopKeepsFailingToSend() {
        var waiting = file(.captured)
        #expect(RecordingText.retry(recording(state: "pending_upload"), file: waiting) == nil)
        waiting.uploadAttempts = 1
        #expect(RecordingText.retry(recording(state: "pending_upload"), file: waiting) == .upload)
    }
}

struct RecordingRowContentTests {
    @Test func namesTheRowByItsActionLabelAndShowsTheMatchingGlyph() {
        let row = RecordingRowContent(
            recording: recording(label: "Jam"), file: file(.downloaded), uploadLimits: nil, tuneTitle: nil)
        #expect(row.glyph == .play)
        #expect(row.actionLabel == MediaText.play)
        #expect(row.tap == .play)
        let loaded = RecordingRowContent(
            recording: recording(), file: nil, uploadLimits: nil, tuneTitle: "Jam", loaded: true)
        #expect(loaded.glyph == .stop)
        #expect(loaded.actionLabel == PlayerBar.close)
        #expect(loaded.tap == .close)
    }

    @Test func carriesAStuckUploadsErrorAndRetry() {
        let row = RecordingRowContent(
            recording: recording(label: "Jam", state: "pending_upload"),
            file: file(.failedUpload, error: "Refused"), uploadLimits: nil, tuneTitle: nil)
        #expect(row.error == "Refused")
        #expect(row.retryName?.contains("Jam") == true)
        #expect(row.meta.contains(RecordingText.uploadFailed))
    }

    @Test func showsTheDateOnceForAnUnlabeledRecording() {
        let row = RecordingRowContent(
            recording: recording(), file: file(.downloaded), uploadLimits: nil, tuneTitle: nil, locale: locale,
            timeZone: utc)
        #expect(row.title == "Recording, \(recordedAtText)")
        #expect(row.titleIsDate)
        #expect(row.meta == "0:42")
    }

    @Test func showsWhenItWasAddedUnderDateAddedBesideARecordedDateTitle() {
        let row = RecordingRowContent(
            recording: recording(), file: file(.downloaded), uploadLimits: nil, tuneTitle: nil, sort: .added,
            locale: locale,
            timeZone: utc)
        #expect(row.title == "Recording, \(recordedAtText)")
        #expect(row.meta == "0:42 · Added Mar 14, 2026")
    }

    @Test func dimsADownloadOffline() {
        let row = RecordingRowContent(
            recording: recording(label: "Jam"), file: nil, uploadLimits: nil, tuneTitle: nil, offline: true)
        #expect(row.glyph == .download)
        #expect(row.isDimmed)
        #expect(row.meta.contains(SyncStatus.offlineLabel))
    }

    @Test func aStuckRowWithNothingToPlayRetriesOnATap() {
        let row = RecordingRowContent(
            recording: recording(label: "Jam", state: "failed"), file: nil, uploadLimits: nil, tuneTitle: nil)
        #expect(row.retryName?.contains("Jam") == true)
        #expect(row.error == nil)
        #expect(row.glyph == .attention)
        #expect(row.actionLabel == MediaText.retry)
        #expect(row.tap == .retry(.transcode))
    }

    @Test func aStuckUploadStillPlaysWhatThisDeviceHolds() {
        let row = RecordingRowContent(
            recording: recording(label: "Jam", state: "pending_upload"), file: file(.failedUpload), uploadLimits: nil,
            tuneTitle: nil)
        #expect(row.tap == .play)
        #expect(row.retry == .upload)
    }

    @Test func aProcessingRowWaitsAndIsInert() {
        let row = RecordingRowContent(
            recording: recording(label: "Jam", state: "processing"), file: nil, uploadLimits: nil, tuneTitle: nil)
        #expect(row.glyph == .waiting)
        #expect(row.tap == nil)
        #expect(row.actionLabel == nil)
    }

    @Test func aDownloadSaysSoToAScreenReader() {
        let row = RecordingRowContent(
            recording: recording(label: "Jam"), file: nil, uploadLimits: nil, tuneTitle: nil, downloading: true)
        #expect(row.glyph == .downloading)
        #expect(row.actionLabel == RecordingText.downloading)
        #expect(row.tap == nil)
    }
}

struct LinkRowContentTests {
    private let youtube = RecordingLink(
        tuneID: "t1", url: "https://www.youtube.com/watch?v=x", provider: "youtube", title: "Tommy Jarrell")

    @Test func anEmbeddableLinkPlaysAndClosesInTheApp() {
        let row = LinkRowContent(link: youtube, embeddable: true)
        #expect(row.glyph == .play)
        #expect(row.actionLabel == MediaText.play)
        #expect(row.tap == .play)
        let loaded = LinkRowContent(link: youtube, embeddable: true, loaded: true)
        #expect(loaded.glyph == .stop)
        #expect(loaded.tap == .close)
    }

    @Test func anyOtherLinkOpensItsSite() throws {
        let row = LinkRowContent(link: youtube, embeddable: false)
        let url = try #require(row.outboundURL)
        #expect(row.glyph == MediaGlyph.none)
        #expect(row.actionLabel == LinkText.open)
        #expect(row.tap == .open(url))
        #expect(row.outboundLabel == "YouTube")
        #expect(row.outboundName.contains("Tommy Jarrell"))
        #expect(row.outboundName.contains("YouTube"))
    }

    @Test func aLinkThatMustNotOpenIsInert() {
        let link = RecordingLink(tuneID: "t1", url: "javascript:alert(1)", provider: "other")
        let row = LinkRowContent(link: link, embeddable: false)
        #expect(row.tap == nil)
        #expect(row.actionLabel == nil)
        #expect(row.outboundURL == nil)
    }
}

struct LinkTextTests {
    private func link(
        url: String = "https://www.youtube.com/watch?v=x", provider: String = "youtube", title: String? = nil
    ) -> RecordingLink {
        RecordingLink(tuneID: "t1", url: url, provider: provider, title: title)
    }

    @Test func titlesByProviderTitleThenHost() {
        #expect(LinkText.title(link(title: "Tommy Jarrell")) == "Tommy Jarrell")
        #expect(LinkText.title(link()) == "www.youtube.com")
    }

    @Test func namesTheProviderOnceAndAPlainLinkAsOpen() {
        #expect(LinkText.outboundLabel(link()) == "YouTube")
        #expect(LinkText.outboundLabel(link(provider: "other")) == LinkText.open)
        #expect(LinkText.outboundLabel(link(provider: "a_provider_from_the_future")) == LinkText.open)
        let name = LinkText.outboundName(link(title: "Tommy Jarrell"))
        #expect(name.contains("Tommy Jarrell"))
        #expect(name.contains("YouTube"))
    }
}

@MainActor
struct MediaKeyTuningsTests {
    private let tunings: JSONObject = [
        "violin": .object(["tuning": .string("Cross A (AEAE)")]),
        "five_string_banjo": .object(["tuning": .string("Open G (gDGBD)"), "capo": .integer(2)]),
        "a_newer_instrument": .object(["tuning": .string("DADA")]),
        "guitar": .string("a shape from a newer server"),
    ]

    @Test(
        arguments: [
            (nil, [], false), ("  ", [], false), (nil, ["guitar"], false), (nil, ["violin"], true), ("A", [], true),
        ] as [(String?, Set<String>, Bool)])
    func existsOnlyWithAKeyOrATuningToShow(key: String?, instruments: Set<String>, exists: Bool) {
        let shown = MediaKeyTunings(key: key, mode: "dorian", tunings: tunings, instruments: instruments)
        #expect((shown != nil) == exists)
    }

    @Test func wrapsBetweenWordsButNeverInsideAnInstrumentsName() throws {
        let shown = try #require(
            MediaKeyTunings(
                key: nil, mode: nil, tunings: tunings, instruments: ["violin", "five_string_banjo", "tenor_banjo"]))
        #expect(
            shown.words == [
                "Violin:", "Cross", "A", "(AEAE)\u{00A0}·", "5\u{2011}String\u{00A0}Banjo:", "Open", "G", "(gDGBD),",
                "capo", "2",
            ])
    }

    @Test(
        arguments: [
            (["2:58", "1930"], nil, ["2:58", "1930"]), (["2:58", "1930"], "0:06 of 2:58", ["0:06 of 2:58"]),
            ([], nil, []), ([], "0:06 of 2:58", ["0:06 of 2:58"]), (nil, "0:06 of 2:58", []),
        ] as [([String]?, String?, [String])])
    func thePlayingTimeTakesThePlaceOfTheMeta(meta: [String]?, time: String?, parts: [String]) {
        #expect(MediaKeyTunings.metaParts(meta, time: time) == parts)
    }

    @Test func aRecordingsRowSaysItsKeyInWordsThenItsTunings() {
        let row = RecordingRowContent(recording: recording(label: "Jam"), file: nil, uploadLimits: nil, tuneTitle: nil)
        let keyTunings = MediaKeyTunings(key: "Bb", mode: "dorian", tunings: tunings, instruments: ["violin"])
        let name = MediaRow(recording: row, keyTunings: keyTunings, open: {}, perform: { _ in }, onRetry: { _ in })
            .controlNames.first
        #expect(name?.contains("\(row.meta), Key B flat dorian, Cross A (AEAE)") == true)
    }

    @Test func aLinksRowSaysItsKeyInWordsThenItsTunings() {
        let link = RecordingLink(
            id: "l1", tuneID: "t1", url: "https://example.com/x", provider: "youtube", title: "Jam")
        let keyTunings = MediaKeyTunings(key: "F#", mode: "minor", tunings: tunings, instruments: ["violin"])
        let name = MediaRow(link: LinkRowContent(link: link, embeddable: true), keyTunings: keyTunings) { _ in }
            .controlNames.first
        #expect(name?.hasSuffix("Jam, Key F sharp minor, Cross A (AEAE)") == true)
    }
}
