import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import Foundation
import GRDB
import Observation

/// The review of one import: the tunes that a source gave, the person's changes and answers about
/// them, and where Add puts them.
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
    struct Opening: Sendable, Equatable {
        let newTuneStatus: String
        /// The instruments that are on in Settings.
        let played: Set<String>
        let lists: [ListOption]
        let catalog: CatalogNames
        /// The addresses of each catalog tune's links, by tune ID.
        let linkURLs: [String: [String]]
        /// How many recordings each catalog tune has, by tune ID.
        let recordingCounts: [String: Int]
        /// The types that the catalog uses, most used first.
        let tuneTypes: [String]
        /// See ``MetaKey/aiReadingTurnedOff``.
        let isAIReadingTurnedOff: Bool

        nonisolated static func read(_ db: Database, userID: String) throws -> Self {
            let settings = try UserSettings.fetchOne(db, key: settingsID(clerkUserID: userID))
            let tunes = try Tune.filter(Tune.CodingKeys.deletedAt == nil).fetchAll(db)
            let userTunes = try UserTune.filter(UserTune.CodingKeys.deletedAt == nil).fetchAll(db)
            // Only the columns in use, since a review that follows the store reads them again at each
            // change of one.
            let links = try RecordingLink.filter(RecordingLink.CodingKeys.deletedAt == nil)
                .select(RecordingLink.CodingKeys.tuneID, RecordingLink.CodingKeys.url)
                .asRequest(of: Row.self).fetchAll(db)
                .map { row -> (tuneID: String, url: String) in
                    (row[RecordingLink.CodingKeys.tuneID.rawValue], row[RecordingLink.CodingKeys.url.rawValue])
                }
            let recordedTuneIDs =
                try Recording
                .filter(Recording.CodingKeys.deletedAt == nil && Recording.CodingKeys.tuneID != nil)
                .select(Recording.CodingKeys.tuneID, as: String.self).fetchAll(db)
            let userTuneByTune = Dictionary(userTunes.map { ($0.tuneID, $0) }) { first, _ in first }
            let catalogTunes = tunes.compactMap { tune in
                userTuneByTune[tune.id].map { CatalogTune(tune: tune, userTune: $0) }
            }
            return Self(
                newTuneStatus: NewTuneDefaults(settings).status,
                played: settings.flatMap { $0.deletedAt == nil ? Set($0.instruments) : nil } ?? [],
                lists: activeByPosition(try TuneList.fetchAll(db)).map { ListOption(id: $0.id, name: $0.name) },
                catalog: CatalogNames(catalogTunes),
                linkURLs: Dictionary(grouping: links, by: \.tuneID).mapValues { $0.map(\.url) },
                recordingCounts: Dictionary(recordedTuneIDs.map { ($0, 1) }, uniquingKeysWith: +),
                tuneTypes: TuneSuggestions.catalogTypes(tunes),
                isAIReadingTurnedOff: try MetaKey.aiReadingTurnedOff.value(in: db) ?? false)
        }

        /// Reads it off the main actor, in a read of its own.
        nonisolated static func read(from store: CrosstuneStore) async throws -> Self {
            try await store.read { db in try read(db, userID: store.userID) }
        }

        nonisolated var catalogTuneIDs: Set<String> { Set(catalog.tunes.map(\.id)) }

        /// Whether `key` names a list that no longer exists.
        nonisolated func lacksList(_ key: ListKey) -> Bool {
            guard case .existing(let id) = key else { return false }
            return !lists.contains { $0.id == id }
        }
    }

    /// Thrown by ``add()`` when a change of the catalog or of Settings leaves the person something to
    /// check first. Nothing is written.
    struct ReviewChanged: Error {}

    /// What the transaction of ``add()`` did.
    private enum Attempt: Sendable {
        case written(ImportResult)
        case changed(Opening)
        /// The chosen list, or a catalog tune that a row merges into, was deleted.
        case choicesGone(Opening)
    }

    /// Many lines that give one tune are likely a list in a shape the reader could not split.
    private static let longSingleRowLines = 20

    /// Differs for each read of a source. Two reads give their rows the same keys, so a view that
    /// keeps something open for a row must belong to one review.
    let id = UUID()
    /// The rows with the person's edits. A tuning with no instrument stays as the source gave it,
    /// so another answer about it can still move it.
    public private(set) var rows: [ReviewRow]
    private(set) var answers = ReviewAnswers()
    /// What Add would write now. Every change to a row, an answer, or the catalog works it out again.
    private(set) var outcome: ReviewOutcome
    /// What the controls of each row call it, by the row's key.
    private(set) var names: [String: ReviewRowName]
    /// How many tunes were past the most that one import adds.
    public let dropped: Int
    public var listKey = ListKey.none {
        // A new choice settles what became of a deleted list.
        didSet {
            hasLostList = false
            // A menu that was open before a deletion can still give the deleted list.
            dropDeletedList()
        }
    }
    public var listName: String
    /// The name that a new list gets when the person gives none.
    let suggestedListName: String
    /// Runs when the last thing that Add waited for is settled.
    @ObservationIgnored var onReadyToAdd: () -> Void = {}
    /// Runs at each change, before the page shows it, for a page that keeps the person's place.
    @ObservationIgnored var onWillChange: (Change) -> Void = { _ in }

    /// What a change of the review is, as far as the place of the page depends on it.
    enum Change: Equatable {
        /// An answer to a question.
        case answer
        /// Another title for the row with this key.
        case title(row: String)
        case other
    }

    /// What the review read from the store last.
    private var opening: Opening
    /// True from the start of a write. It stays true after one that worked, since the tunes that the
    /// import wrote would match their own rows.
    @ObservationIgnored private var ignoresStoreChanges = false
    /// Which call of ``followStore()`` the review listens to. It changes after each other read of the
    /// store, since a value on its way from the old call can be older than that read. The first
    /// value of a new call never is.
    private(set) var followID = UUID()
    /// The rows that lost their merge because its tune was deleted, by key, with the ID of that tune.
    /// ``add()`` says so once before it writes them as new tunes, unless the person gives the row a
    /// new answer or title first. An unchecked row stays here until it is checked again.
    @ObservationIgnored private var lostMerges: [String: String] = [:]
    /// Whether the chosen list was deleted. ``add()`` says so once before it writes the tunes without
    /// it, unless the person chooses again first.
    @ObservationIgnored private var hasLostList = false
    private var openedRows: [ReviewRow]
    private let lineCount: Int
    /// Whether the tunes were pasted, which the help is about.
    private let isPasted: Bool
    let source: ImportSourceKind
    let reader: ImportReader
    /// Where the playlist is that the tunes came from, or nil for any other source.
    let playlistService: PlaylistLink?
    /// What became of the list that the tunes came from, when the device likely read it badly.
    let untidyText: UntidyTextResult?
    /// Whether the review was reported, or needs no report as one of the same tunes was.
    @ObservationIgnored private(set) var isReportSettled = false
    private let store: CrosstuneStore
    private let analytics: AnalyticsClient

    /// - Parameter unreadCount: How many tunes the source holds past the ones in `read`.
    init(
        _ read: ListRead, unreadCount: Int = 0, source: ImportSourceKind = .paste, reader: ImportReader = .plain,
        isPasted: Bool = true, playlist: ReviewedPlaylist? = nil, untidyText: UntidyTextResult? = nil,
        opening: Opening, store: CrosstuneStore, analytics: AnalyticsClient
    ) {
        let built = buildRows(read.tunes.map(Self.withoutRefusedLinks))
        rows = built.rows
        openedRows = built.rows
        dropped = built.dropped + unreadCount
        lineCount = read.lineCount
        self.isPasted = isPasted
        self.source = source
        self.reader = reader
        playlistService = playlist?.service
        self.untidyText = untidyText
        suggestedListName =
            playlist?.name?.cappedCodePoints(Vocabulary.Limits.List.name) ?? ImportCopy.listName(on: .now)
        listName = suggestedListName
        self.opening = opening
        self.store = store
        self.analytics = analytics
        outcome = ReviewOutcome(rows: built.rows, answers: ReviewAnswers(), opening: opening)
        names = ReviewRowName.names(of: built.rows)
    }

    /// Works out the review again after the person changed a row or an answer. Call it after every
    /// such change.
    private func update(_ change: Change = .other) {
        onWillChange(change)
        let wasReady = isReadyToAdd
        show(ReviewOutcome(rows: rows, answers: answers, opening: opening))
        // A new answer settles what became of the row.
        lostMerges = lostMerges.filter { answers.sameNames[$0.key] == nil }
        let names = ReviewRowName.names(of: rows)
        if names != self.names { self.names = names }
        if !wasReady, isReadyToAdd { onReadyToAdd() }
    }

    private func show(_ outcome: ReviewOutcome) {
        self.outcome = outcome
        if answers != outcome.answers { answers = outcome.answers }
    }

    /// Takes the store as it is now, from a read of the caller's own.
    func refresh(_ opening: Opening) {
        followID = UUID()
        take(opening)
    }

    /// The person's edits stay, and so do the answers that still fit.
    private func take(_ opening: Opening) {
        guard opening != self.opening else { return }
        onWillChange(.other)
        let wasReady = isReadyToAdd
        lostMerges.merge(outcome.goneMergeTargets(in: opening)) { _, new in new }
        // A tune that came back is offered again.
        if !lostMerges.isEmpty {
            let catalogIDs = opening.catalogTuneIDs
            lostMerges = lostMerges.filter { !catalogIDs.contains($0.value) }
        }
        self.opening = opening
        dropDeletedList()
        show(outcome.followingCatalog(opening, rows: rows))
        if !wasReady, isReadyToAdd { onReadyToAdd() }
    }

    /// Keeps the chosen list one that exists. Call it after every change of the choice or the lists.
    private func dropDeletedList() {
        guard opening.lacksList(listKey) else { return }
        listKey = .none
        hasLostList = true
    }

    /// Keeps the review up to date with the catalog and Settings until the task is cancelled. Call it
    /// again for each new ``followID``.
    func followStore() async {
        let (followID, userID) = (followID, store.userID)
        let openings = ValueObservation.tracking { db in try Opening.read(db, userID: userID) }
            .removeDuplicates()
            .values(in: store.database)
        do {
            for try await opening in openings { storeChanged(opening, followID: followID) }
        } catch is CancellationError {
        } catch {
            ImportLog.failure("The review stopped following the store", error)
        }
    }

    /// Takes a value that the ``followStore()`` with this ID read.
    func storeChanged(_ opening: Opening, followID: UUID) {
        guard !ignoresStoreChanges, followID == self.followID else { return }
        take(opening)
    }

    /// The places of the rows that a link can still name. A row that ever got a title from the list, AI,
    /// or a link is not one of them, since the person cleared it. The tunes of a table and of a playlist
    /// come with their titles.
    private var untitledPlaces: [Int] {
        guard reader != .table, playlistService == nil else { return [] }
        return rows.indices.filter { rows[$0].tune.title.isEmpty && openedRows[$0].tune.title.isEmpty }
    }

    /// The tunes to look links up for. Give them to ``nameUntitledTunes(_:)`` in the same order.
    var untitledTunes: [FoundTune] { untitledPlaces.map { rows[$0].tune } }

    /// Takes the names that a later lookup gave to ``untitledTunes``. Every other row, edit, and answer
    /// stays, and the names do not count as edits.
    func nameUntitledTunes(_ tunes: [FoundTune]) {
        var hasChanged = false
        for (index, named) in zip(untitledPlaces, tunes) where named != rows[index].tune {
            rows[index] = rows[index].named(as: named)
            openedRows[index] = openedRows[index].named(as: named)
            hasChanged = true
        }
        if hasChanged { update() }
    }

    /// Whether the person changed or answered anything, so a new read would lose their work.
    var isEdited: Bool {
        hasWorkOnRows || listKey != .none || listName != suggestedListName
    }

    /// Whether the person changed or answered anything about the tunes, or lost a merge that they
    /// were not told about yet. The list is not a part of it: see ``continueWork(of:)``.
    var hasWorkOnRows: Bool { rows != openedRows || answers != ReviewAnswers() || !lostMerges.isEmpty }

    /// Takes over what does not depend on the rows from an earlier review of the same table: the list
    /// and its name, a list that was lost, and whether the review was reported.
    func continueWork(of earlier: ReviewSession) {
        listKey = earlier.listKey
        if earlier.listName != earlier.suggestedListName { listName = earlier.listName }
        if earlier.hasLostList { hasLostList = true }
        isReportSettled = earlier.isReportSettled
    }

    /// Whether the review shows the help: nothing was read, or the source likely held more than
    /// the reader could use.
    public var showsHelp: Bool {
        isPasted
            && (rows.isEmpty || dropped > 0 || rows.contains(where: \.shortened)
                || (rows.count == 1 && lineCount > Self.longSingleRowLines))
    }

    /// Whether the tunes are of a list that would have gone to AI and did not get an answer, by nothing
    /// that the person chose. Without tunes there is nothing to check.
    var lacksAIReading: Bool {
        !rows.isEmpty && untidyText?.notReadByAI?.failure != nil && !opening.isAIReadingTurnedOff
    }

    // MARK: What Add waits for

    /// How many questions have no answer and how many checked rows no title.
    public var leftToChoose: Int { outcome.leftToChoose }
    /// How many new tunes Add makes.
    public var addCount: Int { outcome.addCount }
    /// How many rows Add merges into tunes of the catalog.
    public var mergeCount: Int { outcome.mergeCount }

    /// Whether Add has something to write, and nothing is left to choose.
    public var isReadyToAdd: Bool { leftToChoose == 0 && !outcome.rowsToWrite.isEmpty }

    // MARK: Rows

    /// The status of every tune whose source gives none.
    var defaultStatus: String { opening.newTuneStatus }
    /// The instruments that are on in Settings.
    public var played: Set<String> { opening.played }
    /// The types that the catalog uses, most used first.
    var tuneTypes: [String] { opening.tuneTypes }

    /// Changes one row. An edited title takes the answer about it away, so the person is asked
    /// about the new name.
    func change(row key: String, _ change: (inout FoundTune) -> Void) {
        guard let index = rows.firstIndex(where: { $0.key == key }) else { return }
        let row = rows[index]
        var tune = row.tune
        change(&tune)
        // By code point, as the import rules compare titles.
        let keepsTitle = tune.title.unicodeScalars.elementsEqual(row.tune.title.unicodeScalars)
        if keepsTitle {
            guard tune != row.tune else { return }
            rows[index].tune = tune
        } else {
            tune.title = tune.title.cappedCodePoints(Vocabulary.Limits.Tune.title)
            // The new title replaces the cut one, so the row no longer says that it was cut.
            rows[index] = ReviewRow(key: key, tune: tune, included: row.included)
            answers.sameNames[key] = nil
            lostMerges[key] = nil
        }
        update(keepsTitle ? .other : .title(row: key))
    }

    public func setTitle(_ title: String, row key: String) {
        change(row: key) { $0.title = title }
    }

    public func setIncluded(_ included: Bool, row key: String) {
        guard let index = rows.firstIndex(where: { $0.key == key }), rows[index].included != included else { return }
        rows[index].included = included
        update()
    }

    /// Carries a person's new name into every row, since the rows hold the name too.
    func renameLearnedFrom(_ rename: NameRename) {
        for index in rows.indices {
            rows[index].tune.learnedFromNames = rename.applied(to: rows[index].tune.learnedFromNames)
        }
        update()
    }

    /// Numbers the photos of the tunes again after the one with `number` was let go. It had no tunes.
    func photoWasRemoved(number: Int) {
        func renumbered(_ rows: [ReviewRow]) -> [ReviewRow] {
            rows.map { row in
                var row = row
                row.tune.page = row.tune.page.map { $0 > number ? $0 - 1 : $0 }
                return row
            }
        }
        openedRows = renumbered(openedRows)
        rows = renumbered(rows)
        update()
    }

    /// The values that Add leaves out of a row. A merge can leave out a tuning that the row alone
    /// would keep.
    func notImported(_ row: ReviewRow) -> [String] {
        outcome.notImported[row.key] ?? tuningChoices.settle(row.tune).tune.notImported
    }

    // MARK: Same names

    /// The questions about rows with the name of another tune, answered ones included.
    var questions: [SameNameQuestion] { outcome.questions }

    func answer(_ answer: SameNameAnswer, row key: String) {
        // A menu that was open before a deletion can still give the deleted tune.
        if case .merge(let id) = answer, !opening.catalogTuneIDs.contains(id), !rows.contains(where: { $0.key == id }) {
            lostMerges[key] = id
        }
        answers.sameNames[key] = answer
        update(.answer)
    }

    /// Merges every row that has one match. A row with several stays open.
    func mergeAll() {
        answers.sameNames = mergeAllAnswers(rows: rows, catalog: opening.catalog, answers: answers.sameNames)
        update(.answer)
    }

    func keepBothForAll() {
        // For every row, since a merge that ends can bring a question back.
        answers.sameNames = Dictionary(uniqueKeysWithValues: rows.map { ($0.key, .keepBoth) })
        update(.answer)
    }

    /// What the merge of a row into a catalog tune writes, or nil when the row does not merge.
    func mergeChange(row key: String) -> MergeChange? { outcome.mergeChanges[key] }

    /// Whether the row merges into a row that gave another link.
    func mergesBothLinks(row key: String) -> Bool { outcome.rowsMergingBothLinks.contains(key) }

    /// Everything that the page says about one question.
    func sameNameEntry(_ question: SameNameQuestion, places: [String: Int]) -> SameNameEntry? {
        guard let place = places[question.row] else { return nil }
        let row = rows[place]
        return SameNameEntry(
            question: question, row: row, name: names[row.key]?.row ?? "", place: place + 1,
            candidatePlaces: question.candidates.map { candidate in places[candidate.id].map { $0 + 1 } },
            recordingCounts: question.candidates.map { candidate in
                if case .catalog(let tune) = candidate { opening.recordingCounts[tune.tune.id] ?? 0 } else { 0 }
            },
            change: mergeChange(row: row.key), mergesBothLinks: mergesBothLinks(row: row.key),
            isTuningWaiting: tuningChoices.settle(row.tune).isWaiting, played: played,
            isFromPlaylist: playlistService != nil)
    }

    /// Where each row is in ``rows``, by its key.
    var rowPlaces: [String: Int] {
        Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.key, $0) })
    }

    // MARK: Tunings

    /// What decides about the tunings that name no instrument, for a row to work out its own.
    var tuningChoices: TuningChoices {
        TuningChoices(
            played: played, answer: answers.looseTunings, changedInstruments: answers.changedInstruments)
    }

    var tuningQuestion: LooseTuningQuestion? { outcome.tuningQuestion }
    var assumedTunings: [InstrumentTunings] { outcome.assumedTunings }

    var instrumentsWithEveryTuning: [String] { tuningQuestion?.instrumentsWithEveryTuning ?? [] }

    func answerTunings(_ answer: LooseTuningAnswer) {
        answers.looseTunings = answer
        update(.answer)
    }

    /// Sends the tunings that went to `assumed` with no question somewhere else.
    func changeInstrument(_ assumed: String, to answer: LooseTuningAnswer) {
        answers.changedInstruments[assumed] = answer == .instrument(assumed) ? nil : answer
        update(.answer)
    }

    /// Sets one instrument's tuning and capo on a row, and keeps where an answer placed its other
    /// tuning. `keepsLooseTuning` is for a row that shows that tuning in a field of its own.
    func setTuning(_ values: TuningValues, instrument: String, row key: String, keepsLooseTuning: Bool = false) {
        guard let row = rows.first(where: { $0.key == key }) else { return }
        let settled = tuningChoices.settle(row.tune)
        let base = keepsLooseTuning || settled.given == .dontImport ? row.tune : settled.tune
        change(row: key) { tune in
            tune = base
            tune.tunings[instrument] = values.tuning.isEmpty ? nil : values.tuning
            tune.capos[instrument] = values.capo
        }
    }

    /// The instruments that are off in Settings and that Add turns on.
    public var newlyPlayed: [String] { outcome.storedInstruments.filter { !played.contains($0) } }

    // MARK: Every tune

    func status(of row: ReviewRow) -> String { row.tune.status ?? defaultStatus }

    /// The status that every row has, or nil when they differ.
    var sharedStatus: String? {
        guard let first = rows.first.map(status) else { return defaultStatus }
        return rows.allSatisfy { status(of: $0) == first } ? first : nil
    }

    func setStatusForAll(_ status: String) {
        for index in rows.indices { rows[index].tune.status = status }
        update()
    }

    public var lists: [ListOption] { opening.lists }

    /// Where the checked rows go, as Add writes it.
    public var list: ImportListChoice {
        switch listKey {
        case .none: .none
        case .new: .new(name: listName.nilIfBlank ?? suggestedListName)
        case .existing(let id): .existing(listID: id)
        }
    }

    // MARK: Adding

    /// Reports the review, once, unless `isNew` says that a review of the same tunes was reported.
    func settleReport(isNew: Bool) {
        guard !isReportSettled else { return }
        isReportSettled = true
        guard isNew else { return }
        analytics.send(
            .importReviewed(
                source: source, reader: reader, count: rows.count, duplicates: questions.count,
                hasWarnings: rows.contains(where: \.shortened)))
    }

    /// Adds and merges every checked row in one transaction. When the catalog or Settings changed
    /// since the person answered, so that a row asks something or a choice is gone, nothing is written
    /// and the review shows the change.
    ///
    /// - Throws: ``CommandError/importTargetsGone(rows:)`` once for each deletion of a tune that a row
    ///   merged into, then ``CommandError/listNotFound`` once when the chosen list was deleted, and
    ///   ``ReviewChanged`` when a row asks something new.
    func add() async throws -> ImportResult {
        if let error = lostChoiceError() { throw error }
        let list = list
        let plan = ImportPlan(
            tunes: outcome.rowsToWrite.map(planned), list: list, turnOn: outcome.storedInstruments,
            clerkUserID: store.userID)
        ignoresStoreChanges = true
        let attempt: Attempt
        do {
            attempt = try await write(plan)
        } catch {
            endFailedWrite()
            throw error
        }
        let result: ImportResult
        switch attempt {
        case .written(let written): result = written
        case .choicesGone(let opening):
            endFailedWrite(with: opening)
            throw lostChoiceError() ?? ReviewChanged()
        case .changed(let opening):
            endFailedWrite(with: opening)
            throw ReviewChanged()
        }
        if let listID = result.listID {
            let count = result.addedToList
            if result.listCreated {
                analytics.send(.listCreated(listID: listID, count: count))
            } else if count > 0 {
                analytics.send(.tunesAddedToList(listID: listID, count: count))
            }
        }
        analytics.send(
            .importCompleted(
                source: source, reader: reader, added: result.added, merged: result.merged,
                skipped: rows.count { !$0.included }, list: Self.kind(list)))
        return result
    }

    /// Reads the store and writes the plan in one transaction, so no tune can arrive between the check
    /// and the write.
    private func write(_ plan: ImportPlan) async throws -> Attempt {
        let (rows, outcome, listKey, userID) = (rows, outcome, listKey, store.userID)
        return try await store.write { writer in
            let opening = try Opening.read(writer.db, userID: userID)
            guard outcome.goneMergeTargets(in: opening).isEmpty, !opening.lacksList(listKey) else {
                return .choicesGone(opening)
            }
            guard outcome.followingCatalog(opening, rows: rows).leftToChoose == 0 else {
                return .changed(opening)
            }
            return .written(try writer.importTunes(plan))
        }
    }

    /// Takes what the failed write read. The new ``followID`` brings a change that came during it.
    private func endFailedWrite(with opening: Opening? = nil) {
        ignoresStoreChanges = false
        refresh(opening ?? self.opening)
    }

    /// Names the checked rows that lost their merge, or then the lost list, and counts them as said.
    /// Nil when no choice is lost.
    private func lostChoiceError() -> (any Error)? {
        let lostRows = rows.filter { $0.included && lostMerges[$0.key] != nil }.map(\.key)
        guard lostRows.isEmpty else {
            for key in lostRows { lostMerges[key] = nil }
            return CommandError.importTargetsGone(rows: lostRows)
        }
        guard hasLostList else { return nil }
        hasLostList = false
        return CommandError.listNotFound
    }

    /// Moves each link that the API would refuse to what was not imported, so the person sees it.
    private static func withoutRefusedLinks(_ tune: FoundTune) -> FoundTune {
        var kept = tune
        kept.links = tune.links.filter { isStorable($0) }
        kept.notImported += tune.links.filter { !isStorable($0) }
            .map { "\(ColumnTarget.links.label) \($0.url)" }
        return kept
    }

    /// Checks the address as it is stored, which escaped characters can make longer.
    private static func isStorable(_ link: FoundLink) -> Bool {
        WebLink.isStorable(link.url) && WebLink.isStorable(unresolvedLink(link.url).url)
    }

    private func planned(_ row: ReviewOutcome.RowToWrite) -> PlannedTune {
        var found = row.tune
        found.genre = found.genre?.nilIfBlank
        found.tuneType = found.tuneType?.nilIfBlank
        found.tunings = found.tunings.compactMapValues(\.nilIfBlank)
        let links = found.links.map { found in
            var link = LinkSheetModel.input(found.url, resolved: nil)
            link.title = found.title
            return link
        }
        if let target = row.target {
            return .merge(row: row.key, userTuneID: target.id, found: found, links: links)
        }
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
            links: links)
    }

    private static func kind(_ list: ImportListChoice) -> ImportList {
        switch list {
        case .none: .none
        case .new: .new
        case .existing: .existing
        }
    }
}
