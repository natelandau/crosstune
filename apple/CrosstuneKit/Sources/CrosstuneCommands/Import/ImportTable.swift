import CrosstuneVocabulary

/// The cells of a spreadsheet, a CSV file, or a pasted table, ready to be read as tunes. The rules
/// are in `fixtures/import/README.md`, which the web client follows too.
///
/// Cleaning the cells is the slow part, so make one table and keep it while the person changes
/// ``ColumnChoices``.
public struct ImportTable: Sendable {
    /// The cells as written, empty rows included, without the `'` that an export of this app puts
    /// before some of them.
    public let rows: [[String]]
    /// The number of columns up to the last one with a value.
    public let columnCount: Int

    /// The cleaned cells of each row up to its last value, so an empty row has none.
    let cells: [[TableCell]]
    /// The row that holds the column names by the rules, or nil when none does.
    let foundHeaderRow: Int?

    /// `isMarkdown` says that the first row holds the column names, as the standard for a Markdown
    /// table has it.
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    public init(rows: [[String]], isMarkdown: Bool = false) throws {
        var check = CancellationCheck()
        self.rows = try rows.map { row in
            try check.step()
            return row.contains(where: hasExportMark) ? row.map(withoutExportMark) : row
        }
        cells = try self.rows.map { row in
            let cells = try row.map { written in
                try check.step()
                return TableCell(written)
            }
            return Array(cells[..<((cells.lastIndex { !$0.isEmpty } ?? -1) + 1)])
        }
        columnCount = cells.lazy.map(\.count).max() ?? 0
        foundHeaderRow = isMarkdown && cells.first?.isEmpty == false ? 0 : headerRow(of: cells)
    }

    func cell(_ row: Int, _ column: Int) -> TableCell {
        column < cells[row].count ? cells[row][column] : .empty
    }

    /// The rows that give values and tunes: those with a value below `headerRow`, without the ones
    /// that repeat the names, as a long sheet can do on every page.
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    func valueRows(below headerRow: Int?) throws -> [Int] {
        guard let headerRow else { return cells.indices.filter { !cells[$0].isEmpty } }
        let header = cells[headerRow]
        let foldedHeader = header.map { FoldedText($0.text) }
        let canRepeat = header.count { !$0.isEmpty } >= 2
        var check = CancellationCheck()
        return try cells.indices.dropFirst(headerRow + 1).filter { row in
            try check.step()
            guard !cells[row].isEmpty else { return false }
            let repeatsHeader =
                canRepeat && cells[row].count == header.count
                && header.indices.allSatisfy { column in
                    let cell = cells[row][column]
                    return cell.addresses.elementsEqual(header[column].addresses) { $0.utf8.elementsEqual($1.utf8) }
                        && FoldedText(cell.text) == foldedHeader[column]
                }
            return !repeatsHeader
        }
    }
}

/// The cells that count when a column is judged by what it holds: those with a value. Going through
/// them throws `CancellationError` once the task is cancelled.
struct ColumnValues {
    private let table: ImportTable
    /// The rows that have a value, for each column.
    private let rows: [[Int]]

    init(table: ImportTable, rows: [Int]) throws {
        self.table = table
        var rowsByColumn: [[Int]] = Array(repeating: [], count: table.columnCount)
        var check = CancellationCheck()
        for row in rows {
            try check.step()
            for (column, cell) in table.cells[row].enumerated() where !cell.isEmpty { rowsByColumn[column].append(row) }
        }
        self.rows = rowsByColumn
    }

    subscript(column: Int) -> some Collection<TableCell> { rows[column].lazy.map { table.cells[$0][column] } }

    /// Whether the column has values and each of them says which instruments its tunings are for.
    func nameTheirInstruments(in column: Int) throws -> Bool {
        var check = CancellationCheck()
        return try !rows[column].isEmpty
            && rows[column].allSatisfy { row in
                try check.step()
                return tuningParts(in: table.rows[row][column]) != nil
            }
    }

    /// The instruments when there are several and each has every tuning of the column. Empty otherwise.
    func instrumentsWithEveryTuning(in column: Int, among instruments: [String]) throws -> [String] {
        guard instruments.count > 1 else { return [] }
        var check = CancellationCheck()
        let tunings = try Set(
            self[column].map { cell in
                try check.step()
                return TextKey(cell.text)
            })
        let haveEveryTuning = try tunings.allSatisfy { tuning in
            try check.step()
            return instruments.allSatisfy { suggestedTuning(tuning.text, for: $0) != nil }
        }
        return haveEveryTuning ? instruments : []
    }

    /// Whether more than half of the column's values match. A column with no values never does.
    func moreThanHalf(of column: Int, where matches: (TableCell) -> Bool) throws -> Bool {
        let count = rows[column].count
        var matchCount = 0
        var otherCount = 0
        var check = CancellationCheck()
        for cell in self[column] {
            try check.step()
            if matches(cell) { matchCount += 1 } else { otherCount += 1 }
            // The cells that are left cannot change the answer.
            if 2 * matchCount > count { return true }
            if 2 * otherCount >= count { return false }
        }
        return false
    }
}

