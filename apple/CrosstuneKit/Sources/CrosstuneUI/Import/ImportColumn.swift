import CrosstuneCommands

/// What a page shows of one column of a table, and of what the column goes to.
struct ImportColumn: Identifiable, Equatable, Sendable {
    /// The place of the column in the table, counted from 0.
    let id: Int
    /// The column's own name, or its place when it has none.
    let name: String
    /// The name for a screen reader, which tells it from a column with the same name.
    let spokenName: String
    /// Names the button that changes the target, unlike that of any other column.
    let buttonName: String
    /// Its first values.
    let samples: String
    let target: ColumnTarget
    /// Why the person must choose, or nil for a column that does not wait.
    let reason: String?
    let offers: ColumnOffers

    /// The columns of a table. `choices` can be ahead of the ones that the table was read with.
    static func all(of table: ReadTable, choices: ColumnChoices) -> [ImportColumn] {
        let summaries = table.reading.columns
        let names = summaries.enumerated().map { index, column in
            column.name.isEmpty ? ImportCopy.unnamedColumn(index + 1) : column.name
        }
        let counts = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
        return summaries.indices.map { index in
            let (name, summary, target) = (names[index], summaries[index], choices.targets[index])
            let spokenName = counts[name] == 1 ? name : ImportCopy.repeatedColumn(name, place: index + 1)
            let instruments = summary.instrumentsWithEveryTuning
            let reason =
                instruments.isEmpty ? ImportCopy.tuningHasNoInstrument : ImportCopy.allUseTunings(instruments)
            return ImportColumn(
                id: index, name: name, spokenName: spokenName,
                buttonName: ImportCopy.column(spokenName, goesTo: target.label),
                samples: summary.samples.joined(separator: ", "), target: target,
                reason: target == .chooseInstrument ? reason : nil,
                offers: choices.offers(forColumn: index, summary: summary))
        }
    }
}

extension ImportModel {
    /// The columns of the opened table, or none when the tunes came from no table.
    var importColumns: [ImportColumn] {
        guard let columns, let columnChoices else { return [] }
        return ImportColumn.all(of: columns, choices: columnChoices)
    }
}
