import CrosstuneCommands
import Testing

/// A text at a limit of the shared rules, and the same text just over it.
private enum ImportTextLimit: CaseIterable {
    case cellsInAFile, cellsInAPaste, cellsInMarkdownTables, missingCellsInMarkdownTables
    case charactersInACellOfAFile, charactersInACellOfAPaste, charactersInACellOfAMarkdownTable
    case charactersInAPaste, charactersInALineOfAList, charactersInALineBesideAMarkdownTable
    case linesAroundMarkdownTables, tunesOfAList

    private static let letters = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWX")

    func text(isOver: Bool) -> String {
        let extra = isOver ? 1 : 0
        let longText = String(repeating: "a", count: 50_000 + extra)
        // The empty cells before the last text count, and those after it do not
        func cells(separator: String) -> String {
            "a\(separator)b\n" + String(repeating: separator, count: 999_997 + extra) + "a"
                + String(repeating: separator, count: 1_000)
        }
        return switch self {
        case .cellsInAFile: cells(separator: ",")
        case .cellsInAPaste: cells(separator: "\t")
        case .cellsInMarkdownTables:
            // With no name in common, the row of table number `n` has `n` cells
            (1...1_412 + extra).map { "| Name \($0) |\n|--|\n| a |\n" }.joined(separator: "\n")
        case .missingCellsInMarkdownTables:
            sparseTable(names: 501, rows: 500) + "\n" + sparseTable(names: 501, rows: 500 + extra)
        case .charactersInACellOfAFile: "\(longText),a"
        case .charactersInACellOfAPaste: "\(longText)\ta"
        case .charactersInACellOfAMarkdownTable: "| Tune |\n|--|\n| \(longText) |"
        case .charactersInAPaste:
            String(repeating: longText.prefix(50_000) + "\t", count: 400) + (isOver ? "a" : "")
        case .charactersInALineOfAList: "Lost Girl\n  \(longText) \t"
        case .charactersInALineBesideAMarkdownTable: "| Tune |\n|--|\n| Lost Girl |\n\n\(longText)"
        case .linesAroundMarkdownTables:
            // Three groups that are together one list, with no group over the limit alone
            [33_333, 33_333, 33_334 + extra].map { String(repeating: "-\n", count: $0) }
                .joined(separator: "| Tune |\n|--|\n| Lost Girl |\n")
        case .tunesOfAList:
            // A thousand titles of two letters on each line
            String(
                repeating: Self.letters.prefix(20).flatMap { first in Self.letters.map { "\(first)\($0)" } }
                    .joined(separator: " / ") + "\n", count: 100) + (isOver ? "a" : "")
        }
    }

    func read(_ text: String) throws {
        switch self {
        case .cellsInAFile, .charactersInACellOfAFile: _ = try DelimitedText.rows(inFile: text)
        case .cellsInAPaste, .charactersInACellOfAPaste, .charactersInAPaste:
            _ = try #require(try DelimitedText.rows(inPaste: text))
        case .cellsInMarkdownTables, .missingCellsInMarkdownTables, .charactersInACellOfAMarkdownTable,
            .charactersInALineBesideAMarkdownTable,
            .linesAroundMarkdownTables:
            _ = try #require(try MarkdownTable(text))
        case .charactersInALineOfAList, .tunesOfAList: _ = try ListReader.read(text)
        }
    }
}

/// A Markdown table whose rows have only one cell.
private func sparseTable(names: Int, rows: Int) -> String {
    func line(_ cell: String) -> String { String(repeating: "|\(cell)", count: names) + "|\n" }
    return line("a") + line("-") + String(repeating: "|x\n", count: rows)
}

struct ImportTextLimitTests {
    @Test(arguments: ImportTextLimit.allCases)
    fileprivate func refusesATextOnlyOverItsLimit(_ limit: ImportTextLimit) throws {
        try limit.read(limit.text(isOver: false))
        #expect(throws: ImportTextError.tooLarge) { try limit.read(limit.text(isOver: true)) }
    }

    /// The Markdown package ends a table where it has added too many missing cells, and the rows after
    /// that would be read as a list.
    @Test func keepsOrRefusesEveryRowOfASparseMarkdownTable() throws {
        let table = try #require(try MarkdownTable(sparseTable(names: 501, rows: 1_000)))
        #expect(table.rows.count == 1_001)
        #expect(table.otherTunes.isEmpty)
        #expect(throws: ImportTextError.tooLarge) { try MarkdownTable(sparseTable(names: 30, rows: 20_000)) }
    }

    /// A pasted list can be larger than a table.
    @Test func aPastedListHasNoLimitForItsCells() throws {
        #expect(try DelimitedText.rows(inPaste: String(repeating: "\t\t1.\n", count: 340_000)) == nil)
    }
}
