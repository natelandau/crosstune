import CrosstuneVocabulary

/// What each column of a table gives, and which row holds the column names. ``ImportTable`` makes
/// the first choice, and the person can change it.
public struct ColumnChoices: Equatable, Sendable {
    /// One for each column.
    public private(set) var targets: [ColumnTarget]
    /// The place in the table's rows of the one that holds the column names, or nil when every row
    /// can give a tune.
    public private(set) var headerRow: Int?

    /// Gives a column another target. A column that had it becomes Don't Import, except for a target
    /// that several columns can have.
    public mutating func setTarget(_ target: ColumnTarget, forColumn column: Int) {
        if !target.canRepeat {
            for other in targets.indices where targets[other] == target { targets[other] = .dontImport }
        }
        targets[column] = target
    }

    /// Answers whether the first row of the table is its column names. The targets stay.
    public mutating func setFirstRowIsColumnNames(_ isColumnNames: Bool, in table: ImportTable) {
        headerRow = isColumnNames ? table.foundHeaderRow ?? table.cells.firstIndex { !$0.isEmpty } : nil
    }
}

extension ImportTable {
    /// Chooses what each column gives from its name, and then from its values. `played` holds the
    /// musician's instruments, which settle a tuning column that names none.
    public func chooseColumns(played: Set<String>) -> ColumnChoices {
        let values = ColumnValues(table: self, rows: valueRows(below: foundHeaderRow))
        let headers = (0..<columnCount).map { column in foundHeaderRow.map { cell($0, column).text } ?? "" }
        let names = headers.map { ColumnName($0) }

        var draft = ColumnDraft(count: columnCount)
        let nameMeanings = meanings(of: names) { column, evidence in
            values.moreThanHalf(of: column, where: evidence.fits)
        }
        for (column, meaning) in nameMeanings.enumerated() {
            if let meaning { draft.give(meaning, to: column) }
        }
        for column in names.indices where draft.isOpen(column) {
            let hasName = headers[column].unicodeScalars.contains(where: \.isLetterOrNumber)
            if let meaning = meaning(of: column, name: names[column], hasName: hasName, values: values) {
                draft.give(meaning, to: column)
            }
        }
        if !draft.isTaken(.title) {
            let open = names.indices.filter { draft.isOpen($0) && names[$0] != .track }
            if let title = titleColumn(among: open, values: values) { draft.give(.target(.title), to: title) }
        }
        return ColumnChoices(targets: draft.settled(played: played, values: values), headerRow: foundHeaderRow)
    }

    /// What more than half of the column's values are.
    private func meaning(
        of column: Int, name: ColumnName?, hasName: Bool, values: ColumnValues
    ) -> ColumnMeaning? {
        func fits(_ matches: (ScalarText) -> Bool) -> Bool {
            values.moreThanHalf(of: column) { matches(Array($0.text.unicodeScalars)[...]) }
        }
        if values.moreThanHalf(of: column, where: \.isOnlyLinks) { return .target(.links) }
        // An instrument alone is a tuning column by its own instruments only
        var isInstrument = false
        if case .instrument = name { isInstrument = true }
        if !isInstrument, fits(isTuningInLetters) { return .tuning(instruments: Vocabulary.instruments) }
        if fits({ WrittenStatus.status($0, isMarked: true) != nil }) { return .target(.status) }
        if fits({ writtenModes($0) != nil }) { return .target(.modes) }
        if fits({ writtenTimeSignature($0) != nil }) { return .target(.timeSignature) }
        // Last, and only with no name: a column such as `Section` holds A and B too
        if !hasName, fits({ WrittenKey($0, letterCase: .any) != nil }) { return .target(.key) }
        return nil
    }

    /// The column with the most different texts, of those that hold words and not keys.
    private func titleColumn(among columns: [Int], values: ColumnValues) -> Int? {
        var best: (column: Int, count: Int)?
        for column in columns {
            guard values.moreThanHalf(of: column, where: { $0.text.unicodeScalars.contains(where: \.isLetter) }),
                !values.moreThanHalf(
                    of: column, where: { WrittenKey(Array($0.text.unicodeScalars)[...], letterCase: .any) != nil })
            else { continue }
            let count = Set(values[column].map { FoldedText($0.text) }).count
            if count > best?.count ?? 0 { best = (column, count) }
        }
        return best?.column
    }
}

/// The targets while they are being chosen. A tuning column that can be for several instruments
/// waits until every other column has its target.
private struct ColumnDraft {
    private var targets: [ColumnTarget?]
    private var taken: Set<ColumnTarget> = []
    private var possibleInstruments: [Int: [String]] = [:]

    init(count: Int) { targets = Array(repeating: nil, count: count) }

    func isOpen(_ column: Int) -> Bool { targets[column] == nil && possibleInstruments[column] == nil }

    func isTaken(_ target: ColumnTarget) -> Bool { !target.canRepeat && taken.contains(target) }

    mutating func give(_ meaning: ColumnMeaning, to column: Int) {
        switch meaning {
        case .tuning(let instruments):
            if instruments.count == 1 {
                give(.tuning(instrument: instruments[0]), to: column, whenTaken: .dontImport)
            } else {
                possibleInstruments[column] = instruments
            }
        case .target(let target):
            give(target, to: column, whenTaken: .dontImport)
        }
    }

    private mutating func give(_ target: ColumnTarget, to column: Int, whenTaken other: ColumnTarget) {
        targets[column] = isTaken(target) ? other : target
        taken.insert(target)
    }

    /// The target of every column, with an instrument for each tuning column that has only one.
    func settled(played: Set<String>, values: ColumnValues) -> [ColumnTarget] {
        var draft = self
        for (column, possible) in possibleInstruments.sorted(by: { $0.key < $1.key }) {
            let tunings = Set(values[column].map(\.text))
            if tunings.isEmpty {
                draft.targets[column] = .dontImport
            } else if let instrument = Self.instrument(among: possible, played: played, tunings: tunings) {
                draft.give(.tuning(instrument: instrument), to: column, whenTaken: .chooseInstrument)
            } else {
                draft.targets[column] = .chooseInstrument
            }
        }
        return draft.targets.map { $0 ?? .dontImport }
    }

    /// The one instrument that has every known tuning, of those the musician plays, or else of all.
    private static func instrument(among possible: [String], played: Set<String>, tunings: Set<String>) -> String? {
        var fitting = possible
        for tuning in tunings where !fitting.isEmpty {
            let having = possible.filter { suggestedTuning(tuning, for: $0) != nil }
            if !having.isEmpty { fitting.removeAll { !having.contains($0) } }
        }
        let playedFitting = fitting.filter(played.contains)
        if playedFitting.count == 1 { return playedFitting[0] }
        return playedFitting.isEmpty && fitting.count == 1 ? fitting[0] : nil
    }
}
