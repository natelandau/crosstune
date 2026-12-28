import CrosstuneCommands
import Foundation

/// What a source gave, ready for its next page.
enum FoundData: Sendable {
    /// `needsAI` says that the rules likely read the list badly.
    case list(ListRead, needsAI: Bool)
    case table(ReadTable)
    /// A file with several tabs to choose from.
    case workbook(FoundWorkbook)

    /// Reads a pasted text or a text file: as a Markdown table, then as the cells of a spreadsheet,
    /// then as a list. A table with nothing in it, such as a line of dashes, is a list too.
    ///
    /// - Throws: ``ImportTextError/tooLarge`` when the text holds too much.
    static func inText(
        _ text: String, played: Set<String>, readList: (String) async throws -> ListRead
    ) async throws -> FoundData {
        if let markdown = try MarkdownTable(text) {
            let found = FoundTable(
                table: ImportTable(rows: markdown.rows, isMarkdown: true), otherTunes: markdown.otherTunes)
            if !found.isBlank { return .table(ReadTable(found, played: played)) }
        }
        try Task.checkCancellation()
        if let rows = try DelimitedText.rows(inPaste: text) {
            let found = FoundTable(table: ImportTable(rows: rows))
            if !found.isBlank { return .table(ReadTable(found, played: played)) }
        }
        try Task.checkCancellation()
        let read = try await readList(text)
        return .list(read, needsAI: needsAI(text, read: read))
    }

    /// Reads the bytes of a file, by the kind that its name gives.
    static func inFile(
        _ data: Data, at url: URL, played: Set<String>, readList: (String) async throws -> ListRead
    ) async throws -> FoundData {
        switch url.pathExtension.lowercased() {
        case "xlsx":
            let workbook = FoundWorkbook(
                try Workbook.read(data), name: url.deletingPathExtension().lastPathComponent)
            let tabs = workbook.tabs.filter { !$0.isBlank }
            guard let first = tabs.first else { throw ImportFile.ReadError.noTunes }
            return tabs.count == 1 ? .table(ReadTable(first.found, played: played)) : .workbook(workbook)
        case "csv", "tsv":
            let found = FoundTable(table: ImportTable(rows: try DelimitedText.rows(inFile: ImportText.decode(data))))
            guard !found.isBlank else { throw ImportFile.ReadError.noTunes }
            return .table(ReadTable(found, played: played))
        default:
            let found = try await inText(ImportText.decode(data), played: played, readList: readList)
            if case .list(let read, _) = found, read.tunes.isEmpty { throw ImportFile.ReadError.noTunes }
            return found
        }
    }
}
