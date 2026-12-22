import CrosstuneStore

/// The key and tunings a recording's or a link's row shows.
public struct MediaKeyTunings: Hashable, Sendable {
    public let key: KeyModeText?
    /// The tunings of the instruments the musician plays, standard ones included.
    public let parts: [TuningText.RowPart]
    /// What a screen reader says: the key in words, then each tuning.
    public let spoken: [String]

    /// Nil when there is neither a key nor a tuning to show.
    public init?(key: String?, mode: String?, tunings: JSONObject, instruments: Set<String>) {
        let keyText = KeyModeText(key: key, mode: mode)
        let parts = TuningText.rowParts(tunings, instruments: instruments, withStandard: true)
        guard keyText != nil || !parts.isEmpty else { return nil }
        self.key = keyText
        self.parts = parts
        spoken = (keyText.map { ["\(TuneRowText.keyPrefix) \($0.spoken)"] } ?? []) + parts.map(\.shown)
    }

    /// The tunings as the words a row wraps between. An instrument's name is one word, and the dot
    /// between two tunings stays with the word before it, so no line starts with one.
    var words: [String] {
        parts.enumerated().flatMap { index, part in
            let name = part.instrument.map { [$0.replacing(" ", with: "\u{00A0}") + ":"] } ?? []
            var words = name + part.text.split(separator: " ").map(String.init)
            if index < parts.count - 1, let last = words.popLast() { words.append(last + Self.trailingDot) }
            return words
        }
    }

    /// The parts of a row's meta, or the playing time in place of them all. None for a row with no
    /// meta, and none for an empty one until it plays.
    static func metaParts(_ meta: [String]?, time: String?) -> [String] {
        guard let meta else { return [] }
        return time.map { [$0] } ?? meta
    }

    /// A middle dot that wraps with the text before it.
    static let trailingDot = "\u{00A0}·"
}
