import CrosstuneVocabulary

/// What each column of a table gives, and which row holds the column names. ``ImportTable`` makes
/// the first choice, and the person can change it.
public struct ColumnChoices: Equatable, Sendable {
    /// One for each column.
    public private(set) var targets: [ColumnTarget]
    /// The place in the table's rows of the one that holds the column names, or nil when every row
    /// can give a tune.
    public private(set) var headerRow: Int?

    /// The musician's instruments, which settle a banjo in a cell.
    public let played: Set<String>
    /// For each tuning column whose name does not settle its instrument: the instruments that have
    /// every known tuning in it, which can be none.
    public let fittingInstruments: [Int: [String]]
    /// The columns that were first chosen as ``ColumnTarget/tunings``, so a person can go back to it.
    private let firstTuningsColumns: Set<Int>

    fileprivate init(
        targets: [ColumnTarget], headerRow: Int?, played: Set<String>, fittingInstruments: [Int: [String]]
    ) {
        self.targets = targets
        self.headerRow = headerRow
        self.played = played
        self.fittingInstruments = fittingInstruments
        firstTuningsColumns = Set(targets.indices.filter { targets[$0] == .tunings })
    }

    /// How many columns wait for an answer: each tuning column with no instrument, and the titles
    /// when no column holds them.
    public var leftToChoose: Int {
        targets.count { $0 == .chooseInstrument } + (hasTitle ? 0 : 1)
    }

    public var hasTitle: Bool { targets.contains(.title) }

    /// The instruments that a column gives tunings to and that are off in Settings.
    public var newlyPlayed: [String] {
        Vocabulary.instruments.filter { !played.contains($0) && targets.contains(.tuning(instrument: $0)) }
    }

    /// The targets that a person can choose for a column. `summary` is what the column shows now.
    public func offers(forColumn column: Int, summary: ColumnSummary) -> ColumnOffers {
        let offersTunings =
            summary.nameTheirInstruments || firstTuningsColumns.contains(column) || targets[column] == .tunings
        let offered = ColumnTarget.choices.filter { $0 != .tunings || offersTunings }
        guard let fitting = fittingInstruments[column], !fitting.isEmpty || targets[column] == .chooseInstrument
        else { return ColumnOffers(others: offered) }
        let suggested = fitting.map { ColumnTarget.tuning(instrument: $0) } + [.dontImport]
        let others = offered.filter { !suggested.contains($0) }
        return ColumnOffers(
            suggested: suggested, tunings: others.filter(\.isTuning), others: others.filter { !$0.isTuning })
    }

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
    ///
    /// - Throws: `CancellationError` once the task is cancelled.
    public func chooseColumns(played: Set<String>) throws -> ColumnChoices {
        let values = try ColumnValues(table: self, rows: valueRows(below: foundHeaderRow))
        let headers = (0..<columnCount).map { column in foundHeaderRow.map { cell($0, column).text } ?? "" }
        let names = headers.map { ColumnName($0) }

        var draft = ColumnDraft(count: columnCount)
        let nameMeanings = try meanings(of: names) { column, evidence in
            try values.moreThanHalf(of: column, where: evidence.fits)
        }
        for (column, meaning) in nameMeanings.enumerated() {
            if let meaning { draft.give(meaning, to: column) }
        }
        for column in names.indices where draft.isOpen(column) {
            let hasName = headers[column].unicodeScalars.contains(where: \.isLetterOrNumber)
            if let meaning = try meaning(of: column, name: names[column], hasName: hasName, values: values) {
                draft.give(meaning, to: column)
            }
        }
        if !draft.isTaken(.title) {
            let open = names.indices.filter { draft.isOpen($0) && names[$0] != .track }
            if let title = try titleColumn(among: open, values: values) { draft.give(.target(.title), to: title) }
        }
        let settled = try draft.settled(played: played, values: values)
        return ColumnChoices(
            targets: settled.targets, headerRow: foundHeaderRow, played: played,
            fittingInstruments: settled.fittingInstruments)
    }

    /// What more than half of the column's values are.
    private func meaning(
        of column: Int, name: ColumnName?, hasName: Bool, values: ColumnValues
    ) throws -> ColumnMeaning? {
        func fits(_ matches: (ScalarText) -> Bool) throws -> Bool {
            try values.moreThanHalf(of: column) { matches(Array($0.text.unicodeScalars)[...]) }
        }
        if try values.moreThanHalf(of: column, where: \.isOnlyLinks) { return .target(.links) }
        // An instrument alone is a tuning column by its own instruments only
        var isInstrument = false
        if case .instrument = name { isInstrument = true }
        if !isInstrument, try fits(isTuningInLetters) { return .tuning(instruments: Vocabulary.instruments) }
        if try fits({ WrittenStatus.status($0, isMarked: true) != nil }) { return .target(.status) }
        if try fits({ writtenModes($0) != nil }) { return .target(.modes) }
        if try fits({ writtenTimeSignature($0) != nil }) { return .target(.timeSignature) }
        // Last, and only with no name: a column such as `Section` holds A and B too
        if !hasName, try fits({ WrittenKey($0, letterCase: .any) != nil }) { return .target(.key) }
        return nil
    }

    /// The column with the most different texts, of those that hold words and not keys.
    private func titleColumn(among columns: [Int], values: ColumnValues) throws -> Int? {
        var check = CancellationCheck()
        var best: (column: Int, count: Int)?
        for column in columns {
            guard try values.moreThanHalf(of: column, where: { $0.text.unicodeScalars.contains(where: \.isLetter) }),
                try !values.moreThanHalf(
                    of: column, where: { WrittenKey(Array($0.text.unicodeScalars)[...], letterCase: .any) != nil })
            else { continue }
            let texts = try values[column].map { cell in
                try check.step()
                return FoldedText(cell.text)
            }
            let count = Set(texts).count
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

    /// The target of every column, with an instrument for each tuning column that has only one, and
    /// the instruments that fit each of those columns.
    func settled(
        played: Set<String>, values: ColumnValues
    ) throws -> (targets: [ColumnTarget], fittingInstruments: [Int: [String]]) {
        var draft = self
        var fittingInstruments: [Int: [String]] = [:]
        for (column, possible) in possibleInstruments.sorted(by: { $0.key < $1.key }) {
            if try values.nameTheirInstruments(in: column) {
                draft.targets[column] = .tunings
                continue
            }
            let tunings = Set(values[column].map { TextKey($0.text) })
            if tunings.isEmpty {
                draft.targets[column] = .dontImport
                continue
            }
            let fitting = try CrosstuneCommands.fittingInstruments(among: possible, tunings: tunings)
            fittingInstruments[column] = fitting
            if let instrument = onlyInstrument(of: fitting, played: played) {
                draft.give(.tuning(instrument: instrument), to: column, whenTaken: .chooseInstrument)
            } else {
                draft.targets[column] = .chooseInstrument
            }
        }
        return (draft.targets.map { $0 ?? .dontImport }, fittingInstruments)
    }
}

/// The targets that a menu offers for one column, in its groups.
public struct ColumnOffers: Equatable, Sendable {
    /// For a tuning column that can be for several instruments: the ones that fit, and Don't Import.
    /// Empty for any other column, whose targets are all in ``others``.
    public var suggested: [ColumnTarget] = []
    public var tunings: [ColumnTarget] = []
    public var others: [ColumnTarget]
}
