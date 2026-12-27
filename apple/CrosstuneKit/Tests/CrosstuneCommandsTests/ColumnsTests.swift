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

struct ColumnsTests {
    @Test(arguments: columnsCases.filter { $0.text == nil })
    fileprivate func readsTheSharedTable(_ fixture: ColumnsCase) throws {
        let expected = try #require(fixture.expected)
        let table = ImportTable(rows: try #require(fixture.rows))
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
}
