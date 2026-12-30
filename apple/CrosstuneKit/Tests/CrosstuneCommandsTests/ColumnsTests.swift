import CrosstuneCommands
import Testing

private struct ColumnsCase: Decodable, CustomTestStringConvertible, Sendable {
    struct Change: Decodable, Sendable {
        let column: Int?
        let target: String?
        let columnNames: Bool?
    }

    struct Expected: Decodable, Sendable {
        let headerRow: Int?
        let targets: [String]
        let tunes: [ImportCaseTune]
        let otherTunes: [ImportCaseTune]?
    }

    let name: String
    let rows: [[String]]?
    let text: String?
    let instruments: [String]
    let date1904: Bool?
    let changes: [Change]?
    let expected: Expected?

    var testDescription: String { name }
}

/// The cases in `fixtures/import`, so this client and the web client read a table the same way.
private let columnsCases: [ColumnsCase] = importCases("columns.json")

extension ColumnTarget {
    /// Each target with one name by the name the shared cases give it.
    private static let bySharedName: [String: ColumnTarget] = [
        "title": .title, "alternate_titles": .alternateTitles, "status": .status, "key": .key, "modes": .modes,
        "tunings": .tunings,
        "genre": .genre, "tune_type": .tuneType, "time_signature": .timeSignature,
        "part_structure": .partStructure, "composer_names": .composerNames,
        "learned_from_names": .learnedFromNames, "learned_on": .learnedOn, "notes": .notes, "links": .links,
        "dont_import": .dontImport, "choose_instrument": .chooseInstrument,
    ]

    fileprivate init(sharedName: String) throws {
        if sharedName.hasPrefix("tuning:") {
            self = .tuning(instrument: String(sharedName.dropFirst("tuning:".count)))
        } else {
            self = try #require(Self.bySharedName[sharedName])
        }
    }
}

extension FoundTune {
    /// The tune without the line it came from, which is not part of the shared cases.
    fileprivate var withoutSource: FoundTune {
        var tune = self
        tune.source = ""
        return tune
    }
}

struct ColumnsTests {
    @Test(arguments: columnsCases)
    fileprivate func readsTheSharedTable(_ fixture: ColumnsCase) throws {
        let markdown = try fixture.text.map { try MarkdownTable($0) }
        guard let expected = fixture.expected else {
            #expect(markdown == .some(nil))
            return
        }
        let rows = try #require(fixture.rows ?? markdown??.rows)
        #expect(markdown??.otherTunes.map(\.withoutSource) == expected.otherTunes?.map(\.foundTune))

        let table = try ImportTable(rows: rows, isMarkdown: fixture.text != nil)
        var choices = try table.chooseColumns(played: Set(fixture.instruments))
        for change in fixture.changes ?? [] {
            if let isColumnNames = change.columnNames {
                choices.setFirstRowIsColumnNames(isColumnNames, in: table)
            } else {
                choices.setTarget(
                    try ColumnTarget(sharedName: #require(change.target)), forColumn: try #require(change.column))
            }
        }

        #expect(choices.headerRow == expected.headerRow)
        #expect(choices.targets == (try expected.targets.map { try ColumnTarget(sharedName: $0) }))
        #expect(
            try table.tunes(with: choices, date1904: fixture.date1904 ?? false) == expected.tunes.map(\.foundTune))
        // The tunes past the limit are counted by a rule of its own, which must agree with the reader.
        if choices.hasTitle {
            #expect(try table.read(with: choices, limit: 0).tuneCount == expected.tunes.count)
        }
    }

    /// `Character` holds the `|` and the mark after it together, so only scalars find the escape.
    @Test func readsAnEscapedBarBeforeACombiningMark() throws {
        let table = try MarkdownTable("| Tune |\n|--|\n| Lost\\|\u{301}Girl |")
        #expect(table?.rows == [["Tune"], ["Lost|\u{301}Girl"]])
    }

    /// Marks inside each other can end the app when they are read by recursion.
    @Test(arguments: HostileMarkdown.allCases)
    fileprivate func readsHostileMarkdown(_ markdown: HostileMarkdown) throws {
        guard let rows = markdown.rows else {
            #expect(throws: ImportTextError.tooLarge) { try MarkdownTable(markdown.text) }
            return
        }
        #expect(try MarkdownTable(markdown.text)?.rows == rows)
    }
}

struct LongRunOfMarksTests {
    /// Two kinds of combining marks in turn, as long as a cell or line can be.
    private let marks = "a" + String(repeating: "\u{301}\u{323}", count: 24_900)

    /// Folding or comparing such a text again and again takes minutes.
    @Test(.timeLimit(.minutes(1)), arguments: ["Banjo", "Other"])
    func readsAColumn(_ name: String) throws {
        let table = try ImportTable(rows: [["Title", name]] + Array(repeating: ["Lost Girl", marks], count: 10))
        #expect(try table.tunes(with: table.chooseColumns(played: [])).count == 10)
    }

    @Test(.timeLimit(.minutes(1))) func readsAList() throws {
        let lines = Array(repeating: marks, count: 20) + Array(repeating: "Lost Girl (\(marks))", count: 20)
        #expect(try ListReader.read(lines.joined(separator: "\n")).tunes.count == 40)
    }
}

private enum HostileMarkdown: CaseIterable {
    case nestedQuotes, nestedLists, nestedMarks, nestedMarksAfterBackticks, nestedMarksInACell
    case nestedMarksInACellOverTheLimit, rowsOfEmptyCells

    var text: String {
        let table = "| Tune |\n|--|\n| Lost Girl |"
        let marks = String(repeating: "*a **a ", count: 3_300)
        return switch self {
        case .nestedQuotes: String(repeating: "> ", count: 5_000) + "a\n" + table
        case .nestedLists: String(repeating: "- ", count: 5_000) + "a\n" + table
        case .nestedMarks: marks + String(repeating: "b** b* ", count: 3_300) + "\n" + table
        case .nestedMarksAfterBackticks:
            "``` ` " + marks + String(repeating: "b** b* ", count: 3_300) + "\n" + table
        case .nestedMarksInACell: "| Tune |\n|--|\n| Lost Girl | \(marks) |"
        case .nestedMarksInACellOverTheLimit: "| Tune |\n|--|\n| \(marks + marks + marks) |"
        case .rowsOfEmptyCells:
            "| Tune |\n|--|\n"
                + String(repeating: String(repeating: "|", count: Self.emptyCellCount + 1) + "x\n", count: 2)
        }
    }

    private static let emptyCellCount = 60_000

    private static let emptyCells = Array(repeating: "", count: emptyCellCount)

    /// Nil for a text that is refused.
    var rows: [[String]]? {
        switch self {
        case .nestedQuotes, .nestedLists, .nestedMarks, .nestedMarksAfterBackticks: [["Tune"], ["Lost Girl"]]
        case .nestedMarksInACell:
            [["Tune", ""], ["Lost Girl", String(String(repeating: "*a **a ", count: 3_300).dropLast())]]
        case .nestedMarksInACellOverTheLimit: nil
        case .rowsOfEmptyCells:
            [["Tune"] + Self.emptyCells]
                + Array(repeating: Self.emptyCells + ["x"], count: 2)
        }
    }
}
