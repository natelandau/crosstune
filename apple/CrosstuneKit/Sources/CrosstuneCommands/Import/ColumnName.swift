import CrosstuneVocabulary

/// What the name of a column means. Some names need the other columns to settle them.
enum ColumnName: Equatable {
    /// Always this value of a tune.
    case target(ColumnTarget)
    /// Titles, or the names of people.
    case name
    /// Titles, or the numbers of tracks.
    case track
    /// Titles, or the name of a type in a list of tunes.
    case song
    /// Names of people, or links.
    case source
    /// A tuning column for one of these instruments.
    case tuning(instruments: [String])
    /// Only an instrument, which is a tuning column when its values are tunings.
    case instrument([String])

    /// Reads a cell's text, or gives nil when it is not a known name.
    init?(_ text: String) {
        let name = Self.comparable(text)
        guard !name.isEmpty, let known = Self.known[name] else { return nil }
        self = known
    }

    /// The name in small letters and with no signs, so `Learned-from:` is `learned from`.
    static func comparable(_ text: String) -> String {
        foldText(text).unicodeScalars.split { !$0.isLetterOrNumber }
            .map { String(String.UnicodeScalarView($0)) }.joined(separator: " ")
    }

    /// The instruments that a word such as `fiddle` can mean, or nil when it is no instrument.
    static func instruments(named word: String) -> [String]? { instrumentsByWord[comparable(word)] }

    var canBeTitle: Bool {
        switch self {
        case .target(.title), .name, .track, .song: true
        default: false
        }
    }

    /// Whether a row with this name can be the row of names. An instrument alone can be a title.
    var showsHeaderRow: Bool {
        if case .instrument = self { false } else { true }
    }

    private static let known: [String: ColumnName] = {
        var known: [String: ColumnName] = ["name": .name, "track": .track, "song": .song]
        for (target, names) in namesByTarget {
            for name in names { known[name] = .target(target) }
        }
        for name in ["source", "sources"] { known[name] = .source }
        for name in ["tuning", "tunings"] { known[name] = .tuning(instruments: Vocabulary.instruments) }
        for (word, instruments) in instrumentsByWord {
            known[word] = .instrument(instruments)
            for name in ["tuning", "tunings"] {
                for form in ["\(word) \(name)", "\(name) \(word)", "\(name) for \(word)"] {
                    known[form] = .tuning(instruments: instruments)
                }
            }
        }
        return known
    }()

    private static let namesByTarget: [ColumnTarget: [String]] = [
        .title: [
            "title", "titles", "tune", "tunes", "tune name", "tune title", "name of tune", "name of the tune", "songs",
            "song name", "song title", "track name", "track title",
        ],
        .alternateTitles: [
            "also known as", "aka", "a k a", "alternate title", "alternate titles", "alternate name", "alternate names",
            "alternative title", "alternative titles", "other name", "other names", "other title", "other titles",
        ],
        .status: ["status", "learning status", "progress"],
        .key: ["key", "keys", "tune key"],
        .modes: ["mode", "modes"],
        .genre: ["genre", "style"],
        .tuneType: ["type", "tune type", "rhythm"],
        .timeSignature: ["time signature", "time sig", "meter"],
        .partStructure: ["parts", "part structure", "structure", "form"],
        .composerNames: ["composer", "composers", "composed by", "written by"],
        .learnedFromNames: ["learned from", "got it from", "got from", "from"],
        .learnedOn: ["learned on", "date learned", "learned date", "when learned"],
        .notes: ["note", "notes", "comment", "comments", "remarks"],
        .links: ["link", "links", "url", "urls"],
    ]

    private static let instrumentsByWord: [String: [String]] = [
        "violin": ["violin"], "fiddle": ["violin"],
        "5 string banjo": ["five_string_banjo"], "five string banjo": ["five_string_banjo"],
        "tenor banjo": ["tenor_banjo"],
        "banjo": ["five_string_banjo", "tenor_banjo"],
        "guitar": ["guitar"],
        "mandolin": ["mandolin"],
        "bouzouki": ["bouzouki"],
        "mountain dulcimer": ["mountain_dulcimer"], "lap dulcimer": ["mountain_dulcimer"],
        "dulcimer": ["mountain_dulcimer"],
    ]
}

/// What a column holds, as far as its name or its values say.
enum ColumnMeaning: Hashable {
    case target(ColumnTarget)
    /// A tuning column that can be for any of these instruments.
    case tuning(instruments: [String])
}

/// A kind of value that settles what a column's name means.
enum NameEvidence {
    /// A text with two letters next to each other, so not the number of a track.
    case words
    case onlyLinks
    /// A tuning of one of the instruments.
    case tuning(instruments: [String])

    func fits(_ cell: TableCell) -> Bool {
        switch self {
        case .words:
            zip(cell.text.unicodeScalars, cell.text.unicodeScalars.dropFirst()).contains { $0.isLetter && $1.isLetter }
        case .onlyLinks: cell.isOnlyLinks
        case .tuning(let instruments): instruments.contains { suggestedTuning(cell.text, for: $0) != nil }
        }
    }
}

/// What each column's name means beside the others, or nil for a name that is not known here.
/// `hasMostly` says whether more than half of a column's values are of a kind.
func meanings(of names: [ColumnName?], hasMostly: (Int, NameEvidence) -> Bool) -> [ColumnMeaning?] {
    let hasCertainTitle = names.contains(.target(.title))
    let hasSong = names.contains(.song)
    func trackIsTitle(_ column: Int) -> Bool { !hasCertainTitle && !hasSong && hasMostly(column, .words) }
    let hasTrackTitle = names.indices.contains { names[$0] == .track && trackIsTitle($0) }

    return names.enumerated().map { column, name in
        switch name {
        case nil: nil
        case .target(let target): .target(target)
        case .song: hasCertainTitle ? nil : .target(.title)
        case .track: trackIsTitle(column) ? .target(.title) : nil
        case .name: hasCertainTitle || hasSong || hasTrackTitle ? nil : .target(.title)
        case .source: .target(hasMostly(column, .onlyLinks) ? .links : .learnedFromNames)
        case .tuning(let instruments): .tuning(instruments: instruments)
        case .instrument(let instruments):
            hasMostly(column, .tuning(instruments: instruments)) ? .tuning(instruments: instruments) : nil
        }
    }
}

/// The cells that count when a column is judged by what it holds: those with a value.
struct ColumnValues {
    private let table: ImportTable
    /// The rows that have a value, for each column.
    private let rows: [[Int]]

    init(table: ImportTable, rows: [Int]) {
        self.table = table
        var rowsByColumn: [[Int]] = Array(repeating: [], count: table.columnCount)
        for row in rows {
            for (column, cell) in table.cells[row].enumerated() where !cell.isEmpty { rowsByColumn[column].append(row) }
        }
        self.rows = rowsByColumn
    }

    subscript(column: Int) -> some Collection<TableCell> { rows[column].lazy.map { table.cells[$0][column] } }

    /// Whether the column has values and each of them says which instruments its tunings are for.
    func nameTheirInstruments(in column: Int) -> Bool {
        !rows[column].isEmpty && rows[column].allSatisfy { tuningParts(in: table.rows[$0][column]) != nil }
    }

    /// Whether more than half of the column's values match. A column with no values never does.
    func moreThanHalf(of column: Int, where matches: (TableCell) -> Bool) -> Bool {
        2 * self[column].count(where: matches) > rows[column].count
    }
}
