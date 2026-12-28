import CrosstuneCommands
import CrosstuneDesign
import CrosstuneVocabulary
import Foundation

/// What a row of the review says under its title: the line it was read from, and every value that
/// Add stores or leaves out, so nothing is added or dropped that the person did not see.
@MainActor
struct ReviewRowText {
    let row: ReviewRow
    let isInCatalog: Bool
    let played: Set<String>

    /// Separates the parts of a line, as the app's other rows do.
    private static let separator = " · "

    /// The line that was read, when it is not only the title, then what to know about the row.
    var notes: String? {
        var parts: [String] = []
        if !row.tune.source.isEmpty, row.tune.source != row.trimmedTitle { parts.append(row.tune.source) }
        if !row.hasTitle {
            parts.append(TuneFormModel.titleRequired)
        } else if isInCatalog {
            parts.append(ImportCopy.alreadyInCatalog)
        }
        if row.shortened { parts.append(ImportCopy.shortenedNote) }
        return joined(parts)
    }

    /// The values that Add stores beside the title.
    var values: String? {
        let tune = row.tune
        return joined(
            keyAndModes
                + [tune.status.map(StatusStyle.label)].compactMap(\.self)
                + Vocabulary.instruments.compactMap {
                    tuningDisplay(tune.storedTunings(in: [:]), instrument: $0, namedFor: played)
                }
                + labelled(TuneFieldLabels.alternateTitles, tune.alternateTitles)
                + labelled(TuneFieldLabels.composer, tune.composerNames)
                + labelled(TuneFieldLabels.genre, tune.genre)
                + labelled(TuneFieldLabels.tuneType, tune.tuneType)
                + labelled(TuneFieldLabels.timeSignature, tune.timeSignature)
                + labelled(TuneFieldLabels.partStructure, tune.partStructure)
                + labelled(TuneFieldLabels.learnedFrom, tune.learnedFromNames)
                + labelled(TuneFieldLabels.learnedOn, tune.learnedOn)
                + labelled(TuneFieldLabels.notes, tune.notes)
                + labelled(LinkSheet.linkHeader, tune.links.map(\.url)))
    }

    /// The values that Add leaves out. A tuning with no instrument has no place in a tune.
    var notImported: String? {
        let tuning = row.tune.looseTuning.map { "\(TuneFieldLabels.tuning) \($0)" }
        let values = row.tune.notImported + [tuning].compactMap(\.self)
        return values.isEmpty ? nil : ImportCopy.notImported(values)
    }

    private var keyAndModes: [String] {
        let modes = row.tune.modes
        let key = KeyModeText(key: row.tune.key, modes: modes)
        // The key's name holds the first mode, except `other`, and holds nothing without a key.
        let nameHoldsMode = key != nil && modes.first.map(KeyModeText.isNamed) ?? true
        let labels = modes.enumerated().dropFirst(nameHoldsMode ? 1 : 0).map { part, mode in
            "\(TuneFieldLabels.partMode(part)): \(Vocabulary.modeLabels[mode] ?? mode)"
        }
        return [key?.name].compactMap(\.self) + labels
    }

    private func labelled(_ label: String, _ value: String?) -> [String] {
        value.map { ["\(label): \($0)"] } ?? []
    }

    private func labelled(_ label: String, _ values: [String]) -> [String] {
        values.isEmpty ? [] : labelled(label, values.joined(separator: ", "))
    }

    private func joined(_ parts: [String]) -> String? {
        parts.isEmpty ? nil : parts.joined(separator: Self.separator)
    }
}
