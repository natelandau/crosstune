import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary

/// The lines about a tune in the review.
enum FoundTuneText {
    /// Separates the parts of a line, as the app's other rows do.
    private static let separator = " · "

    /// The key, the status, and ``otherDetails(_:played:)``. `status` is left out where it makes no
    /// difference.
    static func details(_ tune: FoundTune, status: String?, played: Set<String>) -> String {
        joined([
            KeyModeText.row(key: tune.key, modes: tune.modes)?.text, status.map(StatusStyle.label),
            otherDetails(tune, played: played),
        ])
    }

    /// What a row says that shows its key and status itself.
    static func otherDetails(_ tune: FoundTune, played: Set<String>) -> String {
        joined(
            tuningsAndSource(
                tunings(tune.storedTunings(in: [:]), played: played) + [tune.looseTuning?.nilIfBlank],
                learnedFromNames: tune.learnedFromNames) + [tune.performer])
    }

    /// The parts that a found tune and a catalog tune both show after the key, in one order.
    private static func tuningsAndSource(_ tunings: [String?], learnedFromNames: [String]) -> [String?] {
        tunings + [learnedFromNames.isEmpty ? nil : ImportCopy.learnedFrom(learnedFromNames)]
    }

    /// What a row shows under a column of its table: the tune's own value where the person can change
    /// it elsewhere on the row, else `written`, what the cell says.
    static func value(of tune: FoundTune, under target: ColumnTarget, written: String) -> String {
        switch target {
        case .tuning(let instrument):
            tuningDisplay(tune.storedTunings(in: [:]), instrument: instrument) ?? ""
        case .tunings:
            tunings(tune.storedTunings(in: [:]), played: Set(Vocabulary.instruments))
                .compactMap(\.self).joined(separator: ", ")
        case .modes: tune.modes.joined(separator: ", ")
        case .genre: tune.genre ?? ""
        case .tuneType: tune.tuneType ?? ""
        case .learnedFromNames: tune.learnedFromNames.joined(separator: ", ")
        default: written
        }
    }

    /// What a row says that has a column for each of `targets`: the rest of ``details(_:status:played:)``.
    static func details(
        _ tune: FoundTune, status: String?, played: Set<String>, besides targets: Set<ColumnTarget>
    ) -> String {
        var rest = tune
        if targets.contains(.key) { rest.key = nil }
        // The menu of the key shows the mode beside it.
        if targets.contains(.key) || targets.contains(.modes) { rest.modes = [] }
        for instrument in Vocabulary.instruments
        where targets.contains(.tunings) || targets.contains(.tuning(instrument: instrument)) {
            rest.tunings[instrument] = nil
            rest.capos[instrument] = nil
        }
        if targets.contains(.learnedFromNames) { rest.learnedFromNames = [] }
        return details(rest, status: targets.contains(.status) ? nil : status, played: played)
    }

    /// A catalog tune, to compare it with a found one.
    static func details(_ entry: CatalogTune, recordingCount: Int, played: Set<String>) -> String {
        joined(
            [KeyModeText.row(key: entry.tune.key, modes: entry.tune.modes)?.text]
                + tuningsAndSource(
                    tunings(entry.tune.tunings, played: played), learnedFromNames: entry.userTune.learnedFromNames)
                + [
                    StatusStyle.label(entry.userTune.status), entry.isArchived ? TuneRowText.archived : nil,
                    recordingCount > 0 ? StatsCopy.countRecordings(recordingCount) : nil,
                ])
    }

    /// What is wrong with a row, and what Add leaves out of it.
    static func notes(_ row: ReviewRow, notImported: [String], saysHardToRead: Bool) -> String {
        joined([
            row.included && !row.hasTitle ? TuneFormModel.titleRequired : nil,
            saysHardToRead && row.tune.hardToRead ? ImportCopy.hardToRead : nil,
            row.shortened ? ImportCopy.shortenedNote : nil,
            notImported.isEmpty ? nil : ImportCopy.notImported(notImported),
        ])
    }

    /// Each tuning, with its instrument's name when it can be for more than one.
    private static func tunings(_ tunings: JSONObject, played: Set<String>) -> [String?] {
        Vocabulary.instruments.map { instrument in
            tuningDisplay(tunings, instrument: instrument, namedFor: played == [instrument] ? nil : played)
        }
    }

    private static func joined(_ parts: [String?]) -> String {
        parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: separator)
    }
}
