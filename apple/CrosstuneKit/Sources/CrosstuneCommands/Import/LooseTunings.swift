import CrosstuneVocabulary

/// An instrument, and the tunings from a review that it has.
public struct InstrumentTunings: Equatable, Sendable {
    public let instrument: String
    /// Each tuning once, as it was first written.
    public var tunings: [String]
    /// How many of the tunes have one of the tunings.
    public var tuneCount: Int
}

/// Asks once which instrument all the tunings that are left are for.
public struct LooseTuningQuestion: Equatable, Sendable {
    public var tuneCount: Int
    /// The instruments that have at least one of the tunings. Empty when none has.
    public var instruments: [InstrumentTunings]

    /// The instruments when several have every tuning, so nothing in the list can tell them apart.
    /// Empty otherwise.
    public var instrumentsWithEveryTuning: [String] {
        guard instruments.count > 1, instruments.allSatisfy({ $0.tuneCount == tuneCount }) else { return [] }
        return instruments.map(\.instrument)
    }
}

public enum LooseTuningAnswer: Equatable, Sendable {
    case instrument(String)
    case dontImport
}

/// The rows after each tuning that needs no question went to its instrument.
public struct SettledTunings: Equatable, Sendable {
    public var rows: [ReviewRow]
    /// The instruments that got tunings although the musician chose no instruments.
    public var assumed: [InstrumentTunings]
    /// Nil when no tuning is left.
    public var question: LooseTuningQuestion?
}

/// Gives each tuning with no instrument to the one it must be for. `played` holds the musician's
/// instruments.
public func settleTunings(rows: [ReviewRow], played: Set<String>) -> SettledTunings {
    var rows = rows
    var assumed = TuningsByInstrument()
    var left = TuningsByInstrument()
    var leftCount = 0

    for index in rows.indices {
        guard let tuning = rows[index].tune.takeLooseTuning() else { continue }
        let fitting = Vocabulary.instruments.filter { suggestedTuning(tuning, for: $0) != nil }
        let playedFitting = fitting.filter(played.contains)

        if playedFitting.count == 1 {
            rows[index].tune.setTuning(tuning, for: playedFitting[0])
        } else if played.isEmpty, fitting.count == 1 {
            let isStored = rows[index].tune.setTuning(tuning, for: fitting[0])
            if isStored, rows[index].included { assumed.add(tuning, to: fitting) }
        } else {
            rows[index].tune.looseTuning = tuning
            // The import does not add an unchecked row, so its tuning is no reason to ask
            guard rows[index].included else { continue }
            leftCount += 1
            left.add(tuning, to: fitting)
        }
    }

    return SettledTunings(
        rows: rows, assumed: assumed.inInstrumentOrder,
        question: leftCount == 0 ? nil : LooseTuningQuestion(tuneCount: leftCount, instruments: left.inInstrumentOrder))
}

private struct TuningsByInstrument {
    private var byInstrument: [String: InstrumentTunings] = [:]

    var inInstrumentOrder: [InstrumentTunings] { Vocabulary.instruments.compactMap { byInstrument[$0] } }

    mutating func add(_ tuning: String, to instruments: [String]) {
        for instrument in instruments {
            var entry = byInstrument[instrument] ?? InstrumentTunings(instrument: instrument, tunings: [], tuneCount: 0)
            if !entry.tunings.contains(where: { isSameTuning($0, tuning, for: instrument) }) {
                entry.tunings.append(tuning)
            }
            entry.tuneCount += 1
            byInstrument[instrument] = entry
        }
    }
}

/// The rows of ``settleTunings(rows:played:)`` with the answer used for every tuning that is left.
public func answerLooseTunings(_ answer: LooseTuningAnswer, rows: [ReviewRow]) -> [ReviewRow] {
    rows.map { row in
        var row = row
        if let tuning = row.tune.takeLooseTuning(), case .instrument(let instrument) = answer {
            row.tune.setTuning(tuning, for: instrument)
        }
        return row
    }
}

extension FoundTune {
    /// Removes the loose tuning and gives its text on one line. Gives nil when there is none, or
    /// when it is longer than a tuning can be: then it becomes a note.
    fileprivate mutating func takeLooseTuning() -> String? {
        guard let written = looseTuning else { return nil }
        looseTuning = nil
        let text = importLines(of: written).map { String(scalars: $0) }.joined(separator: " ")
        guard !isWithoutValue(text.unicodeScalars) else { return nil }

        let tuning = trimmedText(text)
        guard tuning.unicodeScalars.count <= Vocabulary.Limits.Tune.tuning else {
            notImported.append("Tuning \(tuning)")
            return nil
        }
        return tuning
    }

    /// Stores the tuning for the instrument, and gives whether it did. A tuning that the instrument
    /// already has stays, and a different one becomes a note.
    @discardableResult
    fileprivate mutating func setTuning(_ tuning: String, for instrument: String) -> Bool {
        guard let existing = filled(tunings[instrument]) else {
            tunings[instrument] = suggestedTuning(tuning, for: instrument) ?? tuning
            return true
        }
        if !isSameTuning(tuning, existing, for: instrument) {
            notImported.append("\(Vocabulary.instrumentLabels[instrument] ?? instrument) Tuning \(tuning)")
        }
        return false
    }
}
