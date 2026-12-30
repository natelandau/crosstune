import CrosstuneCommands

/// A table that a source gave. Its cells are cleaned already, so it can be read again with every
/// change of its columns.
struct FoundTable: Sendable {
    let table: ImportTable
    /// ``Workbook/date1904`` for the tab of an Excel file.
    var date1904 = false
    /// The tunes of a pasted text that stand beside its table.
    var otherTunes: [FoundTune] = []

    var isBlank: Bool { table.isBlank && otherTunes.isEmpty }
}

/// A table with what each column gives, and what it holds when it is read so.
struct ReadTable: Sendable {
    let found: FoundTable
    let choices: ColumnChoices
    let reading: TableReading

    /// Reads the table. It goes through every row, so make one off the main actor.
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    init(_ found: FoundTable, choices: ColumnChoices) throws {
        self.found = found
        self.choices = choices
        reading = try found.table.read(with: choices, date1904: found.date1904)
    }

    /// Reads the table with the columns that its names and values suggest. `played` holds the
    /// musician's instruments.
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    init(_ found: FoundTable, played: Set<String>) throws {
        try self.init(found, choices: found.table.chooseColumns(played: played))
    }

    /// How many tunes the table and the text beside it give, also past the most that one import adds.
    var tuneCount: Int { reading.tuneCount + found.otherTunes.count }

    /// The tunes to review. A table with no titles gives none, and then the tunes beside it wait too.
    var tunes: [FoundTune] {
        choices.hasTitle ? reading.tunes.map(\.tune) + found.otherTunes : []
    }

    /// How many tunes the table holds past the ones that were read.
    var unreadCount: Int { choices.hasTitle ? reading.tuneCount - reading.tunes.count : 0 }
}
