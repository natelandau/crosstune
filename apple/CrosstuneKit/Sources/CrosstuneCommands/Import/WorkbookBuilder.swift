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

    /// The smallest part of a tab that holds every number in it that can be a date. Places count from 0.
    public struct DateArea: Equatable, Sendable {
        public let tab: String
        public let rows: ClosedRange<Int>
        public let columns: ClosedRange<Int>
    }

    /// A number that is a date only if its cell is formatted as one.
    private struct PossibleDate {
        /// The place of its row among the rows that are kept.
        let keptRow: Int
        let row: Int
        let column: Int
        let date: String
    }

    /// What a cell shows whose formula failed.
    private static let formulaErrors: Set<TextKey> = [
        "#NULL!", "#DIV/0!", "#VALUE!", "#REF!", "#NAME?", "#NUM!", "#N/A", "#ERROR!",
    ]

    private static let dates = DateReader(dayOrder: nil, date1904: false)

    private var tabs: [(name: String, rows: [[String]], possibleDates: [PossibleDate])] = []
    private var size = TableSize()

    public init() {}

    public var workbook: Workbook {
        Workbook(tabs: tabs.map { Workbook.Tab(name: $0.name, rows: $0.rows) }, date1904: false)
    }

    /// The parts of the tabs to look up the formats of, for ``showDates(in:where:)``. A tab with no number
    /// that can be a date has none.
    public var dateAreas: [DateArea] {
        tabs.compactMap { tab in
            guard let first = tab.possibleDates.first, let last = tab.possibleDates.last else { return nil }
            var columns = first.column...first.column
            for date in tab.possibleDates {
                columns = min(columns.lowerBound, date.column)...max(columns.upperBound, date.column)
            }
            return DateArea(tab: tab.name, rows: first.row...last.row, columns: columns)
        }
    }

    /// Adds the cells of one tab after the tabs before it.
    ///
    /// - Throws: ``WorkbookError/tooLarge``, or `CancellationError` once the task is cancelled.
    public mutating func addTab(name: String, rows: [[Cell]]) throws {
        var kept: [[String]] = []
        var possibleDates: [PossibleDate] = []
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
                guard case .number = row[column], let date = Self.dates.date(Array(text.unicodeScalars)[...]) else {
                    continue
                }
                possibleDates.append(PossibleDate(keptRow: kept.count, row: rowIndex, column: column, date: date))
            }
            kept.append(texts)
        }
        tabs.append((name, kept, possibleDates))
    }

    /// Writes as `YYYY-MM-DD` each number of a tab whose cell is formatted as a date. `isDate` gets the row
    /// and the column of the cell, inside the ``DateArea`` of the tab.
    ///
    /// - Throws: ``WorkbookError/tooLarge``, or `CancellationError` once the task is cancelled.
    public mutating func showDates(in tab: String, where isDate: (_ row: Int, _ column: Int) -> Bool) throws {
        guard let index = tabs.firstIndex(where: { $0.name == tab }) else { return }
        var check = CancellationCheck()
        for possible in tabs[index].possibleDates where isDate(possible.row, possible.column) {
            try check.step()
            size.replaceText(tabs[index].rows[possible.keptRow][possible.column], with: possible.date)
            guard !size.isTooLarge else { throw WorkbookError.tooLarge }
            tabs[index].rows[possible.keptRow][possible.column] = possible.date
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
