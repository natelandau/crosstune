import CrosstuneVocabulary

/// Cuts the text of a `.csv` or `.tsv` file, or cells copied from a spreadsheet, into rows of cells
/// for ``ImportTable``. No row has empty cells at its end, and no table has empty rows there. The
/// rules are in `fixtures/import/README.md`, which the web client follows too.
public enum DelimitedText {
    /// The rows of a file, which is always a table. With no separator each row has one cell.
    ///
    /// - Throws: ``ImportTextError/tooLarge`` when the table has too many cells or too much text.
    ///   `CancellationError` once the task is cancelled.
    public static func rows(inFile text: String) throws -> [[String]] {
        let cutter = CellCutter(text)
        var fitting: [(separator: UInt8, fit: SeparatorFit)] = []
        for separator in [UInt8(ascii: "\t"), UInt8(ascii: ";"), UInt8(ascii: ",")] {
            if let fit = try cutter.fit(of: separator) { fitting.append((separator, fit)) }
        }
        // A long note can hold more semicolons than the file has commas, but column names seldom do
        if fitting.contains(where: \.fit.cutsFirstRow) { fitting.removeAll { !$0.fit.cutsFirstRow } }
        var best = fitting.first
        for next in fitting.dropFirst() where next.fit.wideRowCount > best?.fit.wideRowCount ?? 0 { best = next }
        return try cutter.rows(separator: best?.separator)
    }

    /// The rows of a pasted text, or nil when it is a list and not cells.
    ///
    /// - Throws: ``ImportTextError/tooLarge`` when the cells are too many or have too much text.
    ///   `CancellationError` once the task is cancelled.
    public static func rows(inPaste text: String) throws -> [[String]]? {
        let cutter = CellCutter(text)
        let tab = UInt8(ascii: "\t")
        // A list can be larger than a table, so the cells are not counted before both of these are true
        guard try cutter.fit(of: tab) != nil, try cutter.hasRow(separator: tab, withTwo: isFilled) else {
            return nil
        }
        let rows = try cutter.rows(separator: tab)
        // A list can have headings, and a sheet can have one above its column names
        var check = CancellationCheck()
        let hasHeading = try rows.contains { row in
            try check.step()
            return isHeading(row)
        }
        if hasHeading {
            guard let headerRow = try ImportTable(rows: rows).foundHeaderRow,
                rows[headerRow].count(where: isFilled) >= 2
            else { return nil }
        }
        return rows
    }

    /// Whether the cell holds more than whitespace or the number or bullet of a list.
    private static func isFilled(_ cell: String) -> Bool {
        let text = Array(cell.unicodeScalars).trimmedSpaces()
        return !text.isEmpty && listMarkerEnd(in: text) != text.endIndex
    }

    private static func isHeading(_ row: [String]) -> Bool {
        let filled = row.lazy.filter(isFilled).prefix(2)
        guard filled.count == 1, let cell = filled.first else { return false }
        let lines = importLines(of: trimmedText(cell))
        return lines.count == 1 && ListHeading(ListLine(lines[0]).text[...]) != nil
    }
}

/// How a separator that fits a text cuts its rows.
private struct SeparatorFit {
    /// How many rows with text have two or more cells.
    let wideRowCount: Int
    /// Whether the first row with text, which can hold the column names, is one of them.
    let cutsFirstRow: Bool
}

/// Cuts a text at its line breaks and at one separator. It works on the bytes of UTF-8, since each
/// sign that counts here is one byte and a file can be large. It gives one cell at a time, because a
/// text can hold millions of empty ones. Going through them throws `CancellationError` once the task is
/// cancelled.
private struct CellCutter {
    /// Where a cell's value is. A quoted value still has its doubled quotes and line breaks.
    private struct Cell {
        let value: Range<Int>
        let isQuoted: Bool
        /// The index after the cell, its spaces and quotes included.
        let end: Int
        var isLastInRow = false
    }

    private static let quote = UInt8(ascii: "\"")
    private static let space = UInt8(ascii: " ")
    private static let carriageReturn = UInt8(ascii: "\r")
    private static let lineFeed = UInt8(ascii: "\n")

    private let bytes: [UInt8]

