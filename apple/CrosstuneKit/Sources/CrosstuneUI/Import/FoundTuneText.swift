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
            tunings(tune.storedTunings(in: [:]), played: played) + [
                tune.looseTuning?.nilIfBlank,
                tune.learnedFromNames.isEmpty ? nil : ImportCopy.learnedFrom(tune.learnedFromNames),
                tune.performer,
            ])
    }

    /// A catalog tune, to compare it with a found one.
    static func details(_ entry: CatalogTune, recordingCount: Int, played: Set<String>) -> String {
        joined(
            [KeyModeText.row(key: entry.tune.key, modes: entry.tune.modes)?.text]
                + tunings(entry.tune.tunings, played: played)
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
