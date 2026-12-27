import CrosstuneVocabulary

extension ImportTable {
    /// The tunes that the rows give with these choices, one for each row with a value to import. A
    /// value that cannot be used becomes a note of its tune. With no column for the title there are
    /// none.
    ///
    /// `date1904` is ``Workbook/date1904`` for the tab of an Excel file, and false for other tables.
    public func tunes(with choices: ColumnChoices, date1904: Bool = false) -> [FoundTune] {
        guard let titleColumn = choices.targets.firstIndex(of: .title) else { return [] }
        let rows = valueRows(below: choices.headerRow)
        let dateColumn = choices.targets.firstIndex(of: .learnedOn)
        let dates = dateColumn.map { column in rows.lazy.map { cell($0, column).text } }
        let reader = RowReader(
            table: self, targets: choices.targets, titleColumn: titleColumn,
            dates: DateReader(dayOrder: dates.flatMap { DayOrder(onlyOneIn: $0) }, date1904: date1904),
            played: choices.played)
        return rows.compactMap(reader.tune)
    }
}

/// Reads the rows of a table with its columns settled.
private struct RowReader {
    private let table: ImportTable
    private let columns: [(column: Int, target: ColumnTarget)]
    private let titleColumn: Int
    private let modesColumn: Int?
    private let dates: DateReader
    private let played: Set<String>

    init(table: ImportTable, targets: [ColumnTarget], titleColumn: Int, dates: DateReader, played: Set<String>) {
        self.table = table
        self.titleColumn = titleColumn
        self.dates = dates
        self.played = played
        columns = targets.enumerated().filter(\.element.isImported).map { ($0.offset, $0.element) }
        modesColumn = targets.firstIndex(of: .modes)
    }

    func tune(row: Int) -> FoundTune? {
        var titleCell = TableCell.empty
        if titleColumn < table.cells[row].count {
            titleCell = TableCell(table.rows[row][titleColumn], removesMarkers: true)
        }
        // Links can be in very many columns, so a short row must not go through all of them
        let columns = columns.prefix { $0.column < table.cells[row].count }
        guard
            !titleCell.isEmpty
                || columns.contains(where: { $0.target != .title && !table.cell(row, $0.column).isEmpty })
        else { return nil }

        var tune = FoundTune(title: titleCell.text)
        var addresses = titleCell.addresses
        for (column, target) in columns {
            let cell = target == .title ? titleCell : table.cell(row, column)
            guard !cell.isEmpty else { continue }
            let written = table.rows[row][column]
            switch target {
            case .title:
                break
            case .notes:
                setNotes(written, of: &tune)
                continue
            default:
                if !cell.text.isEmpty { setValue(cell.text, written: written, row: row, target: target, of: &tune) }
            }
            if target == .title || target == .links {
                if target == .links { addresses += cell.addresses }
                for address in cell.addresses where isTooLong(address) { tune.note(.links, address) }
            } else {
                for address in cell.addresses { tune.note(target, address) }
            }
        }

        var seen: Set<[UInt8]> = []
        tune.links = addresses.filter { !isTooLong($0) && seen.insert(Array($0.utf8)).inserted }.map {
            FoundLink(url: $0)
        }
        return tune
    }

    private func isTooLong(_ address: String) -> Bool {
        address.unicodeScalars.count > Vocabulary.Limits.Link.url
    }

    private func setNotes(_ written: String, of tune: inout FoundTune) {
        let notes = trimmedText(importLines(of: written).map { String(scalars: $0) }.joined(separator: "\n"))
        if notes.unicodeScalars.count <= Vocabulary.Limits.Tune.notes {
            tune.notes = notes
        } else {
            tune.note(.notes, notes.replacing("\n", with: " "))
        }
    }

