import CrosstuneVocabulary

/// What the person says about a row that has the same name as another tune.
public enum SameNameAnswer: Equatable, Sendable {
    /// The row is this tune, given by the ID of one of its candidates.
    case merge(with: String)
    case keepBoth
}

/// A tune that a row can be merged with.
public indirect enum SameNameCandidate: Equatable, Sendable, Identifiable {
    case catalog(CatalogTune)
    /// An earlier row of the same review, as the person sees it, without what was merged into it.
    case list(ReviewRow)

    public var id: String {
        switch self {
        case .catalog(let tune): tune.id
        case .list(let row): row.key
        }
    }

    public var isArchived: Bool {
        switch self {
        case .catalog(let tune): tune.isArchived
        case .list: false
        }
    }
}

/// Asks whether a row is the same tune as another with its name.
public struct SameNameQuestion: Equatable, Sendable, Identifiable {
    /// The key of the row.
    public let row: String
    public let candidates: [SameNameCandidate]
    public let answer: SameNameAnswer?

    public var id: String { row }
}

/// The catalog with its names already folded. A review looks for same names again at every edit,
/// and folding the names of thousands of tunes each time is slow.
public struct CatalogNames: Sendable {
    public let tunes: [CatalogTune]
    /// The tunes with each name, as indexes into `tunes`.
    fileprivate let tunesByName: [FoldedText: Set<Int>]
    /// The place of each tune in `tunes`.
    fileprivate let tunesByID: [String: Int]

    /// `tunes` is every tune not deleted, archived ones too.
    public init(_ tunes: [CatalogTune]) {
        self.tunes = tunes
        tunesByID = Dictionary(tunes.enumerated().map { ($1.id, $0) }) { first, _ in first }
        var tunesByName: [FoldedText: Set<Int>] = [:]
        for (index, entry) in tunes.enumerated() {
            for name in foldedNames(title: entry.tune.title, alternateTitles: entry.tune.alternateTitles) {
                tunesByName[name, default: []].insert(index)
            }
        }
        self.tunesByName = tunesByName
    }
}

extension CatalogNames: Equatable {
    /// Compares the tunes alone, since they decide the rest.
    public static func == (one: Self, other: Self) -> Bool { one.tunes == other.tunes }
}

private func foldedNames(title: String, alternateTitles: [String]) -> Set<FoldedText> {
    Set(([title] + alternateTitles).map { FoldedText(cutToTitleLimit($0)) }.filter { !$0.isEmpty })
}

/// The details that tell two rows with the same name apart, folded once to compare many times.
private struct DistinguishingDetails {
    private let key: String?
    private let modes: [String]
    private let looseTuning: FoldedText
    private let tunings: [String: FoldedText]
    private let tuneType: FoldedText

    init(_ tune: FoundTune) {
        key = filled(tune.key)
        modes = tune.modes
        looseTuning = FoldedText(tune.looseTuning ?? "")
        tunings = tune.tunings.mapValues(FoldedText.init)
        tuneType = FoldedText(tune.tuneType ?? "")
    }

    func differ(from other: Self) -> Bool {
        func differ(_ one: FoldedText, _ two: FoldedText) -> Bool { !one.isEmpty && !two.isEmpty && one != two }
        if let key, let otherKey = other.key, key != otherKey { return true }
        if !modes.isEmpty, !other.modes.isEmpty, modes != other.modes { return true }
        if differ(looseTuning, other.looseTuning) || differ(tuneType, other.tuneType) { return true }
        return tunings.contains { instrument, tuning in
            other.tunings[instrument].map { differ(tuning, $0) } ?? false
        }
    }
}

/// One pass over the rows of a review, in order. Each answer changes what the rows after it are
/// compared with.
private struct SameNamePass {
    /// A row that the import adds as a tune of its own, with what was merged into it.
    private struct TuneToAdd {
        let candidate: SameNameCandidate
        var tune: FoundTune
        var details: DistinguishingDetails
    }

