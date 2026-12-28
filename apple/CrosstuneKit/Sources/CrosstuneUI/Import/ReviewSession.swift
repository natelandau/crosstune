import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import GRDB
import Observation

/// The review of one import: the tunes that a source gave, the person's changes to them, and
/// where Add puts them.
@MainActor
@Observable
public final class ReviewSession {
    /// The list picker's choices. The new list's name is held apart, so switching away and back
    /// keeps what was typed.
    public enum ListKey: Hashable, Sendable {
        case none
        case new
        case existing(String)
    }

    public struct ListOption: Hashable, Sendable, Identifiable {
        public let id: String
        public let name: String
    }

    /// What a review needs from the store.
    struct Opening: Sendable {
        let newTuneStatus: String
        /// The instruments that are on in Settings.
        let played: Set<String>
        let lists: [ListOption]
        let catalog: CatalogNames

        nonisolated static func read(_ db: Database, userID: String) throws -> Self {
            let settings = try UserSettings.fetchOne(db, key: settingsID(clerkUserID: userID))
            let tunes = try Tune.filter(Tune.CodingKeys.deletedAt == nil).fetchAll(db)
            let userTunes = try UserTune.filter(UserTune.CodingKeys.deletedAt == nil).fetchAll(db)
            let userTuneByTune = Dictionary(userTunes.map { ($0.tuneID, $0) }) { first, _ in first }
            return Self(
                newTuneStatus: NewTuneDefaults(settings).status,
                played: settings.flatMap { $0.deletedAt == nil ? Set($0.instruments) : nil } ?? [],
                lists: activeByPosition(try TuneList.fetchAll(db)).map { ListOption(id: $0.id, name: $0.name) },
                catalog: CatalogNames(
                    tunes.compactMap { tune in
                        userTuneByTune[tune.id].map { CatalogTune(tune: tune, userTune: $0) }
                    }))
        }
    }

    /// Many lines that give one tune are likely a list in a shape the reader could not split.
    private static let longSingleRowLines = 20

    public private(set) var rows: [ReviewRow]
    /// How many tunes were past the most that one import adds.
    public let dropped: Int
    /// The status of every tune whose source gives none.
    public var defaultStatus: String
    public var listKey = ListKey.none
    public var listName: String
    public private(set) var lists: [ListOption]
    /// The instruments that are on in Settings.
    public private(set) var played: Set<String>
    /// The keys of the rows with the name of a tune in the catalog.
    private var keysInCatalog: Set<String> = []

    private let openedRows: [ReviewRow]
    private let openedStatus: String
    private let openedListName: String
    private let lineCount: Int
    private var catalog: CatalogNames
    private let store: CrosstuneStore
    private let analytics: AnalyticsClient

    init(_ read: ListRead, opening: Opening, store: CrosstuneStore, analytics: AnalyticsClient) {
        let built = buildRows(read.tunes.map(Self.withoutRefusedLinks))
        let settled = settleTunings(rows: built.rows, played: opening.played).rows
        rows = settled
        openedRows = settled
        dropped = built.dropped
        lineCount = read.lineCount
        defaultStatus = opening.newTuneStatus
        openedStatus = opening.newTuneStatus
        let openedListName = ImportCopy.listName(on: .now)
        listName = openedListName
        self.openedListName = openedListName
        lists = opening.lists
        played = opening.played
        catalog = opening.catalog
        self.store = store
        self.analytics = analytics
        findSameNames()
    }

    /// Takes the lists and the catalog as they are now, and keeps the person's changes.
    func refresh(_ opening: Opening) {
        lists = opening.lists
        if case .existing(let id) = listKey, !lists.contains(where: { $0.id == id }) { listKey = .none }
        played = opening.played
        catalog = opening.catalog
        findSameNames()
    }

    /// Whether the person changed anything in the review, so a new read would lose their work.
    var isEdited: Bool {
        rows != openedRows || defaultStatus != openedStatus || listKey != .none || listName != openedListName
    }

    /// Whether the review shows the help: nothing was read, or the source likely held more than
    /// the reader could use.
    public var showsHelp: Bool {
        rows.isEmpty || dropped > 0 || rows.contains(where: \.shortened)
            || (rows.count == 1 && lineCount > Self.longSingleRowLines)
    }

    /// Where the checked rows go, as Add writes it.
    public var list: ImportListChoice {
        switch listKey {
        case .none: .none
        case .new: .new(name: listName.trimmingCharacters(in: .whitespacesAndNewlines))
        case .existing(let id): .existing(listID: id)
        }
    }

