import CrosstuneCommands
import Testing

/// A text at a limit of the shared rules, and the same text just over it.
private enum ImportTextLimit: CaseIterable {
    case cellsInAFile, cellsInAPaste, cellsInMarkdownTables
    case charactersInACellOfAFile, charactersInACellOfAPaste, charactersInACellOfAMarkdownTable
    case charactersInAPaste, charactersInALineOfAList, charactersInALineBesideAMarkdownTable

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
        case .charactersInACellOfAFile: "\(longText),a"
        case .charactersInACellOfAPaste: "\(longText)\ta"
        case .charactersInACellOfAMarkdownTable: "| Tune |\n|--|\n| \(longText) |"
        case .charactersInAPaste:
            String(repeating: longText.prefix(50_000) + "\t", count: 400) + (isOver ? "a" : "")
        case .charactersInALineOfAList: "Lost Girl\n\(longText)"
        case .charactersInALineBesideAMarkdownTable: "| Tune |\n|--|\n| Lost Girl |\n\n\(longText)"
        }
    }

    func read(_ text: String) throws {
        switch self {
        case .cellsInAFile, .charactersInACellOfAFile: _ = try DelimitedText.rows(inFile: text)
        case .cellsInAPaste, .charactersInACellOfAPaste, .charactersInAPaste:
            _ = try #require(try DelimitedText.rows(inPaste: text))
        case .cellsInMarkdownTables, .charactersInACellOfAMarkdownTable, .charactersInALineBesideAMarkdownTable:
            _ = try #require(try MarkdownTable(text))
        case .charactersInALineOfAList: _ = try ListReader.read(text)
        }
    }
}

struct ImportTextLimitTests {
    @Test(arguments: ImportTextLimit.allCases)
    fileprivate func refusesATextOnlyOverItsLimit(_ limit: ImportTextLimit) throws {
        try limit.read(limit.text(isOver: false))
        #expect(throws: ImportTextError.tooLarge) { try limit.read(limit.text(isOver: true)) }
    }

    /// A pasted list can be larger than a table.
    @Test func aPastedListHasNoLimitForItsCells() throws {
        #expect(try DelimitedText.rows(inPaste: String(repeating: "\t\t1.\n", count: 340_000)) == nil)
    }
}