    private let catalog: CatalogNames
    private var tunesToAdd: [TuneToAdd] = []
    private var tunesToAddByName: [FoldedText: Set<Int>] = [:]
    /// The catalog tunes that got a name from a row merged into them.
    private var mergedCatalogTunesByName: [FoldedText: Set<Int>] = [:]
    private(set) var questions: [SameNameQuestion] = []

    /// `answers` holds the answers given so far, by row key. `newAnswer` gives one in their place for a
    /// row with these candidates, or nil to keep the one that it has.
    init(
        rows: [ReviewRow], catalog: CatalogNames, answers: [String: SameNameAnswer],
        newAnswer: ([SameNameCandidate]) -> SameNameAnswer? = { _ in nil }
    ) {
        self.catalog = catalog
        for row in rows where row.included { read(row, answer: answers[row.key], newAnswer: newAnswer) }
    }

    private mutating func read(
        _ row: ReviewRow, answer: SameNameAnswer?, newAnswer: ([SameNameCandidate]) -> SameNameAnswer?
    ) {
        // Neither tells rows apart, and merging them costs time for every row
        var tune = row.tune
        tune.links = []
        tune.notImported = []
        let details = DistinguishingDetails(tune)
        let names = foldedNames(title: tune.title, alternateTitles: tune.alternateTitles)

        var catalogIndexes: Set<Int> = []
        var addedIndexes: Set<Int> = []
        for name in names {
            catalogIndexes.formUnion(catalog.tunesByName[name] ?? [])
            catalogIndexes.formUnion(mergedCatalogTunesByName[name] ?? [])
            addedIndexes.formUnion(tunesToAddByName[name] ?? [])
        }
        // The person chose the tune, not its name, so a rename leaves the answer.
        if case .merge(let id) = answer, let chosen = catalog.tunesByID[id] { catalogIndexes.insert(chosen) }
        let catalogMatches = catalogIndexes.sorted()
        let addedMatches = addedIndexes.sorted().filter { !tunesToAdd[$0].details.differ(from: details) }
        let candidates =
            catalogMatches.map { SameNameCandidate.catalog(catalog.tunes[$0]) }
            + addedMatches.map { tunesToAdd[$0].candidate }

        var mergedInto: Int?
        if !candidates.isEmpty {
            var given = newAnswer(candidates) ?? answer
            if case .merge(let id) = given {
                mergedInto = candidates.firstIndex { $0.id == id }
                if mergedInto == nil { given = nil }
            }
            questions.append(SameNameQuestion(row: row.key, candidates: candidates, answer: given))
        }

        guard let mergedInto else {
            for name in names { tunesToAddByName[name, default: []].insert(tunesToAdd.count) }
            tunesToAdd.append(TuneToAdd(candidate: .list(row), tune: tune, details: details))
            return
        }
        if mergedInto < catalogMatches.count {
            for name in names { mergedCatalogTunesByName[name, default: []].insert(catalogMatches[mergedInto]) }
        } else {
            let index = addedMatches[mergedInto - catalogMatches.count]
            for name in names { tunesToAddByName[name, default: []].insert(index) }
            tunesToAdd[index].tune.apply(mergeAdds(to: tunesToAdd[index].tune, from: tune))
            tunesToAdd[index].details = DistinguishingDetails(tunesToAdd[index].tune)
        }
    }
}

/// The questions to ask, in the order of the rows. `answers` holds those given so far, by row key.
public func sameNameQuestions(
    rows: [ReviewRow], catalog: CatalogNames, answers: [String: SameNameAnswer]
) -> [SameNameQuestion] {
    SameNamePass(rows: rows, catalog: catalog, answers: answers).questions
}

/// The answers after Merge All: every question with one candidate merges with it, and a question
/// with several keeps the answer that it had, or none.
public func mergeAllAnswers(
    rows: [ReviewRow], catalog: CatalogNames, answers: [String: SameNameAnswer]
) -> [String: SameNameAnswer] {
    let pass = SameNamePass(rows: rows, catalog: catalog, answers: answers) { candidates in
        candidates.count == 1 ? .merge(with: candidates[0].id) : nil
    }
    var answers = answers
    for question in pass.questions where question.candidates.count == 1 { answers[question.row] = question.answer }
    return answers
}
