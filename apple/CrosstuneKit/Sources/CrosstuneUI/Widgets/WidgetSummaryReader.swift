import CrosstuneCommands
import CrosstuneStore
import CrosstuneWidgetData
import Foundation
import GRDB

/// The part of the widget summary read from the list and settings tables.
struct WidgetListsPart: Equatable, Sendable {
    var lists: [WidgetList]
    var tunerReferenceLabel: String?
}

/// Reads what the widgets show from the store, in the order the app's own screens show it. The
/// recordings and the lists are read apart, each by its own observation, so a change to one
/// never reads the other again.
enum WidgetSummaryReader {
    /// Newest first, as the Recordings screen sorts by date recorded.
    nonisolated static func newestRecordings(_ db: Database) throws -> [WidgetRecording] {
        let live = try Recording.filter(Recording.CodingKeys.deletedAt == nil).fetchAll(db)
        let newest = live.sorted { RecordingArrangement.recordedOrder($0, $1, descending: true) < 0 }
            .prefix(WidgetSummary.maxRecordings)
        let tunes = try Tune.fetchAll(db, keys: Set(newest.compactMap(\.tuneID))).filter { $0.deletedAt == nil }
        let titles = Dictionary(tunes.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let files = Dictionary(
            try RecordingFile.fetchAll(db, keys: newest.map(\.id)).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        return newest.map { recording in
            // A recording whose tune was deleted elsewhere is unfiled, as the Recordings screen shows it.
            let tuneTitle = recording.tuneID.flatMap { titles[$0] }
            let milliseconds = recording.durationMs ?? files[recording.id]?.localDurationMs
            return WidgetRecording(
                id: recording.id,
                title: RecordingText.title(recording, tuneTitle: tuneTitle),
                recordedAt: (recording.knownRecordedDate?.at ?? recording.addedAt).date,
                recordedPrecision: recording.knownRecordedDate?.precision ?? .time,
                duration: milliseconds.map { TimeInterval($0) / 1000 })
        }
    }

    /// Every list with its tunes as the list screen shows them, and the tuner's reference pitch.
    /// `settingsRow` is the account's settings row, which holds the reference pitch.
    nonisolated static func listsPart(_ db: Database, settingsRow: String) throws -> WidgetListsPart {
        // Reads the one column it shows, so a change to any other setting does not read the lists again.
        let storedHertz = try Int.fetchOne(
            db,
            UserSettings.select(UserSettings.CodingKeys.tunerA4Hz)
                .filter(key: settingsRow)
                .filter(UserSettings.CodingKeys.deletedAt == nil))
        return WidgetListsPart(
            lists: try lists(db),
            tunerReferenceLabel: TunerText.referenceLabel(storedTunerA4Hz(hertz: storedHertz)))
    }

    /// Each live list in the musician's order, with its live tunes in list order, archived ones
    /// only under the Show archived setting every list shares. Reads only the tune columns shown,
    /// so an edit to anything else about a tune reads nothing again.
    nonisolated private static func lists(_ db: Database) throws -> [WidgetList] {
        let showArchived = ListContents.showsArchived(in: db)
        let lists = activeByPosition(try TuneList.fetchAll(db))
        let tunes = try ListTuneColumns.fetchAll(
            db,
            sql: """
                SELECT i.list_id, t.id, t.title, t.key, t.modes,
                    ut.archived_at IS NOT NULL AS is_archived
                FROM list_items i
                JOIN user_tunes ut ON ut.id = i.user_tune_id AND ut.deleted_at IS NULL
                JOIN tunes t ON t.id = ut.tune_id AND t.deleted_at IS NULL
                WHERE i.deleted_at IS NULL
                ORDER BY i.position, i.rowid
                """)
        let shown = Dictionary(grouping: tunes.filter { showArchived || !$0.isArchived }, by: \.listID)
        return lists.map { list in
            WidgetList(
                id: list.id, name: list.name,
                tunes: (shown[list.id] ?? []).map {
                    WidgetListTune(
                        id: $0.id, title: $0.title,
                        key: KeyModeText(key: $0.key, modes: $0.modes).map(WidgetTuneKey.init))
                })
        }
    }
}

/// The columns of a list's tune that a List widget row shows.
private struct ListTuneColumns: Decodable, FetchableRecord {
    let listID: String
    let id: String
    let title: String
    let key: String?
    let modes: [String]
    let isArchived: Bool

    enum CodingKeys: String, CodingKey {
        case listID = "list_id"
        case id, title, key, modes
        case isArchived = "is_archived"
    }
}

extension WidgetTuneKey {
    /// The key as the app's tune rows word it, for the List widget's key pill.
    fileprivate init(_ text: KeyModeText) {
        self.init(key: text.key, shown: text.shown, spoken: text.spoken)
    }
}
