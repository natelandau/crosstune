import CrosstuneCommands
import CrosstuneVocabulary
import Foundation

/// What a screen reader calls the rows of a review.
enum ReviewRowNames {
    /// The name of each row, by its key. A row that shares its name says its place in the list too,
    /// so no two rows have controls with the same name.
    static func names(of rows: [ReviewRow]) -> [String: String] {
        let folded = rows.map { FoldedText($0.shownName) }
        let counts = Dictionary(folded.map { ($0, 1) }, uniquingKeysWith: +)
        return Dictionary(
            uniqueKeysWithValues: rows.indices.map { index in
                let name = rows[index].shownName
                let isRepeated = counts[folded[index], default: 0] > 1
                return (rows[index].key, isRepeated ? ImportCopy.repeatedName(name, place: index + 1) : name)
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
