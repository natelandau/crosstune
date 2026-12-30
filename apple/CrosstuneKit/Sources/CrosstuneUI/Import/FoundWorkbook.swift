import CrosstuneCommands

/// An Excel file whose tabs can be imported one at a time.
struct FoundWorkbook: Sendable {
    struct Tab: Identifiable, Sendable {
        /// The place of the tab in the file.
        let id: Int
        let name: String
        let found: FoundTable
        /// How many rows give a tune as the columns page of the tab opens, so both say one number.
        let rowCount: Int
        /// Whether the tab holds nothing to import.
        let isBlank: Bool
    }

    /// The name of the file without its extension.
    let name: String
    let tabs: [Tab]

    /// Cleans the cells of every tab and counts their tunes, which is slow for a large file. `played`
    /// holds the musician's instruments.
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    init(_ workbook: Workbook, name: String, played: Set<String>) throws {
        self.name = name
        tabs = try workbook.tabs.enumerated().map { index, tab in
            let found = FoundTable(table: try ImportTable(rows: tab.rows), date1904: workbook.date1904)
            return Tab(
                id: index, name: tab.name, found: found,
                rowCount: try ReadTable(found, played: played).tuneCount, isBlank: found.isBlank)
        }
    }
}
