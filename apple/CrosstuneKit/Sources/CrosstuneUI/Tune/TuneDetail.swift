import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import GRDB

/// A recording of the tune with this device's file for it, if any.
public struct TuneRecording: Hashable, Sendable, Identifiable {
    public let recording: Recording
    public let file: RecordingFile?
    /// Whether a piece split from the recording still plays from its audio.
    public var holdsSplitAudio = false
    /// Whether deleting the tune keeps the recording, unfiled: a piece outside the tune still
    /// plays from its audio.
    public var keptByTuneDelete = false

    public var id: String { recording.id }
}

/// A list the tune is in, with the entry that puts it there.
public struct TuneMembership: Hashable, Sendable, Identifiable {
    public let list: TuneList
    public let itemID: String

    public var id: String { list.id }
}

/// Everything the tune screen shows about one tune, read in one pass so it never shows a tune
/// beside another moment's links or recordings.
public struct TuneDetail: Hashable, Sendable {
    public let tune: Tune
    public let userTune: UserTune
    /// The tune's links, in position order.
    public let links: [RecordingLink]
    /// The tune's recordings, in position order.
    public let recordings: [TuneRecording]
    /// The lists the tune is in, in the musician's order.
    public let lists: [TuneMembership]
    /// The instruments the musician plays.
    public let instruments: Set<String>
    /// The music services the musician searches for recordings, in the order they list.
    public let searchProviders: [String]
    /// What the musician plays first for a tune: its recordings or a music service's link.
    public let playFirst: String
    /// Whether the lyrics hold words: whitespace alone would open the reading view on a blank page.
    public let hasLyrics: Bool
    /// The plain per-file upload cap, nil until the server has reported it.
    public let uploadLimits: StorageUsage?

    public init(
        tune: Tune, userTune: UserTune, links: [RecordingLink] = [], recordings: [TuneRecording] = [],
        lists: [TuneMembership] = [], instruments: Set<String> = [], searchProviders: [String] = searchableProviders,
        playFirst: String = UserSettings.defaultPlayFirst, uploadLimits: StorageUsage? = nil
    ) {
        self.tune = tune
        self.userTune = userTune
        self.links = links
        self.recordings = recordings
        self.lists = lists
        self.instruments = instruments
        self.searchProviders = searchProviders
        self.playFirst = playFirst
        self.uploadLimits = uploadLimits
        hasLyrics = !LyricLines.lines(tune.lyrics).isEmpty
    }

    public var isArchived: Bool { userTune.archivedAt != nil }

    /// Every tuning the tune holds for an instrument the musician plays or one it holds a value
    /// for, standard included, each naming its instrument: two instruments can share a tuning's
    /// name.
    public var tunings: [String] {
        tuningInstruments.compactMap { tuningDisplay(tune.tunings, instrument: $0, withInstrument: true) }
    }

    /// The instruments whose tuning the tune shows: those the musician plays and those the tune
    /// holds a tuning or capo for, in vocabulary order.
    var tuningInstruments: [String] {
        Vocabulary.instruments.filter { instrument in
            let entry = tuningEntry(tune.tunings, instrument: instrument)
            return instruments.contains(instrument) || entry.tuning != nil || entry.capo != nil
        }
    }

    /// The tune's other names, joined, or nil when it has none.
    public var alternateTitles: String? {
        tune.alternateTitles.isEmpty ? nil : tune.alternateTitles.joined(separator: ", ")
    }

    /// The musician's notes, or nil when they hold only whitespace.
    public var notes: String? {
        Self.present(userTune.notes)
    }

    /// "Learned from Tommy Jarrell on Mar 4, 2024", either half left out when unset or empty, or
    /// nil when both are.
    public func learned(locale: Locale = .current) -> String? {
        let from = Self.present(userTune.learnedFrom)
        let on = Self.present(userTune.learnedOn)
        guard from != nil || on != nil else { return nil }
        var text = AttributeCopy.learnedGroup
        if let from { text += " from \(from)" }
        if let on { text += " on \(Self.learnedOn(on, locale: locale))" }
        return text
    }

    private static func present(_ value: String?) -> String? {
        guard let value, value.contains(where: { !$0.isWhitespace }) else { return nil }
        return value
    }

    /// A stored `YYYY-MM-DD` as a date, read as a local calendar day so no time zone moves it.
    /// Anything else shows as stored.
    static func learnedOn(_ value: String, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = CalendarDay.date(value, calendar: calendar) else { return value }
        return date.formatted(
            Date.FormatStyle(locale: locale, calendar: calendar, timeZone: .gmt).month(.abbreviated).day().year())
    }

    /// The delete confirmation's title, which names the tune.
    public var deleteTitle: String { DeleteTuneMessage.title(for: tune.title) }

    /// The delete confirmation's message.
    public var deleteMessage: String {
        DeleteTuneMessage.message(tuneCount: 1, recordingFiles: deletableRecordings.map(\.file))
    }

    /// How many recordings a delete can remove when the musician chooses: every one but a split
    /// parent a waiting piece still plays from.
    public var deletableRecordingCount: Int { deletableRecordings.count }

    /// The confirmation's button that also deletes the recordings, nil when none can go.
    public var deleteRecordingsButton: String? {
        DeleteTuneMessage.deleteRecordingsButton(tuneCount: 1, recordingCount: deletableRecordingCount)
    }

