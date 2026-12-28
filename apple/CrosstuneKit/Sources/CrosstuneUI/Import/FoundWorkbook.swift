import CrosstuneCommands

/// An Excel file whose tabs can be imported one at a time.
struct FoundWorkbook: Sendable {
    struct Tab: Identifiable, Sendable {
        /// The place of the tab in the file.
        let id: Int
        let name: String
        let found: FoundTable
        /// How many rows hold a value, the one with the column names too.
        let rowCount: Int
        /// Whether the tab holds nothing to import.
        let isBlank: Bool
    }

    /// The name of the file without its extension.
    let name: String
    let tabs: [Tab]

    /// Cleans the cells of every tab, which is slow for a large file.
    init(_ workbook: Workbook, name: String) {
        self.name = name
        tabs = workbook.tabs.enumerated().map { index, tab in
            let found = FoundTable(table: ImportTable(rows: tab.rows), date1904: workbook.date1904)
            return Tab(
                id: index, name: tab.name, found: found, rowCount: found.table.filledRowCount,
                isBlank: found.isBlank)
        }
    }
}
