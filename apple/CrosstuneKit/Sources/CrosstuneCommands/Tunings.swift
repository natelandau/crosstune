import CrosstuneStore
import CrosstuneVocabulary

/// An edit to one instrument's tuning, capo, or both, leaving every other instrument as stored.
public struct TuningChange: Hashable, Sendable {
    public let instrument: String
    public let tuning: Patch<String?>
    public let capo: Patch<Int64?>

    public init(instrument: String, tuning: Patch<String?> = .keep, capo: Patch<Int64?> = .keep) {
        self.instrument = instrument
        self.tuning = tuning
        self.capo = capo
    }
}

/// The tuning and capo an instrument's entry in a tune's tunings holds, or nils when it has
/// none. A pulled row can come from a server newer than this build, so an entry or field of a
/// shape this build does not know reads as unset rather than failing.
public func tuningEntry(_ tunings: JSONObject, instrument: String) -> (tuning: String?, capo: Int64?) {
    guard case .object(let entry) = tunings[instrument] ?? .null else { return (nil, nil) }
    var tuning: String?
    if case .string(let value) = entry["tuning"] ?? .null { tuning = value }
    var capo: Int64?
    if case .integer(let value) = entry["capo"] ?? .null { capo = value }
    return (tuning, capo)
}

/// One instrument's tuning, capo, or both: "Open G (gDGBD), capo 2", "Capo 2". Nil when the
/// tune holds neither. `namedFor` gives the instruments the musician plays, to start the text with
/// the instrument's name for them, "Mandolin: GDAE".
public func tuningDisplay(
    _ tunings: JSONObject, instrument: String, namedFor played: Set<String>? = nil
) -> String? {
    let entry = tuningEntry(tunings, instrument: instrument)
    let text: String
    switch (entry.tuning, entry.capo) {
    case (nil, nil): return nil
    case (let tuning?, nil): text = tuning
    case (nil, let capo?): text = "Capo \(capo)"
    case (let tuning?, let capo?): text = "\(tuning), capo \(capo)"
    }
    return played.map { withInstrumentName(text, instrument: instrument, played: $0) } ?? text
}

/// A tuning's text after its instrument's name, "Mandolin: GDAE", as rows and filter capsules show it.
public func withInstrumentName(_ text: String, instrument: String, played: Set<String>) -> String {
    "\(Vocabulary.instrumentName(instrument, played: played)): \(text)"
}

/// The tunings map with one instrument's entry replaced by `tuning` and `capo`, every other key
/// kept, and the entry dropped once both are nil. Written the way the API stores it: no null
/// fields, and no capo on an instrument that takes none, which the API refuses whatever its
/// value.
public func setTuning(_ tunings: JSONObject, instrument: String, tuning: String?, capo: Int64?) -> JSONObject {
    var entry: JSONObject = [:]
    if let tuning { entry["tuning"] = .string(tuning) }
    if let capo, Vocabulary.capoInstruments.contains(instrument) { entry["capo"] = .integer(capo) }
    var next = tunings
    if entry.isEmpty { next.removeValue(forKey: instrument) } else { next[instrument] = .object(entry) }
    return next
}
