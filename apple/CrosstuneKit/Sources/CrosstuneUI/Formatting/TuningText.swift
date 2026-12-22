import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary

/// How a tune's tunings read on screen, per instrument.
public enum TuningText {
    /// One instrument's tuning in a row.
    public struct RowPart: Hashable, Sendable {
        /// The instrument's name, nil where the row leaves it unsaid.
        public let instrument: String?
        /// The tuning, its capo, or both.
        public let text: String

        /// The name and the tuning as one string, "Mandolin: GDAE".
        public var shown: String { instrument.map { "\($0): \(text)" } ?? text }
    }

    /// As ``tuningDisplay(_:instrument:namedFor:)``, but nil for the instrument's standard tuning
    /// with no capo, which a row leaves unsaid.
    public static func summary(_ tunings: JSONObject, instrument: String) -> String? {
        let entry = tuningEntry(tunings, instrument: instrument)
        if entry.capo == nil, let tuning = entry.tuning, tuning == Vocabulary.standardTunings[instrument] {
            return nil
        }
        return tuningDisplay(tunings, instrument: instrument)
    }

    /// The tunings a tune row shows: one summary per instrument the musician plays, in the
    /// vocabulary's order, joined with middle dots. Nil when there is nothing to say.
    public static func row(_ tunings: JSONObject, instruments: Set<String>) -> String? {
        let parts = rowParts(tunings, instruments: instruments)
        return parts.isEmpty ? nil : parts.map(\.shown).joined(separator: " · ")
    }

    /// ``row(_:instruments:)``'s summaries one by one, for a row that drops whole tunings
    /// rather than cut one short. `withStandard` also names a standard tuning.
    public static func rowParts(
        _ tunings: JSONObject, instruments: Set<String>, withStandard: Bool = false
    ) -> [RowPart] {
        // A player of one instrument knows whose tuning it is; two instruments can share a name.
        let withInstrument = instruments.count > 1
        return Vocabulary.instruments.filter(instruments.contains).compactMap { instrument in
            let text =
                withStandard
                ? tuningDisplay(tunings, instrument: instrument) : summary(tunings, instrument: instrument)
            return text.map {
                RowPart(
                    instrument: withInstrument ? Vocabulary.instrumentName(instrument, played: instruments) : nil,
                    text: $0)
            }
        }
    }
}
