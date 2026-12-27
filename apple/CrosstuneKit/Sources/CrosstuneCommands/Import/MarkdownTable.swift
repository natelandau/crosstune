import CrosstuneVocabulary

/// The tables of a pasted Markdown text, joined into one for ``ImportTable``. The rules are in
/// `fixtures/import/README.md`, which the web client follows too.
public struct MarkdownTable: Equatable, Sendable {
    /// The first row holds the column names.
    public let rows: [[String]]
    /// The tunes of the lines outside the tables.
    public let otherTunes: [FoundTune]

    /// Reads a pasted text, or gives nil when it has no table that can be read.
    public init?(_ text: String) {
        let lines = MarkdownLine.lines(of: text)
        guard let tables = markdownTables(in: lines), !tables.isEmpty else { return nil }

        var joined = JoinedTable()
        var otherTunes: [FoundTune] = []
        var nextLine = 0
        for table in tables {
            guard joined.add(table.rows) else { return nil }
            otherTunes += Self.tunes(of: lines[nextLine..<table.lines.lowerBound])
            nextLine = table.lines.upperBound
        }
        rows = joined.rows
        self.otherTunes = otherTunes + Self.tunes(of: lines[nextLine...])
    }

    /// A table ends a list, so a heading gives nothing to the tunes below the next table.
    private static func tunes(of lines: ArraySlice<MarkdownLine>) -> [FoundTune] {
        ListReader.read(lines.map { String(scalars: $0.written) }.joined(separator: "\n")).tunes
    }
}

/// The tables of one text, joined in order.
private struct JoinedTable {
    /// So that a text with very many tables and columns cannot fill the memory. An Excel file has
    /// the same limit.
    private static let cellLimit = 1_000_000

    /// The first row holds a name for each column, and any row can be shorter.
    private(set) var rows: [[String]] = [[]]
    private var columnsByName: [String: ArraySlice<Int>] = [:]
    /// The cells that were added or gone through again.
    private var cellCount = 0

    /// Adds a table, or gives false when there are too many cells.
    mutating func add(_ added: [[String]]) -> Bool {
        let width = added.lazy.map(\.count).max() ?? 0
        let names = added[0] + Array(repeating: "", count: width - added[0].count)
        guard let places = places(for: added, names: names) else { return false }
        for (name, place) in zip(names, places) where place == rows[0].count {
            rows[0].append(name)
            let comparable = ColumnName.comparable(TableCell(name).text)
            if !comparable.isEmpty { columnsByName[comparable, default: []].append(place) }
        }
        cellCount += rows[0].count * added.count
        guard cellCount <= Self.cellLimit else { return false }

        for row in added.dropFirst() {
            var joinedRow = Array(repeating: "", count: (zip(row, places).lazy.map(\.1).max() ?? -1) + 1)
            for (cell, place) in zip(row, places) { joinedRow[place] = cell }
            rows.append(joinedRow)
        }
        return true
    }

    /// The place of each added column: the first column left with its name, or else with its meaning,
    /// or else a new one at the end. Gives nil when there are too many cells.
    private mutating func places(for added: [[String]], names: [String]) -> [Int]? {
        var left = columnsByName
        var places = names.map { name in left.takeFirst(ColumnName.comparable(TableCell(name).text)) }

        let addedMeanings = meaningsOfNames(in: added, names: names)
        if zip(places, addedMeanings).contains(where: { $0 == nil && $1 != nil }) {
            cellCount += rows.count * rows[0].count
            guard cellCount <= Self.cellLimit else { return nil }
            let taken = Set(places.compactMap(\.self))
            var leftByMeaning: [ColumnMeaning: ArraySlice<Int>] = [:]
            for (place, meaning) in meaningsOfNames(in: rows, names: rows[0]).enumerated() where !taken.contains(place)
            {
                if let meaning { leftByMeaning[meaning, default: []].append(place) }
            }
            for (index, meaning) in addedMeanings.enumerated() where places[index] == nil {
                if let meaning { places[index] = leftByMeaning.takeFirst(meaning) }
            }
        }

        var next = rows[0].count
        return places.map { place in
            if let place { return place }
            defer { next += 1 }
            return next
        }
    }
}

extension Dictionary where Value == ArraySlice<Int> {
    fileprivate mutating func takeFirst(_ key: Key) -> Int? { self[key]?.popFirst() }
}

/// What the names of a table mean when it is joined to another. Only the numbers of tracks need the
/// values here: an instrument alone is no name, and `source` is always a person.
private func meaningsOfNames(in rows: [[String]], names: [String]) -> [ColumnMeaning?] {
    var values: ColumnValues?
    return meanings(of: names.map { ColumnName(TableCell($0).text) }) { column, evidence in
        guard case .words = evidence else { return false }
        if values == nil {
            let table = ImportTable(rows: rows, isMarkdown: true)
            values = ColumnValues(table: table, rows: table.valueRows(below: 0))
        }
        return values?.moreThanHalf(of: column, where: evidence.fits) ?? false
    }
}
