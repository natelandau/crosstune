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
        let markdown = fixture.text.map { MarkdownTable($0) }
        guard let expected = fixture.expected else {
            #expect(markdown == .some(nil))
            return
        }
        let rows = try #require(fixture.rows ?? markdown??.rows)
        #expect(markdown??.otherTunes.map(\.withoutSource) == expected.otherTunes?.map(\.foundTune))

        let table = ImportTable(rows: rows, isMarkdown: fixture.text != nil)
        var choices = table.chooseColumns(played: Set(fixture.instruments))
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
            table.tunes(with: choices, date1904: fixture.date1904 ?? false) == expected.tunes.map(\.foundTune))
    }

    /// Marks inside each other can end the app when they are read by recursion, and tables that share
    /// no name can fill the memory.
    @Test(arguments: HostileMarkdown.allCases)
    fileprivate func readsHostileMarkdown(_ markdown: HostileMarkdown) {
        #expect(MarkdownTable(markdown.text)?.rows == markdown.rows)
    }
}

private enum HostileMarkdown: CaseIterable {
    case nestedQuotes, nestedLists, nestedMarks, nestedMarksAfterBackticks, nestedMarksInACell, tablesWithNoNameInCommon

    var text: String {
        let table = "| Tune |\n|--|\n| Lost Girl |"
        let marks = String(repeating: "*a **a ", count: 5_000)
        return switch self {
        case .nestedQuotes: String(repeating: "> ", count: 5_000) + "a\n" + table
        case .nestedLists: String(repeating: "- ", count: 5_000) + "a\n" + table
        case .nestedMarks: marks + String(repeating: "b** b* ", count: 5_000) + "\n" + table
        case .nestedMarksAfterBackticks:
            "``` ` " + marks + String(repeating: "b** b* ", count: 5_000) + "\n" + table
        case .nestedMarksInACell: "| Tune |\n|--|\n| Lost Girl | \(marks) |"
        case .tablesWithNoNameInCommon: (0..<2_000).map { "| Name \($0) |\n|--|\n" }.joined(separator: "\n")
        }
    }

    var rows: [[String]]? {
        switch self {
        case .nestedQuotes, .nestedLists, .nestedMarks, .nestedMarksAfterBackticks: [["Tune"], ["Lost Girl"]]
        case .nestedMarksInACell:
            [["Tune", ""], ["Lost Girl", String(String(repeating: "*a **a ", count: 5_000).dropLast())]]
        case .tablesWithNoNameInCommon: nil
        }
    }
}
