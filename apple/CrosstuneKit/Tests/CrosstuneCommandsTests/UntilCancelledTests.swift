import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneCommands

/// A person who leaves a large file must not wait for it to be read, so no reader goes on to its end
/// once its task is cancelled.
struct UntilCancelledTests {
    enum Reader: CaseIterable, Sendable {
        case file, paste, markdown, list, listQuality, workbook, cells, columns, tunes, countOfTunes
    }

    private static let rowCount = 2_000
    private static let table = ImportTable(rows: [["Title", "Key"]] + rows)
    /// Only its values say what its columns are.
    private static let tableWithNoNames = ImportTable(rows: rows)
    private static let rows = (1...rowCount).map { ["Tune \($0)", "A"] }
    private static let cellText = rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
    private static let list = ListRead(
        tunes: [FoundTune(title: "One"), FoundTune(title: "Two")], lineCount: rowCount)

    /// How much the reader took from its source, and none when it ended with an error.
    private static func amountRead(by reader: Reader) throws -> Int {
        switch reader {
        case .file: return try DelimitedText.rows(inFile: cellText).count
        case .paste: return try DelimitedText.rows(inPaste: cellText)?.count ?? 0
        case .markdown:
            let rows = rows.map { "| \($0.joined(separator: " | ")) |" }.joined(separator: "\n")
            return try MarkdownTable("| Title | Key |\n|---|---|\n\(rows)")?.rows.count ?? 0
        case .list: return try ListReader.read(rows.map { $0[0] }.joined(separator: "\n")).tunes.count
        case .listQuality:
            let prose = Array(repeating: String(repeating: "Sally Ann ", count: 9), count: rowCount)
            return needsAI(prose.joined(separator: "\n"), read: list) ? rowCount : 0
        case .workbook:
            let file = SharedCases.root.appending(path: "import/workbooks/two-tabs.xlsx")
            return try Workbook.read(Data(contentsOf: file)).tabs.count
        case .cells: return ImportTable(rows: rows).filledRowCount
        case .columns: return tableWithNoNames.chooseColumns(played: []).targets.count { $0 != .dontImport }
        case .tunes: return table.read(with: table.chooseColumns(played: []), limit: rowCount).tunes.count
        case .countOfTunes: return table.read(with: table.chooseColumns(played: []), limit: 1).tuneCount
        }
    }

    @Test(arguments: Reader.allCases)
    func aReaderStopsOnceItsTaskIsCancelled(reader: Reader) async throws {
        let whole = try Self.amountRead(by: reader)
        #expect(whole > 1)
        let part = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return (try? Self.amountRead(by: reader)) ?? 0
        }.value
        #expect(part < whole)
    }

    /// A cancel that comes in the middle of a loop is seen within a few hundred steps.
    @Test func aLoopEndsSoonAfterACancel() async {
        let steps = await Task {
            var steps = 0
            for step in (1...100_000).untilCancelled() {
                steps = step
                if step == 1_000 { withUnsafeCurrentTask { $0?.cancel() } }
            }
            return steps
        }.value
        #expect((1_000..<2_000).contains(steps))
    }
}
