import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary

/// What the person answered in a review, beside their edits to the rows.
struct ReviewAnswers: Equatable {
    /// By the key of the row.
    var sameNames: [String: SameNameAnswer] = [:]
    var looseTunings: LooseTuningAnswer?
    /// By the instrument that the tunings went to with no question.
    var changedInstruments: [String: LooseTuningAnswer] = [:]
}

/// What Add would write for the rows and answers of a review as they are now, and what it still
/// waits for.
struct ReviewOutcome {
    /// One tune that Add makes or merges.
    struct RowToWrite {
        let key: String
        /// With what other rows merged into it, and with its tuning settled.
        var tune: FoundTune
        /// The catalog tune that it merges into, or nil for a new tune.
        let target: CatalogTune?
    }

    let questions: [SameNameQuestion]
    /// Asks about the tunings that need an answer, answered or not.
    let tuningQuestion: LooseTuningQuestion?
    /// The instruments that got tunings with no question.
    let assumedTunings: [InstrumentTunings]
    /// The answers still in use. An answer to a question that went away would otherwise settle a
    /// later one, unseen.
    let answers: ReviewAnswers
    let rowsToWrite: [RowToWrite]
    /// The values that Add leaves out of each of ``rowsToWrite``, by the key of the row.
    let notImported: [String: [String]]
    /// What each merge into the catalog adds, after the merges before it.
    let mergeChanges: [String: MergeChange]
    /// The rows that merge into a row whose link is another one.
    let rowsMergingBothLinks: Set<String>
    /// How many questions have no answer and how many checked rows no title. The question about
    /// tunings counts as one.
    let leftToChoose: Int
    let addCount: Int
    let mergeCount: Int
    /// The instruments that a tuning or a capo is stored for.
    let storedInstruments: [String]

    /// - Parameter linkURLs: The addresses of the links that each catalog tune has, by tune ID.
    init(
        rows: [ReviewRow], catalog: CatalogNames, linkURLs: [String: [String]], played: Set<String>,
        answers: ReviewAnswers
    ) {
        questions = sameNameQuestions(rows: rows, catalog: catalog, answers: answers.sameNames)
        var (merged, bothLinks) = Self.mergeRows(rows.filter(\.included), questions: questions)
        rowsMergingBothLinks = bothLinks

        let settled = settleTunings(rows: merged.map { ReviewRow(key: $0.key, tune: $0.tune) }, played: played)
        tuningQuestion = settled.question
        assumedTunings = settled.assumed
        let used = ReviewAnswers(
            sameNames: Dictionary(
                uniqueKeysWithValues: questions.compactMap { question in question.answer.map { (question.row, $0) } }),
            looseTunings: settled.question == nil ? nil : answers.looseTunings,
            changedInstruments: answers.changedInstruments.filter { changed in
                settled.assumed.contains { $0.instrument == changed.key }
            })
        self.answers = used
        let choices = TuningChoices(
            played: played, answer: used.looseTunings, changedInstruments: used.changedInstruments)
        for index in merged.indices { merged[index].tune = choices.settle(merged[index].tune).tune }
        rowsToWrite = merged
        notImported = Dictionary(uniqueKeysWithValues: merged.map { ($0.key, $0.tune.notImported) })

        mergeChanges = Self.mergeChanges(merged, linkURLs: linkURLs)
        let open = Set(questions.filter { $0.answer == nil }.map(\.row))
            .union(rows.filter { $0.included && !$0.hasTitle }.map(\.key))
        leftToChoose = open.count + (settled.question != nil && used.looseTunings == nil ? 1 : 0)
        let decided = merged.filter { !open.contains($0.key) }
        mergeCount = decided.count { $0.target != nil }
        addCount = decided.count - mergeCount
        storedInstruments = Self.storedInstruments(merged, changes: mergeChanges)
    }

