import CrosstuneCommands

/// What decides which instrument a tuning with no instrument goes to.
struct TuningChoices: Equatable, Sendable {
    /// The instruments that are on in Settings.
    var played: Set<String>
    /// The answer for every tuning that needs a question.
    var answer: LooseTuningAnswer?
    /// The answers in place of the instruments that got tunings with no question.
    var changedInstruments: [String: LooseTuningAnswer] = [:]

    /// A tune after its loose tuning went where the choices send it.
    struct Settled: Equatable {
        var tune: FoundTune
        /// What decided about the loose tuning, or nil when nobody had to.
        var given: LooseTuningAnswer?
        /// Whether the loose tuning still needs the answer.
        var isWaiting: Bool
    }

    /// Settles one tune alone, so a change to one row costs nothing for the others.
    func settle(_ tune: FoundTune) -> Settled {
        guard tune.looseTuning != nil else { return Settled(tune: tune, given: nil, isWaiting: false) }
        let row = ReviewRow(key: "", tune: tune)
        let settled = settleTunings(rows: [row], played: played)
        if settled.question != nil {
            return Settled(
                tune: answer.map { Self.tune($0, settled.rows) } ?? tune, given: answer, isWaiting: answer == nil)
        }
        guard let assumed = settled.assumed.first?.instrument else {
            return Settled(tune: settled.rows[0].tune, given: nil, isWaiting: false)
        }
        guard let changed = changedInstruments[assumed] else {
            return Settled(tune: settled.rows[0].tune, given: .instrument(assumed), isWaiting: false)
        }
        return Settled(tune: Self.tune(changed, [row]), given: changed, isWaiting: false)
    }

    /// Whether the person gave an answer after `earlier` that can send the loose tuning of `tune`
    /// somewhere. An answer that only went away, with its question, is none.
    func hasNewAnswer(since earlier: Self, for tune: FoundTune) -> Bool {
        if answer != nil, answer != earlier.answer { return true }
        if changedInstruments.contains(where: { earlier.changedInstruments[$0.key] != $0.value }) { return true }
        // An answer for the assumed instrument itself is stored as no change.
        guard case .instrument(let assumed) = settle(tune).given else { return false }
        return changedInstruments[assumed] == nil && earlier.changedInstruments[assumed] != nil
    }

    private static func tune(_ answer: LooseTuningAnswer, _ rows: [ReviewRow]) -> FoundTune {
        answerLooseTunings(answer, rows: rows)[0].tune
    }
}
