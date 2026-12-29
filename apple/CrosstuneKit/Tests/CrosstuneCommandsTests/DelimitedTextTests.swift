import CrosstuneCommands
import CrosstuneTestSupport
import Foundation
import Testing

private struct DelimitedCase: Decodable, CustomTestStringConvertible, Sendable {
    enum Source: String, Decodable, Sendable { case file, paste }

    let name: String
    let text: String
    let from: Source
    let expected: [[String]]?

    var testDescription: String { name }
}

/// The cases in `fixtures/import`, so this client and the web client cut a text the same way.
private let delimitedCases: [DelimitedCase] = importCases("delimited.json")

/// The shared rules let a reader leave out the empty cells and rows at the end.
private func withoutEmptyEnds(_ rows: [[String]]) -> [[String]] {
    let rows = rows.map { row in Array(row[..<((row.lastIndex { !$0.isEmpty } ?? -1) + 1)]) }
    return Array(rows[..<((rows.lastIndex { !$0.isEmpty } ?? -1) + 1)])
}

struct DelimitedTextTests {
    @Test(arguments: delimitedCases)
    fileprivate func cutsTheSharedText(_ fixture: DelimitedCase) throws {
        let rows =
            switch fixture.from {
            case .file: try DelimitedText.rows(inFile: fixture.text)
            case .paste: try DelimitedText.rows(inPaste: fixture.text)
            }
        #expect(rows == fixture.expected.map(withoutEmptyEnds))
    }

    /// The file is the one that the export tests expect, so what the app writes can come back.
    @Test func readsTheTuningsOfAnExport() throws {
        let file = try Data(contentsOf: SharedCases.root.appending(path: "export/tunes.csv"))
        let rows = try DelimitedText.rows(inFile: ImportText.decode(file))
        let table = try ImportTable(rows: rows)
        let tunes = try table.tunes(with: table.chooseColumns(played: []))
        #expect(
            tunes.map(\.tunings) == [
                [:], ["violin": "Cross A (AEAE)", "guitar": "Standard (EADGBE)", "mandolin": "Standard (GDAE)"],
                ["violin": "Standard (GDAE)"], [:], ["guitar": "DADGAD"], [:],
            ])
        #expect(tunes.map(\.capos) == [[:], ["guitar": 2, "mandolin": 2], [:], [:], [:], ["mandolin": 3]])
    }
}
