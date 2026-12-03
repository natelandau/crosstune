import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary

/// How a tune's tunings read on screen, per instrument.
public enum TuningText {
    /// As ``tuningDisplay(_:instrument:withInstrument:)``, but nil for the instrument's standard tuning
    /// with no capo, which a row leaves unsaid.
    public static func summary(_ tunings: JSONObject, instrument: String, withInstrument: Bool = false) -> String? {
        let entry = tuningEntry(tunings, instrument: instrument)
        if entry.capo == nil, let tuning = entry.tuning, tuning == Vocabulary.standardTunings[instrument] {
            return nil
        }
        return tuningDisplay(tunings, instrument: instrument, withInstrument: withInstrument)
    }

    /// The tunings a tune row shows: one summary per instrument the musician plays, in the
    /// vocabulary's order, joined with middle dots. Nil when there is nothing to say.
    public static func row(_ tunings: JSONObject, instruments: Set<String>) -> String? {
        let parts = rowParts(tunings, instruments: instruments)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// ``row(_:instruments:)``'s summaries one by one, for a row that drops whole tunings
    /// rather than cut one short.
    public static func rowParts(_ tunings: JSONObject, instruments: Set<String>) -> [String] {
        // A player of one instrument knows whose tuning it is; two instruments can share a name.
        let withInstrument = instruments.count > 1
        return Vocabulary.instruments.filter(instruments.contains).compactMap {
            summary(tunings, instrument: $0, withInstrument: withInstrument)
        }
    }

    /// One line of a row that gives each instrument lines of its own.
    struct RowLine: Hashable, Sendable {
        let text: String
        /// Whether the line holds a tuning a person typed, rather than one the app suggests.
        let isTyped: Bool
    }

    /// ``rowParts(_:instruments:)`` as lines, with the capo of a typed tuning on a line of its own,
    /// so a limit on the typed line never cuts the capo.
    static func rowLines(_ tunings: JSONObject, instruments: Set<String>) -> [RowLine] {
        let withInstrument = instruments.count > 1
        return Vocabulary.instruments.filter(instruments.contains).flatMap { instrument -> [RowLine] in
            guard let summary = summary(tunings, instrument: instrument, withInstrument: withInstrument) else {
                return []
            }
            let entry = tuningEntry(tunings, instrument: instrument)
            guard let tuning = entry.tuning, Vocabulary.tuningSuggestions[instrument]?.contains(tuning) != true else {
                return [RowLine(text: summary, isTyped: false)]
            }
            let typed = setTuning([:], instrument: instrument, tuning: tuning, capo: nil)
            let capo = setTuning([:], instrument: instrument, tuning: nil, capo: entry.capo)
            return [
                tuningDisplay(typed, instrument: instrument, withInstrument: withInstrument)
                    .map { RowLine(text: $0, isTyped: true) },
                tuningDisplay(capo, instrument: instrument).map { RowLine(text: $0, isTyped: false) },
            ].compactMap(\.self)
        }
    }
}