    /// Merges the rows that the person merged with an earlier row into that row.
    private static func mergeRows(
        _ rows: [ReviewRow], questions: [SameNameQuestion]
    ) -> (rows: [RowToWrite], bothLinks: Set<String>) {
        let questions = Dictionary(uniqueKeysWithValues: questions.map { ($0.row, $0) })
        var merged: [RowToWrite] = []
        var places: [String: Int] = [:]
        var bothLinks: Set<String> = []
        for row in rows {
            var target: CatalogTune?
            if let question = questions[row.key], case .merge(let id) = question.answer {
                switch question.candidates.first(where: { $0.id == id }) {
                case .catalog(let tune): target = tune
                case .list(let earlier):
                    guard let place = places[earlier.key] else { break }
                    let change = mergeAdds(to: merged[place].tune, from: row.tune)
                    if merged[place].tune.links.count == 1, row.tune.links.count == 1, change.added.links.count == 1 {
                        bothLinks.insert(row.key)
                    }
                    merged[place].tune.apply(change)
                    continue
                case nil: break
                }
            }
            places[row.key] = merged.count
            merged.append(RowToWrite(key: row.key, tune: row.tune, target: target))
        }
        return (merged, bothLinks)
    }

    private static func mergeChanges(
        _ rows: [RowToWrite], linkURLs: [String: [String]]
    ) -> [String: MergeChange] {
        var tunes: [String: (tune: CatalogTune, linkURLs: [String])] = [:]
        var changes: [String: MergeChange] = [:]
        for row in rows {
            guard let target = row.target else { continue }
            let current = tunes[target.id] ?? (target, linkURLs[target.tune.id] ?? [])
            let change = mergeAdds(to: current.tune, linkURLs: current.linkURLs, from: row.tune)
            changes[row.key] = change
            tunes[target.id] = (
                current.tune.applying(change), current.linkURLs + change.added.links.map(\.url)
            )
        }
        return changes
    }

    private static func storedInstruments(_ rows: [RowToWrite], changes: [String: MergeChange]) -> [String] {
        let stored = rows.map { changes[$0.key]?.added ?? $0.tune }
        return Vocabulary.instruments.filter { instrument in
            stored.contains { $0.tunings[instrument]?.nilIfBlank != nil || $0.capos[instrument] != nil }
        }
    }
}

extension ReviewOutcome {
    init(rows: [ReviewRow], answers: ReviewAnswers, opening: ReviewSession.Opening) {
        self.init(
            rows: rows, catalog: opening.catalog, linkURLs: opening.linkURLs, played: opening.played,
            answers: answers)
    }

    /// Works out the same rows and answers against the catalog as it is now.
    ///
    /// A Keep Both answer goes away when a catalog tune matches the row and did not before, since the
    /// person never saw that tune. A Merge answer names its tune, so it stays.
    func followingCatalog(_ opening: ReviewSession.Opening, rows: [ReviewRow]) -> ReviewOutcome {
        let next = ReviewOutcome(rows: rows, answers: answers, opening: opening)
        let seen = Dictionary(uniqueKeysWithValues: questions.map { ($0.row, $0.catalogTuneIDs) })
        let askedAgain = next.questions.filter {
            $0.answer == .keepBoth && !$0.catalogTuneIDs.isSubset(of: seen[$0.row] ?? [])
        }
        guard !askedAgain.isEmpty else { return next }
        var kept = next.answers
        for question in askedAgain { kept.sameNames[question.row] = nil }
        return ReviewOutcome(rows: rows, answers: kept, opening: opening)
    }

    /// The rows that merge into a catalog tune that no longer exists, by key, with the ID of that tune.
    func goneMergeTargets(in opening: ReviewSession.Opening) -> [String: String] {
        let catalogIDs = opening.catalogTuneIDs
        let targets = rowsToWrite.compactMap { row in row.target.map { (row.key, $0.id) } }
        return Dictionary(uniqueKeysWithValues: targets.filter { !catalogIDs.contains($0.1) })
    }
}

extension SameNameQuestion {
    fileprivate var catalogTuneIDs: Set<String> {
        Set(candidates.compactMap { if case .catalog(let tune) = $0 { tune.id } else { nil } })
    }
}

extension CatalogTune {
    /// The tune as it is once a merge has written `change`.
    fileprivate func applying(_ change: MergeChange) -> CatalogTune {
        var (tune, userTune) = (tune, userTune)
        tune.apply(change.tunePatch(for: tune))
        userTune.apply(change.userTunePatch)
        userTune.archivedAt = nil
        return CatalogTune(tune: tune, userTune: userTune)
    }
}
