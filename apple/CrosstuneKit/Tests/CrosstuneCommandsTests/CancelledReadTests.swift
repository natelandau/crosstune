import CrosstuneTestSupport
import Foundation
import Synchronization
import Testing

@testable import CrosstuneCommands

/// A person who leaves a large file must not wait for it to be read, and must not get a part of it.
struct CancelledReadTests {
    enum Reader: CaseIterable, Sendable {
        case file, paste, markdown, markdownWithTracks, list, listQuality, workbook, cells, columns, tunes
        case countOfTunes
    }

    private static let rows = (1...600).map { ["Tune \($0)", "A", "AEAE", "1/2/2020"] }
    private static let columnNames = ["Title", "Key", "Tuning", "Learned On"]
    private static let cellText = rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")

    private static func markdown(_ rows: [[String]]) -> String {
        let divider = rows[0].map { _ in "---" }
        return ([rows[0], divider] + rows.dropFirst()).map { "| \($0.joined(separator: " | ")) |" }
            .joined(separator: "\n")
    }

    /// Gives a reader with its source ready, so only the read itself runs under a cancel.
    private static func read(by reader: Reader) throws -> () throws -> Void {
        switch reader {
        case .file: return { _ = try DelimitedText.rows(inFile: cellText) }
        case .paste: return { _ = try DelimitedText.rows(inPaste: cellText) }
        case .markdown:
            let text = markdown([columnNames] + rows)
            return { _ = try MarkdownTable(text) }
        case .markdownWithTracks:
            // Only the values of the second table say what its first column is
            let tracks = markdown([["Track", "Key"]] + (1...300).map { ["Sally Ann \($0)", "D"] })
            let text = [markdown([columnNames] + rows), "Lost Girl", tracks].joined(separator: "\n\n")
            return { _ = try MarkdownTable(text) }
        case .list:
            let text = rows.map { $0[0] }.joined(separator: "\n")
            return { _ = try ListReader.read(text) }
        case .listQuality:
            let text = Array(repeating: "Sally Ann, Lost Girl, Cluck Old Hen", count: rows.count).joined(
                separator: "\n")
            let read = ListRead(tunes: [FoundTune(title: "One"), FoundTune(title: "Two")], lineCount: rows.count)
            return { _ = try needsAI(text, read: read) }
        case .workbook:
            let file = try Data(contentsOf: SharedCases.root.appending(path: "import/workbooks/two-tabs.xlsx"))
            return { _ = try Workbook.read(file) }
        case .cells: return { _ = try ImportTable(rows: rows) }
        case .columns:
            // Only its values say what its columns are
            let table = try ImportTable(rows: rows)
            return { _ = try table.chooseColumns(played: []) }
        case .tunes, .countOfTunes:
            let table = try ImportTable(rows: [columnNames] + rows)
            let choices = try table.chooseColumns(played: [])
            return { _ = try table.read(with: choices, limit: reader == .tunes ? rows.count : 1) }
        }
    }

    /// Runs `read` with a cancel that comes just before its check with this place, and gives how many
    /// checks it made.
    @discardableResult
    private static func run(cancelledAtCheck place: Int, _ read: () throws -> Void) throws -> Int {
        let checks = Mutex(0)
        let isTaskCancelled: @Sendable () -> Bool = {
            checks.withLock { count in
                count += 1
                return count > place
            }
        }
        try CancellationCheck.$isTaskCancelled.withValue(isTaskCancelled) { try read() }
        return checks.withLock { $0 }
    }

    @Test(arguments: Reader.allCases)
    func aCancelAtAnyPointOfAReadThrows(reader: Reader) throws {
        let read = try Self.read(by: reader)
        let checkCount = try Self.run(cancelledAtCheck: .max, read)
        #expect(checkCount > 1)
        // Every check of a short read, and some from each part of a long one
        for place in stride(from: 0, to: checkCount, by: max(1, checkCount / 40)) {
            #expect(throws: CancellationError.self, "At check \(place) of \(checkCount)") {
                try Self.run(cancelledAtCheck: place, read)
            }
        }
    }

    /// A cancel of the task itself, in the middle of a loop, is seen within a few hundred steps.
    @Test func aLoopEndsSoonAfterACancel() async {
        let steps = Mutex(0)
        await #expect(throws: CancellationError.self) {
            try await Task {
                var check = CancellationCheck()
                for step in 1...100_000 {
                    try check.step()
                    steps.withLock { $0 = step }
                    if step == 1_000 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }.value
        }
        #expect((1_000..<2_000).contains(steps.withLock { $0 }))
    }
}