    /// Sets the value that the text of a cell gives, or notes the text when it gives none.
    private func setValue(_ text: String, written: String, row: Int, target: ColumnTarget, of tune: inout FoundTune) {
        typealias Limits = Vocabulary.Limits.Tune
        let scalars = Array(text.unicodeScalars)[...]
        func short(_ value: String, _ limit: Int) -> String? { value.unicodeScalars.count <= limit ? value : nil }
        func use<Value>(_ value: Value?, _ field: WritableKeyPath<FoundTune, Value?>) {
            if let value { tune[keyPath: field] = value } else { tune.note(target, text) }
        }

        switch target {
        case .status: use(WrittenStatus.status(scalars, isMarked: true), \.status)
        case .key: setKey(WrittenKey(scalars, letterCase: .any), text: text, row: row, of: &tune)
        case .modes:
            if let modes = writtenModes(scalars) { tune.modes = modes } else { tune.note(target, text) }
        case .tuning(let instrument):
            if let parts = tuningParts(in: written) {
                setTunings(parts, target: target, of: &tune)
            } else if !tune.hasTuningOrCapo(for: instrument), let tuning = usableTuning(text, for: instrument) {
                tune.tunings[instrument] = tuning
            } else {
                tune.note(target, text)
            }
        case .tunings:
            if let parts = tuningParts(in: written) {
                setTunings(parts, target: target, of: &tune)
            } else {
                tune.note(target, text)
            }
        case .genre: use(short(text, Limits.genre), \.genre)
        case .tuneType: use(short(text, Limits.tuneType), \.tuneType)
        case .partStructure: use(short(text, Limits.partStructure), \.partStructure)
        case .timeSignature: use(writtenTimeSignature(scalars), \.timeSignature)
        case .learnedOn: use(dates.date(scalars), \.learnedOn)
        case .alternateTitles:
            tune.alternateTitles = tune.usable(
                alternateTitles(in: cellLines(written).lines, of: tune.title), target: target,
                length: Limits.alternateTitles, count: Limits.alternateTitlesCount)
        case .composerNames:
            tune.composerNames = tune.usable(
                Names.tidy(cellLines(written).lines), target: target, length: Limits.composerNames,
                count: Limits.composerNamesCount)
        case .learnedFromNames:
            tune.learnedFromNames = tune.usable(
                Names.tidy(cellLines(written).lines), target: target, length: Limits.learnedFromNames,
                count: Limits.learnedFromNamesCount)
        case .links: tune.note(target, text)
        case .title, .notes, .dontImport, .chooseInstrument: break
        }
    }

    private func setTunings(_ parts: [TuningPart], target: ColumnTarget, of tune: inout FoundTune) {
        for part in parts {
            if let value = part.value(played: played), !tune.hasTuningOrCapo(for: value.instrument) {
                tune.tunings[value.instrument] = value.tuning
                tune.capos[value.instrument] = value.capo
            } else {
                tune.note(target, String(scalars: part.written))
            }
        }
    }

    /// A cell for the modes is more exact than a mode beside the key, so it wins.
    private func setKey(_ written: WrittenKey?, text: String, row: Int, of tune: inout FoundTune) {
        guard let written else { return tune.note(.key, text) }
        tune.key = written.key
        let modes = modesColumn.flatMap { writtenModes(Array(table.cell(row, $0).text.unicodeScalars)[...]) }
        if let modes {
            if !written.modes.isEmpty, written.modes != modes { tune.note(.key, text) }
        } else {
            tune.modes = written.modes
        }
    }
}

extension FoundTune {
    /// Keeps a value that has no place in the tune, so the person sees it.
    fileprivate mutating func note(_ target: ColumnTarget, _ value: String) {
        notImported.append("\(target.label) \(value)")
    }

    fileprivate func hasTuningOrCapo(for instrument: String) -> Bool {
        tunings[instrument] != nil || capos[instrument] != nil
    }

    /// The values that a list of the tune can hold. The others become notes.
    fileprivate mutating func usable(_ values: [String], target: ColumnTarget, length: Int, count: Int) -> [String] {
        var usable: [String] = []
        for value in values {
            if value.unicodeScalars.count <= length, usable.count < count {
                usable.append(value)
            } else {
                note(target, value)
            }
        }
        return usable
    }
}

/// The titles between `;`, ` / `, and line breaks, each once and without the tune's own title.
private func alternateTitles(in lines: [String], of title: String) -> [String] {
    var seen: Set<FoldedText> = [FoldedText(title)]
    return lines.flatMap { line in
        Array(line.unicodeScalars).split(separator: ";").flatMap(partsBetweenSlashes)
    }
    .map { $0.trimmedSpaces() }
    .filter(\.hasLetterOrNumber)
    .map { String(scalars: $0) }
    .filter { seen.insert(FoldedText($0)).inserted }
}

/// The parts between `" / "`, from left to right, so each separator uses its own characters.
private func partsBetweenSlashes(_ text: ScalarText) -> [ScalarText] {
    var parts: [ScalarText] = []
    var start = text.startIndex
    var index = start
    while index + 2 < text.endIndex {
        if text[index] == " ", text[index + 1] == "/", text[index + 2] == " " {
            parts.append(text[start..<index])
            index += 3
            start = index
        } else {
            index += 1
        }
    }
    return parts + [text[start...]]
}
