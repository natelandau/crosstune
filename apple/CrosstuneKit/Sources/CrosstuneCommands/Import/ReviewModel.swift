import CrosstuneStore
import CrosstuneVocabulary

/// A found tune as the person checks it before the import adds it.
public struct ReviewRow: Equatable, Sendable, Identifiable {
    /// Stays the same while the person edits the row, so an answer can name it.
    public let key: String
    public var tune: FoundTune
    /// Whether the import adds the row.
    public var included: Bool
    /// Whether the title was cut to the longest one a tune can have.
    public let shortened: Bool

    public var id: String { key }

    public init(key: String, tune: FoundTune, included: Bool = true, shortened: Bool = false) {
        self.key = key
        self.tune = tune
        self.included = included
        self.shortened = shortened
    }

    /// The row with the title, the performer, and the links of `named`, and its own values otherwise.
    public func named(as named: FoundTune) -> ReviewRow {
        var tune = tune
        tune.title = cutToTitleLimit(named.title)
        tune.performer = named.performer
        tune.links = named.links
        let isCut = tune.title.unicodeScalars.count < named.title.unicodeScalars.count
        return ReviewRow(key: key, tune: tune, included: included, shortened: isCut)
    }
}

/// The rows of a review, and how many tunes were past the most that one import adds.
public struct ReviewRows: Equatable, Sendable {
    public var rows: [ReviewRow]
    public let dropped: Int
}

/// A tune that the musician has, with their own row for it.
public struct CatalogTune: Equatable, Sendable, Identifiable {
    public let tune: Tune
    public let userTune: UserTune

    public var id: String { userTune.id }
    public var isArchived: Bool { userTune.archivedAt != nil }

    public init(tune: Tune, userTune: UserTune) {
        self.tune = tune
        self.userTune = userTune
    }
}

/// The most tunes that one import adds.
public let importTuneLimit = 500

/// Turns what a source gave into the rows that the person checks. Tunes with the same title stay
/// apart: only the person can say that two are one tune.
public func buildRows(_ tunes: [FoundTune]) -> ReviewRows {
    let rows = tunes.prefix(importTuneLimit).enumerated().map { index, found in
        var tune = found
        tune.title = cutToTitleLimit(found.title)
        let shortened = tune.title.unicodeScalars.count < found.title.unicodeScalars.count
        return ReviewRow(key: "row-\(index)", tune: tune, shortened: shortened)
    }
    return ReviewRows(rows: rows, dropped: tunes.count - rows.count)
}

/// The title cut to the longest one a tune can have. It counts code points, as the web client
/// does, so the cut can come inside a `Character`.
func cutToTitleLimit(_ title: String) -> String {
    String(scalars: title.unicodeScalars.prefix(Vocabulary.Limits.Tune.title))
}
