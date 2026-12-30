import CrosstuneCommands
import CrosstuneVocabulary

/// One question about a row with the name of another tune, with everything that the page says about
/// it. Its texts are made only for the questions on screen.
struct SameNameEntry: Equatable, Identifiable {
    let question: SameNameQuestion
    let row: ReviewRow
    /// What the controls call the row.
    let name: String
    /// The row's place in the list, counted from 1.
    let place: Int
    /// The place of each candidate that is a row of the list.
    let candidatePlaces: [Int?]
    /// How many recordings each candidate has.
    let recordingCounts: [Int]
    /// What the merge that the person chose writes into the catalog.
    let change: MergeChange?
    let mergesBothLinks: Bool
    /// Whether the row's tuning still needs an answer.
    let isTuningWaiting: Bool
    let played: Set<String>
    let isFromPlaylist: Bool

    var id: String { row.key }

    /// One of the tunes that the question compares.
    struct Line: Equatable, Identifiable {
        let id: String
        let label: String
        /// Nil when it has the row's own title.
        let title: String?
        let details: String
        /// Whether the person chose it from several.
        let isChosen: Bool

        var text: String { title.map { "\($0) · \(details)" } ?? details }
    }

    var isMerged: Bool { mergedID != nil }
    var keepsBoth: Bool { question.answer == .keepBoth }

    private var mergedID: String? {
        if case .merge(let id) = question.answer { id } else { nil }
    }

    /// The row's own line.
    var ownLine: Line {
        let isInList = candidatePlaces.contains { $0 != nil }
        return Line(
            id: row.key, label: isInList ? label(ofPlace: place) : ImportCopy.thisList, title: nil,
            details: orNone(FoundTuneText.details(row.tune, status: nil, played: played)), isChosen: false)
    }

    /// One line for each candidate, in the order of the question.
    @MainActor var candidateLines: [Line] {
        question.candidates.enumerated().map { index, candidate in
            let title: String
            let details: String
            switch candidate {
            case .catalog(let tune):
                title = tune.tune.title
                details = FoundTuneText.details(tune, recordingCount: recordingCounts[index], played: played)
            case .list(let row):
                title = row.trimmedTitle
                details = FoundTuneText.details(row.tune, status: nil, played: played)
            }
            return Line(
                id: candidate.id,
                label: candidatePlaces[index].map(label) ?? ImportCopy.yourCatalog,
                // Another name of the tune can be the one that matches.
                title: sameText(title, row.tune.title) ? nil : title, details: orNone(details),
                isChosen: question.candidates.count > 1 && candidate.id == mergedID)
        }
    }

    /// What the answer does, or nil without one.
    var note: String? {
        guard let mergedID else {
            return keepsBoth
                ? ImportCopy.keepsBoth(row.trimmedTitle, candidates: question.candidates.count) : nil
        }
        if case .list = question.candidates.first(where: { $0.id == mergedID }) {
            return mergesBothLinks ? ImportCopy.mergesBothLinks : ImportCopy.mergesIntoOne
        }
        return change.flatMap { ImportCopy.merges($0, isTuningWaiting: isTuningWaiting, played: played) }
    }

    private func label(ofPlace place: Int) -> String {
        isFromPlaylist ? ImportCopy.trackOfPlaylist(place) : ImportCopy.tuneOfList(place)
    }

    private func orNone(_ details: String) -> String { details.isEmpty ? ImportCopy.noDetails : details }
}
