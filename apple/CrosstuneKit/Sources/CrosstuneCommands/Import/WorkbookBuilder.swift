import CrosstuneVocabulary

/// Makes a ``Workbook`` from cells that did not come from an Excel file. Each cell gets the text that
/// it would have in one, and the limits are the same.
public struct WorkbookBuilder: Sendable {
    public enum Cell: Equatable, Sendable {
        case text(String)
        case number(Double)
        case bool(Bool)
        case empty
    }

    /// The part of one column that holds every number in it that can be a date. Places count from 0.
    public struct DateColumn: Equatable, Sendable {
        public let tab: String
        public let column: Int
        public let rows: ClosedRange<Int>
    }

    /// A number that is a date only if its cell is formatted as one.
    private struct PossibleDate {
        /// The place of its row among the rows that are kept.
        let keptRow: Int
        let row: Int
        let date: String
    }

    /// What a cell shows whose formula failed.
    private static let formulaErrors: Set<TextKey> = [
        "#NULL!", "#DIV/0!", "#VALUE!", "#REF!", "#NAME?", "#NUM!", "#N/A", "#ERROR!",
    ]

    private static let dates = DateReader(dayOrder: nil, date1904: false)

    private var tabs: [(name: String, rows: [[String]], possibleDates: [Int: [PossibleDate]])] = []
    private var size = TableSize()

    public init() {}

    public var workbook: Workbook {
        Workbook(tabs: tabs.map { Workbook.Tab(name: $0.name, rows: $0.rows) }, date1904: false)
    }

    /// The cells to look up the formats of, for ``showDates(in:where:)``.
    public var dateColumns: [DateColumn] {
        tabs.flatMap { tab in
            tab.possibleDates.sorted { $0.key < $1.key }.compactMap { column, dates in
                guard let first = dates.first, let last = dates.last else { return nil }
                return DateColumn(tab: tab.name, column: column, rows: first.row...last.row)
            }
        }
    }

    /// Adds the cells of one tab after the tabs before it.
    ///
    /// - Throws: ``WorkbookError/tooLarge``, or `CancellationError` once the task is cancelled.
    public mutating func addTab(name: String, rows: [[Cell]]) throws {
        var kept: [[String]] = []
        var possibleDates: [Int: [PossibleDate]] = [:]
        var check = CancellationCheck()
        for (rowIndex, row) in rows.enumerated() {
            try check.step()
            var texts = row.prefix(SheetReader.columnLimit).map(Self.text(of:))
            while texts.last?.isEmpty == true { texts.removeLast() }
            guard !texts.isEmpty else { continue }
            size.addCells(texts.count)
            for text in texts where !text.isEmpty { size.addText(text) }
            guard !size.isTooLarge else { throw WorkbookError.tooLarge }
            for (column, text) in texts.enumerated() {
                guard case .number = row[column], let date = Self.dates.serialDate(Array(text.unicodeScalars)[...])
                else {
                    continue
                }
                possibleDates[column, default: []].append(
                    PossibleDate(keptRow: kept.count, row: rowIndex, date: date.text))
            }
            kept.append(texts)
        }
        tabs.append((name, kept, possibleDates))
    }

    /// Writes as `YYYY-MM-DD` each number of a column whose cell is formatted as a date. `isDate` gets the
    /// row of the cell in the tab.
    ///
    /// - Throws: ``WorkbookError/tooLarge``, or `CancellationError` once the task is cancelled.
    public mutating func showDates(in column: DateColumn, where isDate: (_ row: Int) -> Bool) throws {
        guard let tab = tabs.firstIndex(where: { $0.name == column.tab }) else { return }
        var check = CancellationCheck()
        for possible in tabs[tab].possibleDates[column.column] ?? [] where isDate(possible.row) {
            try check.step()
            size.replaceText(tabs[tab].rows[possible.keptRow][column.column], with: possible.date)
            guard !size.isTooLarge else { throw WorkbookError.tooLarge }
            tabs[tab].rows[possible.keptRow][column.column] = possible.date
        }
    }

    private static func text(of cell: Cell) -> String {
        switch cell {
        case .number(let number): return displayedNumber("\(number)")
        case .bool(let bool): return bool ? "TRUE" : "FALSE"
        case .empty: return ""
        case .text(let text):
            if text.unicodeScalars.allSatisfy(isECMAScriptSpace) || formulaErrors.contains(TextKey(text)) { return "" }
            return withOneLineBreak(text)
        }
    }

    /// The text with one kind of line break. The null character, which the server cannot store, becomes
    /// U+FFFD.
    private static func withOneLineBreak(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 == UInt8(ascii: "\r") || $0 == 0 }) else { return text }
        return text.replacing("\r\n", with: "\n").replacing("\r", with: "\n").replacing("\0", with: "\u{FFFD}")
    }
}
