import CrosstuneVocabulary

/// A part of a cell that says which instruments its tunings are for, such as
/// `Guitar: DADGAD, capo 2`.
struct TuningPart {
    /// The value of a part for one instrument, with a tuning, a capo, or both.
    struct Value {
        let instrument: String
        var tuning: String?
        var capo: Int64?
    }

    let written: ScalarText
    /// The instruments that the text before the first `:` can mean, or nil when it is no instrument.
    fileprivate let instruments: [String]?
    /// The text after the first `:`.
    private let rest: ScalarText

    fileprivate init(_ written: ScalarText) {
        self.written = written
        let colon = written.firstIndex(of: ":")
        instruments = colon.flatMap { ColumnName.instruments(named: String(scalars: written[..<$0])) }
        rest = colon.map { written[($0 + 1)...].trimmedSpaces() } ?? []
    }

    /// Reads the part, or gives nil when it has no place in the tune. `played` holds the musician's
    /// instruments, which settle a banjo.
    func value(played: Set<String>) -> Value? {
        guard let instruments, !rest.isEmpty else { return nil }
        let (tuningText, writtenCapo) = Self.splitCapo(rest)
        let tuning = String(scalars: tuningText)
        guard
            let instrument = instruments.count == 1
                ? instruments[0]
                : onlyInstrument(
                    of: tuning.isEmpty ? instruments : keptInstruments(of: instruments, among: instruments, tuning),
                    played: played)
        else { return nil }

        var value = Value(instrument: instrument)
        if let writtenCapo {
            guard Vocabulary.capoInstruments.contains(instrument), let capo = Int64(writtenCapo),
                Vocabulary.capoFrets.contains(capo)
            else { return nil }
            value.capo = capo
        }
        if !tuning.isEmpty {
            guard let usable = usableTuning(tuning, for: instrument) else { return nil }
            value.tuning = usable
        }
        return value
    }

    /// The tuning, and the digits of the capo at the end, if there is one.
    private static func splitCapo(_ text: ScalarText) -> (tuning: ScalarText, capo: String?) {
        let word = "capo"
        let beforeDigits = text.trimmedEnd(where: \.isASCIIDigit)
        let throughWord = beforeDigits.trimmedEnd(where: isECMAScriptSpace)
        let digits = text[beforeDigits.endIndex...]
        guard !digits.isEmpty, throughWord.suffix(word.count).map(\.asciiLowercased).elementsEqual(word.unicodeScalars)
        else { return (text, nil) }

        let before = throughWord.dropLast(word.count)
        guard before.isEmpty || before.last == "," || before.last.map(isECMAScriptSpace) == true else {
            return (text, nil)
        }
        var tuning = before.trimmedEnd(where: isECMAScriptSpace)
        if tuning.last == "," { tuning = tuning.dropLast().trimmedEnd(where: isECMAScriptSpace) }
        return (tuning, String(scalars: digits))
    }
}

/// The parts of a tuning cell between `;` and line breaks, or nil when none names its instrument.
func tuningParts(in written: String) -> [TuningPart]? {
    guard written.utf8.contains(UInt8(ascii: ":")) else { return nil }
    let parts = cellLines(written).lines.flatMap { line in
        Array(line.unicodeScalars).split(separator: ";").map { $0.trimmedSpaces() }
    }
    .filter { !$0.isEmpty }.map(TuningPart.init)
    return parts.contains { $0.instruments != nil } ? parts : nil
}

/// The tuning as the app stores it, or nil when it is longer than a tuning can be.
func usableTuning(_ text: String, for instrument: String) -> String? {
    if let suggested = suggestedTuning(text, for: instrument) { return suggested }
    return text.unicodeScalars.count <= Vocabulary.Limits.Tune.tuning ? text : nil
}

/// The instruments that have every known tuning of a column.
///
/// - Throws: `CancellationError` once the task is cancelled.
func fittingInstruments(among possible: [String], tunings: Set<TextKey>) throws -> [String] {
    var check = CancellationCheck()
    var fitting = possible
    for tuning in tunings where !fitting.isEmpty {
        try check.step()
        fitting = keptInstruments(of: fitting, among: possible, tuning.text)
    }
    return fitting
}

/// The instruments of `fitting` that have the tuning, or all of them when none of `possible` has it.
private func keptInstruments(of fitting: [String], among possible: [String], _ tuning: String) -> [String] {
    let having = possible.filter { suggestedTuning(tuning, for: $0) != nil }
    return having.isEmpty ? fitting : fitting.filter(having.contains)
}

/// The one instrument left of those the musician plays, or else of all.
func onlyInstrument(of fitting: [String], played: Set<String>) -> String? {
    let playedFitting = fitting.filter(played.contains)
    if playedFitting.count == 1 { return playedFitting[0] }
    return playedFitting.isEmpty && fitting.count == 1 ? fitting[0] : nil
}