    init(_ text: String) {
        let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]
        let written = Array(text.utf8)
        let text = written.starts(with: byteOrderMark) ? written[byteOrderMark.count...] : written[...]
        // The server cannot store the null character
        bytes = text.contains(0) ? text.flatMap { $0 == 0 ? [0xEF, 0xBF, 0xBD] : [$0] } : Array(text)
    }

    /// The rows, without the empty cells at their ends and the empty rows at the end.
    func rows(separator: UInt8?) throws -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        // Empty cells and rows are only counted until a text comes after them
        var emptyCellCount = 0
        var emptyRowCount = 0
        var size = TableSize()
        var check = CancellationCheck()
        for cell in cells(separator: separator) {
            try check.step()
            if cell.value.isEmpty {
                emptyCellCount += 1
            } else {
                let text = text(cell)
                size.addText(text)
                size.addCells(emptyCellCount + 1)
                guard !size.isTooLarge else { throw ImportTextError.tooLarge }
                row.append(contentsOf: repeatElement("", count: emptyCellCount))
                row.append(text)
                emptyCellCount = 0
            }
            guard cell.isLastInRow else { continue }
            if row.isEmpty {
                emptyRowCount += 1
            } else {
                rows.append(contentsOf: repeatElement([], count: emptyRowCount))
                rows.append(row)
                emptyRowCount = 0
                row = []
            }
            emptyCellCount = 0
        }
        return rows
    }

    /// How this separator cuts the text, or nil when it does not fit because no more than half of the
    /// rows have two or more cells. A row with only whitespace does not count.
    func fit(of separator: UInt8) throws -> SeparatorFit? {
        var rowCount = 0
        var wideRowCount = 0
        var cutsFirstRow = false
        var cellCount = 0
        var rowHasText = false
        var check = CancellationCheck()
        for cell in cells(separator: separator) {
            try check.step()
            cellCount += 1
            rowHasText = rowHasText || hasText(cell)
            guard cell.isLastInRow else { continue }
            if rowHasText {
                rowCount += 1
                if cellCount >= 2 {
                    wideRowCount += 1
                    if rowCount == 1 { cutsFirstRow = true }
                }
            }
            cellCount = 0
            rowHasText = false
        }
        guard 2 * wideRowCount > rowCount else { return nil }
        return SeparatorFit(wideRowCount: wideRowCount, cutsFirstRow: cutsFirstRow)
    }

    /// Whether a row has two or more cells that match.
    func hasRow(separator: UInt8, withTwo matches: (String) -> Bool) throws -> Bool {
        var matchCount = 0
        var check = CancellationCheck()
        for cell in cells(separator: separator) {
            try check.step()
            if !cell.value.isEmpty, matches(text(cell)) { matchCount += 1 }
            if matchCount == 2 { return true }
            if cell.isLastInRow { matchCount = 0 }
        }
        return false
    }

    /// The cells of every row in order.
    private func cells(separator: UInt8?) -> some Sequence<Cell> {
        var index = 0
        var hasCellAtEnd = false
        return AnyIterator {
            guard index < bytes.count || hasCellAtEnd else { return nil }
            hasCellAtEnd = false
            var cell = quotedCell(at: index, separator: separator) ?? plainCell(at: index, separator: separator)
            index = cell.end
            if index < bytes.count, bytes[index] == separator {
                index += 1
                // A separator at the end of the text has an empty cell after it
                hasCellAtEnd = index == bytes.count
            } else {
                cell.isLastInRow = true
                index = min(afterLineBreak(at: index), bytes.count)
            }
            return cell
        }
    }

    private func plainCell(at start: Int, separator: UInt8?) -> Cell {
        let end = bytes[start...].firstIndex { $0 == separator || isLineBreak($0) } ?? bytes.endIndex
        return Cell(value: start..<end, isQuoted: false, end: end)
    }

    /// The cell with quotes around it, or nil when the first quote that could close it does not.
    private func quotedCell(at start: Int, separator: UInt8?) -> Cell? {
        let opening = afterSpaces(at: start)
        guard opening < bytes.count, bytes[opening] == Self.quote else { return nil }
        var closing = opening + 1
        while let quote = bytes[closing...].firstIndex(of: Self.quote) {
            if quote + 1 < bytes.count, bytes[quote + 1] == Self.quote {
                closing = quote + 2
                continue
            }
            let end = afterSpaces(at: quote + 1)
            guard end == bytes.count || bytes[end] == separator || isLineBreak(bytes[end]) else { return nil }
            return Cell(value: opening + 1..<quote, isQuoted: true, end: end)
        }
        return nil
    }

    private func afterSpaces(at index: Int) -> Int {
        bytes[index...].firstIndex { $0 != Self.space } ?? bytes.endIndex
    }

    private func afterLineBreak(at index: Int) -> Int {
        let isPair = index + 1 < bytes.count && bytes[index] == Self.carriageReturn && bytes[index + 1] == Self.lineFeed
        return index + (isPair ? 2 : 1)
    }

    private func isLineBreak(_ byte: UInt8) -> Bool { byte == Self.lineFeed || byte == Self.carriageReturn }

    private func text(_ cell: Cell) -> String {
        guard cell.isQuoted, bytes[cell.value].contains(where: { $0 == Self.quote || $0 == Self.carriageReturn }) else {
            return String(decoding: bytes[cell.value], as: UTF8.self)
        }
        var value: [UInt8] = []
        var index = cell.value.lowerBound
        while index < cell.value.upperBound {
            let byte = bytes[index]
            value.append(byte == Self.carriageReturn ? Self.lineFeed : byte)
            switch byte {
            case Self.quote: index += 2
            case Self.carriageReturn: index = afterLineBreak(at: index)
            default: index += 1
            }
        }
        return String(decoding: value, as: UTF8.self)
    }

    private func hasText(_ cell: Cell) -> Bool {
        guard let first = bytes[cell.value].first else { return false }
        // Nearly every cell starts with a letter or a digit
        if first > Self.space, first < 0x7F { return true }
        return !trimmedText(text(cell)).isEmpty
    }
}
