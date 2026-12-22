import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary

/// One instrument's tuning or capo as a row of Details shows it, for a tune or a recording.
struct TuningRow: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case tuning(String)
        case capo(String)
    }

    let kind: Kind
    let label: String
    /// Nil while unset.
    let text: String?
}

enum TuningDetailRows {
    /// Every set tuning and capo, a capo after its tuning, in the usual instrument order. An
    /// instrument this build does not know gives no row.
    static func set(_ tunings: JSONObject, played: Set<String>) -> [TuningRow] {
        Vocabulary.instruments.flatMap { rows(tunings, instrument: $0, played: played) }.filter { $0.text != nil }
    }

    /// The instruments the musician plays, or that hold a capo, that hold no tuning, in the usual
    /// order.
    static func addable(_ tunings: JSONObject, instruments: Set<String>) -> [String] {
        TuneFormModel.tuningInstruments(instruments, tunings: tunings).filter {
            tuningEntry(tunings, instrument: $0).tuning?.isEmpty != false
        }
    }

    /// The instrument's tuning row, then its capo row where it takes a capo or holds a fret.
    static func rows(_ tunings: JSONObject, instrument: String, played: Set<String>) -> [TuningRow] {
        let entry = tuningEntry(tunings, instrument: instrument)
        let tuning = TuningRow(
            kind: .tuning(instrument), label: TuneFieldLabels.tuning(instrument, played: played),
            text: entry.tuning?.isEmpty == false ? entry.tuning : nil)
        guard Vocabulary.capoInstruments.contains(instrument) || entry.capo != nil else { return [tuning] }
        let capo = TuningRow(
            kind: .capo(instrument), label: TuneFieldLabels.capo(instrument, played: played),
            text: entry.capo.map { "\($0)" })
        return [tuning, capo]
    }
}