    private var rowsToAdd: [ReviewRow] { rows.filter(\.included) }

    /// How many tunes Add would make: the checked rows with a title.
    public var count: Int { rowsToAdd.count(where: \.hasTitle) }

    /// Whether Add has something to write and all it needs: a title for every checked row, so none
    /// is left out in silence, and a name for a new list.
    public var isReadyToAdd: Bool {
        guard count > 0, rowsToAdd.allSatisfy(\.hasTitle) else { return false }
        if case .new(let name) = list { return !name.isEmpty }
        return true
    }

    /// The instruments that the checked rows have a tuning or a capo for, which Add turns on.
    private var instrumentsToTurnOn: [String] {
        let tunes = rowsToAdd.map(\.tune)
        return Vocabulary.instruments.filter { instrument in
            tunes.contains { $0.tunings[instrument]?.isEmpty == false || $0.capos[instrument] != nil }
        }
    }

    /// The instruments that are off in Settings and that Add turns on.
    public var newlyPlayed: [String] { instrumentsToTurnOn.filter { !played.contains($0) } }

    public func isInCatalog(_ row: ReviewRow) -> Bool { keysInCatalog.contains(row.key) }

    public func setTitle(_ title: String, row key: String) {
        guard let index = rows.firstIndex(where: { $0.key == key }) else { return }
        rows[index].tune.title = title
        findSameNames()
    }

    public func setIncluded(_ included: Bool, row key: String) {
        guard let index = rows.firstIndex(where: { $0.key == key }) else { return }
        rows[index].included = included
    }

    /// Unchecked rows too, so a note does not come and go with the check.
    private func findSameNames() {
        let everyRow = rows.map { row in
            var row = row
            row.included = true
            return row
        }
        let questions = sameNameQuestions(rows: everyRow, catalog: catalog, answers: [:])
        keysInCatalog = Set(
            questions.filter { question in
                question.candidates.contains { if case .catalog = $0 { true } else { false } }
            }.map(\.row))
    }

    func reportReviewed() {
        analytics.send(
            .importReviewed(
                reader: .plain, count: rows.count, duplicates: keysInCatalog.count,
                hasWarnings: rows.contains(where: \.shortened)))
    }

    /// Adds every checked row in one transaction.
    func add() async throws -> ImportResult {
        let rowsToAdd = rowsToAdd
        let list = list
        let plan = ImportPlan(
            tunes: rowsToAdd.map(newTune), list: list, turnOn: instrumentsToTurnOn, clerkUserID: store.userID)
        let result = try await Commands(store: store).importTunes(plan)
        if let listID = result.listID {
            analytics.send(
                result.listCreated
                    ? .listCreated(listID: listID, count: result.added)
                    : .tunesAddedToList(listID: listID, count: result.added))
        }
        analytics.send(
            .importCompleted(
                reader: .plain, added: result.added, skipped: rows.count - rowsToAdd.count, list: Self.kind(list)))
        return result
    }

    /// Moves each link that the API would refuse to what was not imported, so the person sees it.
    private static func withoutRefusedLinks(_ tune: FoundTune) -> FoundTune {
        var kept = tune
        kept.links = tune.links.filter { WebLink.isStorable($0.url) }
        kept.notImported += tune.links.filter { !WebLink.isStorable($0.url) }
            .map { "\(ColumnTarget.links.label) \($0.url)" }
        return kept
    }

    private func newTune(_ row: ReviewRow) -> PlannedTune {
        let found = row.tune
        return .new(
            row: row.key,
            tune: TuneInput(
                title: found.title, alternateTitles: found.alternateTitles, genre: found.genre, key: found.key,
                tuneType: found.tuneType, modes: found.modes, composerNames: found.composerNames,
                tunings: found.storedTunings(in: [:]), partStructure: found.partStructure,
                timeSignature: found.timeSignature),
            userTune: UserTuneInput(
                status: found.status ?? defaultStatus, learnedFromNames: found.learnedFromNames,
                learnedOn: found.learnedOn, notes: found.notes),
            links: found.links.map { found in
                var link = LinkSheetModel.input(found.url, resolved: nil)
                link.title = found.title
                return link
            })
    }

    private static func kind(_ list: ImportListChoice) -> ImportList {
        switch list {
        case .none: .none
        case .new: .new
        case .existing: .existing
        }
    }
}

extension ReviewRow {
    /// The title as a tune stores it, without the space around it.
    var trimmedTitle: String { tune.title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var hasTitle: Bool { !trimmedTitle.isEmpty }
}
