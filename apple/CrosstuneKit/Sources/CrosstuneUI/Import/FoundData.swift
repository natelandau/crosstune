import CrosstuneCommands
import Foundation

/// What a source gave, ready for its next page.
enum FoundData: Sendable {
    /// `untidyText` is the text of a list that the rules likely read badly, for AI to read.
    case list(ListRead, untidyText: String?)
    case table(ReadTable)
    /// A file with several tabs to choose from.
    case workbook(FoundWorkbook)

    /// Reads a pasted text or a text file: as a Markdown table, then as the cells of a spreadsheet,
    /// then as a list. A table with nothing in it, such as a line of dashes, is a list too.
    ///
    /// - Throws: ``ImportTextError/tooLarge`` when the text holds too much, or `CancellationError`.
    static func inText(
        _ text: String, played: Set<String>, parser: ImportParser, readList: (String) async throws -> ListRead
    ) async throws -> FoundData {
        if let table = try await parser.run({ try table(inText: text, played: played) }) { return .table(table) }
        let read = try await readList(text)
        return try await parser.run { .list(read, untidyText: try needsAI(text, read: read) ? text : nil) }
    }

    private static func table(inText text: String, played: Set<String>) throws -> ReadTable? {
        if let markdown = try MarkdownTable(text) {
            let found = FoundTable(
                table: try ImportTable(rows: markdown.rows, isMarkdown: true), otherTunes: markdown.otherTunes)
            if !found.isBlank { return try ReadTable(found, played: played) }
        }
        guard let rows = try DelimitedText.rows(inPaste: text) else { return nil }
        let found = FoundTable(table: try ImportTable(rows: rows))
        return found.isBlank ? nil : try ReadTable(found, played: played)
    }

    /// Reads the cells of a workbook: as a table when only one of its tabs holds something.
    ///
    /// - Throws: ``ImportFile/ReadError/noTunes`` when none does, or `CancellationError`.
    static func inWorkbook(_ workbook: Workbook, name: String, played: Set<String>) throws -> FoundData {
        let found = try FoundWorkbook(workbook, name: name)
        let tabs = found.tabs.filter { !$0.isBlank }
        guard let first = tabs.first else { throw ImportFile.ReadError.noTunes }
        return tabs.count == 1 ? .table(try ReadTable(first.found, played: played)) : .workbook(found)
    }

    /// Reads the bytes of a file, by the kind that its name gives.
    static func inFile(
        _ data: Data, at url: URL, played: Set<String>, parser: ImportParser,
        readList: (String) async throws -> ListRead
    ) async throws -> FoundData {
        switch url.pathExtension.lowercased() {
        case "xlsx":
            return try await parser.run {
                try inWorkbook(
                    Workbook.read(data), name: url.deletingPathExtension().lastPathComponent, played: played)
            }
        case "csv", "tsv":
            return try await parser.run {
                let rows = try DelimitedText.rows(inFile: ImportText.decode(data))
                let found = FoundTable(table: try ImportTable(rows: rows))
                guard !found.isBlank else { throw ImportFile.ReadError.noTunes }
                return .table(try ReadTable(found, played: played))
            }
        default:
            let text = try await parser.run { ImportText.decode(data) }
            let found = try await inText(text, played: played, parser: parser, readList: readList)
            // AI can find tunes where the rules found none.
            if case .list(let read, untidyText: nil) = found, read.tunes.isEmpty {
                throw ImportFile.ReadError.noTunes
            }
            return found
        }
    }
}
