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

    /// What a cell shows whose formula failed.
    private static let formulaErrors: Set<TextKey> = [
        "#NULL!", "#DIV/0!", "#VALUE!", "#REF!", "#NAME?", "#NUM!", "#N/A", "#ERROR!",
    ]

    private var tabs: [Workbook.Tab] = []
    private var size = TableSize()

    public init() {}

    public var workbook: Workbook { Workbook(tabs: tabs, date1904: false) }

    /// Adds the cells of one tab after the tabs before it.
    ///
    /// - Throws: ``WorkbookError/tooLarge``, or `CancellationError` once the task is cancelled.
    public mutating func addTab(name: String, rows: [[Cell]]) throws {
        var kept: [[String]] = []
        var check = CancellationCheck()
        for row in rows {
            try check.step()
            var texts = row.prefix(SheetReader.columnLimit).map(Self.text(of:))
            while texts.last?.isEmpty == true { texts.removeLast() }
            guard !texts.isEmpty else { continue }
            size.addCells(texts.count)
            for text in texts where !text.isEmpty { size.addText(text) }
            guard !size.isTooLarge else { throw WorkbookError.tooLarge }
            kept.append(texts)
        }
        tabs.append(Workbook.Tab(name: name, rows: kept))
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
