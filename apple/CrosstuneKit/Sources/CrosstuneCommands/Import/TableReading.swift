import CrosstuneVocabulary

/// A tune that a table gave, and the place of its row in ``ImportTable/rows``.
public struct RowTune: Equatable, Sendable {
    public let row: Int
    public let tune: FoundTune
}

/// What a page shows of one column of a table.
public struct ColumnSummary: Equatable, Sendable {
    /// Empty when the column has no name.
    public let name: String
    /// Its first values, each cut to a short text.
    public let samples: [String]
    /// Whether each value says which instruments its tunings are for.
    public let nameTheirInstruments: Bool
    /// The instruments of a tuning column when several have every value of it, so nothing in the
    /// column can tell them apart. Empty otherwise.
    public let instrumentsWithEveryTuning: [String]
}

/// All that the pages of an import show of a table with one set of ``ColumnChoices``.
public struct TableReading: Equatable, Sendable {
    public let columns: [ColumnSummary]
    /// The first tunes, up to the limit. Empty while no column holds the titles.
    public let tunes: [RowTune]
    /// How many tunes the whole table gives, or how many rows while no column holds the titles.
    public let tuneCount: Int
    /// The first rows below the column names, up to the limit, to show while there are no tunes.
    public let firstRows: [Int]
}

extension ImportTable {
    /// Reads the table as the choices are now. It goes through every row, so call it off the main
    /// actor. Reading a tune is the slow part, so the ones past `limit` are only counted.
    ///
    /// `date1904` as for ``tunes(with:date1904:)``.
    public func read(
        with choices: ColumnChoices, date1904: Bool = false, limit: Int = importTuneLimit
    ) -> TableReading {
        let rows = valueRows(below: choices.headerRow)
        let values = ColumnValues(table: self, rows: rows)
        let reader = rowReader(of: rows, with: choices, date1904: date1904)
        var tunes: [RowTune] = []
        var unreadRows = rows[...]
        while let reader, tunes.count < limit, !Task.isCancelled, let row = unreadRows.popFirst() {
            if let tune = reader.tune(row: row) { tunes.append(RowTune(row: row, tune: tune)) }
        }
        return TableReading(
            columns: choices.targets.indices.map { column in
                summary(
                    of: column, headerRow: choices.headerRow, values: values,
                    fittingInstruments: choices.fittingInstruments[column] ?? [])
            },
            tunes: tunes,
            tuneCount: reader.map { reader in tunes.count + unreadRows.untilCancelled().count(where: reader.givesTune) }
                ?? rows.count,
            firstRows: Array(rows.prefix(limit)))
    }

    private func summary(
        of column: Int, headerRow: Int?, values: ColumnValues, fittingInstruments: [String]
    ) -> ColumnSummary {
        ColumnSummary(
            name: headerRow.map { cell($0, column).text } ?? "",
            samples: values[column].prefix(Self.sampleCount).map { Self.sample($0.shownText) },
            nameTheirInstruments: values.nameTheirInstruments(in: column),
            instrumentsWithEveryTuning: LooseTuningQuestion(
                tunings: values[column].untilCancelled().map(\.text), instruments: fittingInstruments
            ).instrumentsWithEveryTuning)
    }

    private static let sampleCount = 3
    /// A cell can hold a page of notes, and a sample only has to show what kind of value it is.
    private static let sampleLength = 80

    private static func sample(_ text: String) -> String {
        let cut = Array(text.unicodeScalars.prefix(sampleLength + 1))
        return cut.count <= sampleLength ? text : "\(String(scalars: cut.dropLast().trimmedSpaces()))…"
    }

    /// What a cell says, with its addresses only when it holds no text.
    public func shownText(row: Int, column: Int) -> String { cell(row, column).shownText }

    /// Whether no cell holds a letter or a number, so there is nothing to import.
    public var isBlank: Bool {
        !rows.contains { row in row.contains { $0.unicodeScalars.contains(where: \.isLetterOrNumber) } }
    }

    /// How many rows hold a value, the one with the column names too.
    public var filledRowCount: Int { cells.count { !$0.isEmpty } }
}

extension TableCell {
    fileprivate var shownText: String { text.isEmpty ? addresses.joined(separator: " ") : text }
}

extension LooseTuningQuestion {
    /// Counts for each of the instruments how many of the tunings it has.
    fileprivate init(tunings: [String], instruments: [String]) {
        var counts: [TextKey: Int] = [:]
        if instruments.count > 1 {
            for tuning in tunings.untilCancelled() { counts[TextKey(tuning), default: 0] += 1 }
        }
        self.init(
            tuneCount: tunings.count,
            instruments: instruments.map { instrument in
                let having = counts.untilCancelled().filter { suggestedTuning($0.key.text, for: instrument) != nil }
                return InstrumentTunings(
                    instrument: instrument, tunings: having.map(\.key.text),
                    tuneCount: having.reduce(0) { $0 + $1.value })
            })
    }
}