private func withoutExportMark(_ written: String) -> String {
    hasExportMark(written) ? String(written.unicodeScalars.dropFirst()) : written
}

/// Whether the cell starts with the `'` that keeps a spreadsheet from reading it as a formula or a
/// date.
private func hasExportMark(_ written: String) -> Bool {
    guard written.utf8.first == UInt8(ascii: "'") else { return false }
    let text = Array(written.unicodeScalars.dropFirst())
    guard let first = text.first else { return false }
    if ["=", "+", "-", "@", "\t", "\r", "\n"].contains(first) { return true }
    return (["/", "-"] as [Unicode.Scalar]).contains { separator in
        let numbers = text.trimmedSpaces().split(separator: separator, omittingEmptySubsequences: false)
        return (2...3).contains(numbers.count)
            && numbers.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCIIDigit) }
    }
}

/// The row that holds the column names, or nil when none does.
private func headerRow(of cells: [[TableCell]]) -> Int? {
    let rowsWithValues = cells.indices.lazy.filter { !cells[$0].isEmpty }
    let candidates = rowsWithValues.prefix(10).map { row in (row: row, names: cells[row].map { ColumnName($0.text) }) }
    guard let first = candidates.first else { return nil }

    let withTitleAndAnother = candidates.first { candidate in
        candidate.names.contains { $0?.canBeTitle == true }
            && candidate.names.count { $0?.showsHeaderRow == true } >= 2
    }
    if let withTitleAndAnother { return withTitleAndAnother.row }

    let onlyColumn = cells[first.row].count - 1
    let hasOneColumn = cells.allSatisfy { row in
        row.isEmpty || row.count == onlyColumn + 1 && row.dropLast().allSatisfy(\.isEmpty)
    }
    if hasOneColumn, let titled = candidates.first(where: { $0.names[onlyColumn]?.canBeTitle == true }) {
        return titled.row
    }

    let isHeader = first.names.enumerated().contains { column, name in
        guard let name, name.showsHeaderRow else { return false }
        // Song is also a type of tune, so a column that holds it twice holds types
        return name != .song
            || !rowsWithValues.dropFirst().contains { row in
                column < cells[row].count && ColumnName(cells[row][column].text) == .song
            }
    }
    return isHeader ? first.row : nil
}

/// What a cell says once its Markdown marks are gone and its addresses are set aside.
struct TableCell: Equatable, Sendable {
    static let empty = TableCell("")

    /// The text on one line, or an empty string when it is only signs such as `-` and `?`.
    let text: String
    /// Each address once.
    let addresses: [String]

    var isEmpty: Bool { text.isEmpty && addresses.isEmpty }
    /// Whether the cell gives links and nothing more.
    var isOnlyLinks: Bool { text.isEmpty && !addresses.isEmpty }

    /// `removesMarkers` also takes off the number or bullet of a list, as a title needs.
    init(_ written: String, removesMarkers: Bool = false) {
        let read = cellLines(written, removesMarkers: removesMarkers)
        text = read.lines.count == 1 ? read.lines[0] : read.lines.joined(separator: " ")
        addresses = read.addresses
    }
}

/// What a value from another reader says once it is read as a cell of a table is, or nil when it is
/// empty or only signs such as `-` and `?`.
public func cellValue(_ written: String) -> String? {
    let text = TableCell(written).text
    return text.isEmpty ? nil : text
}

/// The cleaned lines of a cell that hold a text, and its addresses.
func cellLines(_ written: String, removesMarkers: Bool = false) -> (lines: [String], addresses: [String]) {
    if written.isEmpty { return ([], []) }
    if !removesMarkers, isPlainLine(written) {
        let text = trimmedText(written)
        return (isWithoutValue(text.unicodeScalars) ? [] : [text], [])
    }

    var lines: [String] = []
    var addresses: [String] = []
    var seen: Set<[UInt8]> = []
    for line in importLines(of: written) {
        let read = ListLine(line.trimmedSpaces(), removesMarkers: removesMarkers)
        for address in read.addresses.lazy.map({ String(scalars: $0.url) })
        where seen.insert(Array(address.utf8)).inserted {
            addresses.append(address)
        }
        let text = read.text.trimmedSpaces()
        if !isWithoutValue(text) { lines.append(String(scalars: text)) }
    }
    return (lines, addresses)
}

/// Whether the text is one line with no Markdown mark and no address, as nearly every cell is. A
/// large sheet opens many times faster when these skip the reader for lines.
private func isPlainLine(_ text: String) -> Bool {
    text.utf8.allSatisfy { byte in
        switch byte {
        case UInt8(ascii: "\r"), UInt8(ascii: "\n"), UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "~"),
            UInt8(ascii: "`"), UInt8(ascii: ":"):
            false
        default: true
        }
    }
}
