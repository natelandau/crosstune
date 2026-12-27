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
func markdownTables(in lines: [MarkdownLine]) throws(ImportTextError) -> [FoundMarkdownTable] {
    guard lines.contains(where: \.canBeDivider) else { return [] }
    // The package uses a few hundred bytes for each cell, the empty ones at the end of a row included
    let cellCount = lines.split { $0.row == nil }.filter { $0.dropFirst().contains(where: \.canBeDivider) }
        .joined().reduce(0) { $0 + ($1.canBeDivider ? 0 : $1.cellCount) }
    guard cellCount <= 1_000_000 else { throw .tooLarge }

    var tables: [FoundMarkdownTable] = []
    for block in document(of: lines[...]).children {
        if let table = block as? Table {
            if let found = foundTable(table, in: lines[...]) { tables.append(found) }
        } else if block is Paragraph, let start = block.range.map({ $0.lowerBound.line - 1 }),
            lines.indices.contains(start), lines[start].row != nil
        {
            let end = lines[start...].firstIndex { $0.row == nil } ?? lines.endIndex
            if let found = laterTable(in: lines[start..<end]) { tables.append(found) }
        }
    }
    return tables
}

/// The first table in a block of lines where the package stopped at a line that only looks like a
/// divider.
private func laterTable(in block: ArraySlice<MarkdownLine>) -> FoundMarkdownTable? {
    for index in block.indices.dropFirst() where block[index].canBeDivider {
        // Two lines are enough to see it, and the whole block each time would be slow
        guard document(of: block[(index - 1)...index]).child(at: 0) is Table else { continue }
        return tableAtStart(of: block[(index - 1)...])
    }
    return nil
}

private func tableAtStart(of lines: ArraySlice<MarkdownLine>) -> FoundMarkdownTable? {
    (document(of: lines).child(at: 0) as? Table).flatMap { foundTable($0, in: lines) }
}

/// Reads a table of the package. `lines` are the ones that it read.
private func foundTable(_ table: Table, in lines: ArraySlice<MarkdownLine>) -> FoundMarkdownTable? {
    // With text directly above a table, only the table's last line has its true place
    guard let end = table.range.map({ lines.startIndex + $0.upperBound.line }) else { return nil }
    let start = end - table.body.childCount - 2
    guard start >= lines.startIndex, end <= lines.endIndex else { return nil }
    if start > lines.startIndex, lines[start - 1].row != nil { return tableAtStart(of: lines[start..<end]) }
    return FoundMarkdownTable(table, in: lines[start..<end])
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
    fileprivate init(_ table: Table, in lines: ArraySlice<MarkdownLine>) {
        let bodyLines = lines.dropFirst(2)
        let names = Array(table.head.cells)
        var rows = [cellTexts(names, in: lines[lines.startIndex])]
        var wideRows: [Int: [Int]] = [:]
        for (index, (row, line)) in zip(table.body.rows, bodyLines).enumerated() {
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
            guard let wide = document(of: outlines + wideLines.map(\.outline)).child(at: 0) as? Table else { continue }
            for (row, (index, line)) in zip(wide.body.rows, zip(indexes, wideLines)) {
                rows[index + 1] = cellTexts(row.cells, in: line)
            }
        }
        self.init(lines: lines.indices, rows: rows)
    }
}

/// The texts of the cells as written, since the package has only the outline of the line.
private func cellTexts(_ cells: some Sequence<Table.Cell>, in line: MarkdownLine) -> [String] {
    guard let row = line.row else { return [] }
    return cells.map { cell in
        // A cell with no text has no true place
        guard cell.childCount > 0, let range = cell.range else { return "" }
        let start = range.lowerBound.column - 1
        let end = range.upperBound.column - 1
        guard start >= 0, start <= end, end <= row.count else { return "" }
        return trimmedText(String(decoding: row[start..<end], as: UTF8.self)).replacing("\\|", with: "|")
    }
}
