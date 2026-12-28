import CrosstuneVocabulary
import Markdown

/// A table that the package found in a text.
struct FoundMarkdownTable {
    /// The places of its lines, the names and the divider included.
    let lines: Range<Int>
    /// The text of each cell, with the names first and without the divider.
    let rows: [[String]]
}

/// The tables that stand on their own in the text, not in a list or a quote.
///
/// - Throws: ``ImportTextError/tooLarge``, or `CancellationError` once the task is cancelled.
func markdownTables(in lines: [MarkdownLine]) throws -> [FoundMarkdownTable] {
    guard lines.contains(where: \.canBeDivider) else { return [] }
    let blocks = lines.split { $0.row == nil }.filter { $0.dropFirst().contains(where: \.canBeDivider) }
    let rows = blocks.joined()
    var check = CancellationCheck()
    // The package uses a few hundred bytes for each cell, the empty ones at the end of a row included
    guard rows.reduce(0, { $0 + ($1.canBeDivider ? 0 : $1.cellCount) }) <= 1_000_000 else {
        throw ImportTextError.tooLarge
    }
    let missingCellCount = try blocks.reduce(0) { count, block in
        try check.step()
        return count + missingCells(in: block)
    }
    let hasTooLongCells = try rows.contains { row in
        try check.step()
        return hasTooLongCell(row)
    }
    guard missingCellCount <= 500_000, !hasTooLongCells else { throw ImportTextError.tooLarge }

    var tables: [FoundMarkdownTable] = []
    // The package cannot be stopped once it has begun
    try CancellationCheck.checkNow()
    for block in document(of: lines[...]).children {
        try check.step()
        if let table = block as? Table {
            if let found = try foundTable(table, in: lines[...]) { tables.append(found) }
        } else if block is Paragraph, let start = block.range.map({ $0.lowerBound.line - 1 }),
            lines.indices.contains(start), lines[start].row != nil
        {
            let end = lines[start...].firstIndex { $0.row == nil } ?? lines.endIndex
            if let found = try laterTable(in: lines[start..<end]) { tables.append(found) }
        }
    }
    return tables
}

/// How many cells the rows of the table in a block have fewer than its line of names. The package adds
/// them, and ends a table where it has added 524,288.
private func missingCells(in block: ArraySlice<MarkdownLine>) -> Int {
    guard let divider = firstDivider(in: block) else { return 0 }
    let nameCount = block[divider].cellCount
    return block[(divider + 1)...].reduce(0) { $0 + max(0, nameCount - $1.cellCount) }
}

/// The place of the divider of the first table in a block of lines.
private func firstDivider(in block: ArraySlice<MarkdownLine>) -> Int? {
    block.indices.dropFirst().first { index in
        // The package is slow, so it reads only a line that already looks right, and only two lines
        block[index].canBeDivider && block[index].cellCount == block[index - 1].cellCount
            && document(of: block[(index - 1)...index]).child(at: 0) is Table
    }
}

/// The first table in a block of lines where the package stopped at a line that only looks like a
/// divider.
private func laterTable(in block: ArraySlice<MarkdownLine>) throws -> FoundMarkdownTable? {
    try firstDivider(in: block).flatMap { try tableAtStart(of: block[($0 - 1)...]) }
}

private func tableAtStart(of lines: ArraySlice<MarkdownLine>) throws -> FoundMarkdownTable? {
    try (document(of: lines).child(at: 0) as? Table).flatMap { try foundTable($0, in: lines) }
}

/// Reads a table of the package. `lines` are the ones that it read.
private func foundTable(_ table: Table, in lines: ArraySlice<MarkdownLine>) throws -> FoundMarkdownTable? {
    // With text directly above a table, only the table's last line has its true place
    guard let end = table.range.map({ lines.startIndex + $0.upperBound.line }) else { return nil }
    let start = end - table.body.childCount - 2
    guard start >= lines.startIndex, end <= lines.endIndex else { return nil }
    if start > lines.startIndex, lines[start - 1].row != nil { return try tableAtStart(of: lines[start..<end]) }
    return try FoundMarkdownTable(table, in: lines[start..<end])
}

private func hasTooLongCell(_ line: MarkdownLine) -> Bool {
    // A text has at least as many bytes as UTF-16 code units
    (line.row?.count ?? 0) > TableSize.characterLimitOfCell
        && line.cells.contains { cellText($0).utf16.count > TableSize.characterLimitOfCell }
}

private func document(of lines: some Sequence<MarkdownLine>) -> Document {
    document(of: lines.map(\.outline))
}

private func document(of lines: [[UInt8]]) -> Document {
    Document(
        parsing: String(decoding: Array(lines.joined(separator: [UInt8(ascii: "\n")])), as: UTF8.self),
        options: .disableSmartOpts)
}

extension FoundMarkdownTable {
    /// `lines` are the names, the divider, and the rows.
    fileprivate init(_ table: Table, in lines: ArraySlice<MarkdownLine>) throws {
        let bodyLines = lines.dropFirst(2)
        let names = Array(table.head.cells)
        var rows = [cellTexts(names, in: lines[lines.startIndex])]
        var wideRows: [Int: [Int]] = [:]
        var check = CancellationCheck()
        for (index, (row, line)) in zip(table.body.rows, bodyLines).enumerated() {
            try check.step()
            // The standard leaves out the cells past the last name
            if line.cellCount > names.count { wideRows[line.cellCount, default: []].append(index) }
            rows.append(cellTexts(row.cells, in: line))
        }
        for (cellCount, indexes) in wideRows {
            let wideLines = indexes.map { bodyLines[bodyLines.startIndex + $0] }
            let outlines = [
                Array(repeatElement("|x", count: cellCount).joined().utf8),
                Array(repeatElement("|-", count: cellCount).joined().utf8),
            ]
            let wide = document(of: outlines + wideLines.map(\.outline)).child(at: 0) as? Table
            let wideRows = wide.map { Array($0.body.rows) } ?? []
            for (place, (index, line)) in zip(indexes, wideLines).enumerated() {
                try check.step()
                rows[index + 1] =
                    wideRows.indices.contains(place)
                    ? cellTexts(wideRows[place].cells, in: line) : line.cells.map(cellText)
            }
        }
        self.init(lines: lines.indices, rows: rows)
    }
}

/// The texts of the cells as written, since the package has only the outline of the line.
private func cellTexts(_ cells: some Sequence<Table.Cell>, in line: MarkdownLine) -> [String] {
    guard let row = line.row else { return [] }
    var cutCells: [ArraySlice<UInt8>]?
    return cells.enumerated().map { index, cell in
        // A cell with no text has no true place
        guard cell.childCount > 0 else { return "" }
        if let range = cell.range {
            let start = range.lowerBound.column - 1
            let end = range.upperBound.column - 1
            if start >= 0, start <= end, end <= row.count, !line.outline[start..<end].contains(UInt8(ascii: "|")) {
                return cellText(row[start..<end])
            }
        }
        // The package can give a wrong place
        let cells = cutCells ?? line.cells
        cutCells = cells
        return cells.indices.contains(index) ? cellText(cells[index]) : ""
    }
}

/// The text of a cell, in which `\|` is a `|` that does not end it.
private func cellText(_ bytes: ArraySlice<UInt8>) -> String {
    let isEscape = { (index: Int) in
        bytes[index] == UInt8(ascii: "\\") && index + 1 < bytes.endIndex && bytes[index + 1] == UInt8(ascii: "|")
    }
    return trimmedText(String(decoding: bytes.indices.lazy.filter { !isEscape($0) }.map { bytes[$0] }, as: UTF8.self))
}
