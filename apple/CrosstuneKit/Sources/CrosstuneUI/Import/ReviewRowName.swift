import CrosstuneCommands
import CrosstuneVocabulary
import Foundation

/// What a screen reader calls one row of a review.
struct ReviewRowName: Equatable, Sendable {
    /// What the row's controls call it.
    let row: String
    /// The name of the field that holds the row's title.
    let titleField: String

    /// The names of each row, by its key. A row that shares its name says its place in the list too,
    /// so no two rows have controls with the same name.
    static func names(of rows: [ReviewRow]) -> [String: Self] {
        let folded = rows.map { FoldedText($0.shownName) }
        let counts = Dictionary(folded.map { ($0, 1) }, uniquingKeysWith: +)
        return Dictionary(
            uniqueKeysWithValues: rows.indices.map { index in
                let isRepeated = counts[folded[index], default: 0] > 1
                func named(_ name: String) -> String {
                    isRepeated ? ImportCopy.repeatedName(name, place: index + 1) : name
                }
                return (
                    rows[index].key,
                    Self(row: named(rows[index].shownName), titleField: named(TuneFieldLabels.title))
                )
            })
    }
}

extension ReviewRow {
    /// The title as a tune stores it, without the space around it.
    var trimmedTitle: String { tune.title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var hasTitle: Bool { !trimmedTitle.isEmpty }

    /// The title, or the text the row was read from when it has none.
    var shownName: String { hasTitle ? trimmedTitle : tune.source.trimmingCharacters(in: .whitespacesAndNewlines) }
}