    private var deletableRecordings: [TuneRecording] { recordings.filter { !$0.keptByTuneDelete } }

    /// A tune's rows with the musician's own before imported ones, each in the order given.
    nonisolated static func ownFirst(_ recordings: [TuneRecording]) -> [TuneRecording] {
        let isOwn = { (row: TuneRecording) in row.recording.origin == RecordingText.ownOrigin }
        return recordings.filter(isOwn) + recordings.filter { !isOwn($0) }
    }

    /// The tune `tuneID` with everything its screen shows, or nil when it is gone.
    nonisolated static func fetch(_ db: Database, tuneID: String, settingsID: String) throws -> TuneDetail? {
        guard let tune = try Tune.fetchOne(db, key: tuneID), tune.deletedAt == nil,
            let userTune = try UserTune.live(tuneID: tuneID, in: db)
        else { return nil }
        let links = activeByPosition(
            try RecordingLink.filter(RecordingLink.CodingKeys.tuneID == tuneID).fetchAll(db))
        let recordings = activeByPosition(try Recording.filter(Recording.CodingKeys.tuneID == tuneID).fetchAll(db))
        let files = try RecordingFile.fetchAll(db, keys: recordings.map(\.id))
        let fileByID = Dictionary(files.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pieces = try RecordingLimits.splitPieces(db)
        let waiting = RecordingLimits.waitingParentIDs(in: pieces)
        let kept = RecordingLimits.keptByDelete(recordings, pieces: pieces)
        let items = try ListItem.filter(ListItem.CodingKeys.userTuneID == userTune.id)
            .filter(ListItem.CodingKeys.deletedAt == nil).fetchAll(db)
        let itemByList = Dictionary(items.map { ($0.listID, $0.id) }, uniquingKeysWith: { first, _ in first })
        let lists = activeByPosition(try TuneList.fetchAll(db, keys: Array(itemByList.keys)))
        let settings = try UserSettings.fetchOne(db, key: settingsID)
        return TuneDetail(
            tune: tune, userTune: userTune, links: links,
            recordings: ownFirst(
                recordings.map {
                    TuneRecording(
                        recording: $0, file: fileByID[$0.id],
                        holdsSplitAudio: RecordingLimits.holdsSplitAudio($0, waitingParentIDs: waiting),
                        keptByTuneDelete: kept.contains($0.id))
                }),
            lists: lists.compactMap { list in
                itemByList[list.id].map { TuneMembership(list: list, itemID: $0) }
            },
            instruments: settings?.deletedAt == nil ? Set(settings?.instruments ?? []) : [],
            searchProviders: chosenSearchProviders(settings), playFirst: storedPlayFirst(settings),
            uploadLimits: try? MetaKey.storage.value(in: db, as: StorageUsage.self))
    }
}

/// The delete confirmation's words. The tunes' recordings stay, unfiled, unless the musician
/// picks the second button, and the message warns when one of those has not reached the server.
public enum DeleteTuneMessage {
    /// The title of one tune's confirmation: `Delete "Soldier's Joy"?`, the tune as stored.
    public static func title(for tune: String) -> String { "Delete \"\(tune)\"?" }
    /// The title of a bulk confirmation, which counts the tunes: `Delete 3 tunes?`.
    public static func title(tuneCount: Int) -> String { "Delete \(CatalogSearch.tunes(tuneCount))?" }
    /// The menu item that asks the question.
    public static let delete = "Delete"
    public static let deleting = "Deleting…"
    static let notUploaded = "If you delete the recordings, some have not uploaded and cannot be recovered."

    /// `This removes its links and list entries.`, then where the recordings the delete can
    /// remove stay. `recordingFiles` holds each such recording's local file, nil where this
    /// device has none.
    public static func message(tuneCount: Int, recordingFiles: [RecordingFile?]) -> String {
        let (possessive, capitalized) = tuneCount == 1 ? ("its", "Its") : ("their", "Their")
        let removed = "This removes \(possessive) links and list entries."
        let count = recordingFiles.count
        guard count > 0 else { return removed }
        let kept =
            count == 1
            ? "\(capitalized) recording is kept under Unfiled in Recordings."
            : "\(capitalized) \(count) recordings are kept under Unfiled in Recordings."
        let text = "\(removed) \(kept)"
        return recordingFiles.contains(where: { $0?.localState.isNotUploaded == true })
            ? "\(text) \(notUploaded)" : text
    }

    /// The button that deletes the tunes and keeps their recordings: `Delete Tune`.
    public static func keepButton(tuneCount: Int) -> String {
        tuneCount == 1 ? "Delete Tune" : "Delete \(CatalogSearch.tunesTitleCase(tuneCount))"
    }

    /// The button that also deletes the recordings, nil when the delete can remove none.
    public static func deleteRecordingsButton(tuneCount: Int, recordingCount: Int) -> String? {
        guard recordingCount > 0 else { return nil }
        let recordings = recordingCount == 1 ? "Recording" : "\(recordingCount) Recordings"
        return "\(keepButton(tuneCount: tuneCount)) and \(recordings)"
    }
}

extension UserTune {
    /// The musician's own live row for the tune `tuneID`, or nil when there is none.
    nonisolated static func live(tuneID: String, in db: Database) throws -> UserTune? {
        try UserTune.filter(UserTune.CodingKeys.tuneID == tuneID)
            .filter(UserTune.CodingKeys.deletedAt == nil).fetchOne(db)
    }
}
