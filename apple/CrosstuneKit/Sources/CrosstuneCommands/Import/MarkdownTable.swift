import CrosstuneVocabulary

/// The tables of a pasted Markdown text, joined into one for ``ImportTable``. The rules are in
/// `fixtures/import/README.md`, which the web client follows too.
public struct MarkdownTable: Equatable, Sendable {
    /// The first row holds the column names.
    public let rows: [[String]]
    /// The tunes of the lines outside the tables.
    public let otherTunes: [FoundTune]

    /// Reads a pasted text, or gives nil when it has no table.
    ///
    /// - Throws: ``ImportTextError/tooLarge`` when the tables have too many cells or too much text, or
    ///   when a line outside them is too long. `CancellationError` once the task is cancelled.
    public init?(_ text: String) throws {
        let lines = try MarkdownLine.lines(of: text)
        let tables = try markdownTables(in: lines)
        guard !tables.isEmpty else { return nil }

        var joined = JoinedTable()
        // A table ends a list, so a heading gives nothing to the tunes below the next table
        var others = ListRead(tunes: [], lineCount: 0)
        var nextLine = 0
        for table in tables {
            try joined.add(table.rows)
            try others.add(Self.text(of: lines[nextLine..<table.lines.lowerBound]))
            nextLine = table.lines.upperBound
        }
        rows = joined.rows
        try others.add(Self.text(of: lines[nextLine...]))
        otherTunes = others.tunes
    }

    private static func text(of lines: ArraySlice<MarkdownLine>) -> String {
        lines.map { String(scalars: $0.written) }.joined(separator: "\n")
    }
}

/// The tables of one text, joined in order.
private struct JoinedTable {
    /// How many cells can be gone through again to find the places of columns. Without a limit, a
    /// text with very many small tables would take hours.
    private static let repeatedCellLimit = 10_000_000

    /// The first row holds a name for each column, and any row can be shorter.
    private(set) var rows: [[String]] = [[]]
    private var names: [ColumnName?] = []
    private var columnsByName: [String: ArraySlice<Int>] = [:]
    private var size = TableSize()
    /// The first row up to its last name, as far as it was added to `size`.
    private var countedNames = 0
    /// The cells of the rows below the names, as far as each row has some.
    private var cellCount = 0
    private var repeatedCellCount = 0

    /// Adds a table, whose first row holds its names.
    mutating func add(_ added: [[String]]) throws {
        let width = added.lazy.map(\.count).max() ?? 0
        let addedNames = added[0] + Array(repeating: "", count: width - added[0].count)
        for name in addedNames where name.utf16.count > TableSize.characterLimitOfCell {
            throw ImportTextError.tooLarge
        }

        let texts = addedNames.map { TableCell($0).text }
        let places = try places(for: added, names: texts)
        for (name, (text, place)) in zip(addedNames, zip(texts, places)) where place == rows[0].count {
            rows[0].append(name)
            names.append(ColumnName(text))
            let comparable = ColumnName.comparable(text)
            if !comparable.isEmpty { columnsByName[comparable, default: []].append(place) }
            guard !name.isEmpty else { continue }
            size.addText(name)
            size.addCells(rows[0].count - countedNames)
            countedNames = rows[0].count
        }
        guard !size.isTooLarge else { throw ImportTextError.tooLarge }

        var check = CancellationCheck()
        for row in added.dropFirst() {
            try check.step()
            let texts = zip(row, places).filter { !$0.0.isEmpty }
            let length = (texts.lazy.map(\.1).max() ?? -1) + 1
            for (text, _) in texts { size.addText(text) }
            size.addCells(length)
            guard !size.isTooLarge else { throw ImportTextError.tooLarge }
            var joinedRow = Array(repeating: "", count: length)
            for (text, place) in texts { joinedRow[place] = text }
            rows.append(joinedRow)
            cellCount += length
        }
    }

    /// The place of each added column: the first column left with its name, or else with its meaning,
    /// or else a new one at the end. `names` are the cleaned names of the added table.
    private mutating func places(for added: [[String]], names addedNames: [String]) throws -> [Int] {
        // Taking a column copies them all
        try countRepeated(names.count)
        var left = columnsByName
        var places = addedNames.map { name in left.takeFirst(ColumnName.comparable(name)) }

        let addedMeanings = try meaningsOfNames(addedNames.map { ColumnName($0) }, in: added)
        if zip(places, addedMeanings).contains(where: { $0 == nil && $1 != nil }) {
            if names.contains(.track) { try countRepeated(rows.count + cellCount) }
            let taken = Set(places.compactMap(\.self))
            var leftByMeaning: [ColumnMeaning: ArraySlice<Int>] = [:]
            for (place, meaning) in try meaningsOfNames(names, in: rows).enumerated() where !taken.contains(place) {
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

    private mutating func countRepeated(_ cells: Int) throws(ImportTextError) {
        repeatedCellCount += cells
        guard repeatedCellCount <= Self.repeatedCellLimit else { throw .tooLarge }
    }
}

extension Dictionary where Value == ArraySlice<Int> {
    fileprivate mutating func takeFirst(_ key: Key) -> Int? { self[key]?.popFirst() }
}

/// What the names of a table mean when it is joined to another. Only the numbers of tracks need the
/// values here: an instrument alone is no name, and `source` is always a person.
private func meaningsOfNames(_ names: [ColumnName?], in rows: [[String]]) throws -> [ColumnMeaning?] {
    var values: ColumnValues?
    return try meanings(of: names) { column, evidence in
        guard case .words = evidence else { return false }
        if values == nil {
            let table = try ImportTable(rows: rows, isMarkdown: true)
            values = try ColumnValues(table: table, rows: table.valueRows(below: 0))
        }
        return try values?.moreThanHalf(of: column, where: evidence.fits) ?? false
    }
}
