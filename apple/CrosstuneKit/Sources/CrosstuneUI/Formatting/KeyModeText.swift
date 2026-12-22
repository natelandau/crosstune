import CrosstuneVocabulary
import Foundation

/// A tune's key with its first mode, as a row shows it and as a screen reader should hear it.
public struct KeyModeText: Hashable, Sendable {
    /// The key as stored, trimmed.
    public let key: String
    /// What follows the key on a row: `m`, ` dor`, ` mix`, ` modal`, or nothing for major.
    public let suffix: String
    /// The full name as a row writes it, "Bb dorian". A mode this build cannot name, or `other`,
    /// leaves the key alone.
    public let name: String
    /// The full name as a screen reader should say it, "B flat dorian", since it reads "Bb" as two
    /// letters.
    public let spoken: String

    /// Nil for a tune with no key, which shows no mode either.
    public init?(key: String?, modes: [String]) {
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return nil }
        self.key = key
        let spokenKey = Self.spokenKey(key)
        guard let mode = modes.first, Self.isNamed(mode), let suffix = Vocabulary.modeAbbreviations[mode] else {
            suffix = ""
            name = key
            spoken = spokenKey
            return
        }
        self.suffix = suffix
        name = "\(key) \(mode)"
        spoken = "\(spokenKey) \(mode)"
    }

    /// The key of a value that holds at most one mode, such as a recording.
    public init?(key: String?, mode: String?) {
        self.init(key: key, modes: mode.map { [$0] } ?? [])
    }

    /// A key with its flat or sharp in words, "B flat" or "F sharp". Any other text comes back as
    /// it is.
    static func spokenKey(_ key: String) -> String {
        guard key.count == 2, let letter = key.first, ("A"..."G").contains(letter) else { return key }
        switch key.last {
        case "b": return "\(letter) flat"
        case "#": return "\(letter) sharp"
        default: return key
        }
    }

    /// Whether a mode is worth showing: one this build can name, and not `other`, which says nothing.
    public static func isNamed(_ mode: String) -> Bool {
        mode != "other" && Vocabulary.modeAbbreviations[mode] != nil
    }

    /// What a Key row reads: its text, and how a screen reader says it, nil where the text reads
    /// as it is.
    public struct Row: Hashable, Sendable {
        public let text: String
        public let spoken: String?
        /// The key, which the row shows as its pill in place of `text`. Nil where there is no key.
        public let pill: KeyModeText?
    }

    /// A Key row's words: the key and its first mode, or a first mode stored with no key, so it
    /// never goes out of sight. Nil when neither shows.
    public static func row(key: String?, modes: [String]) -> Row? {
        if let keyMode = KeyModeText(key: key, modes: modes) {
            return Row(text: keyMode.name, spoken: keyMode.spoken, pill: keyMode)
        }
        guard let mode = modes.first, isNamed(mode) else { return nil }
        return Row(text: mode, spoken: nil, pill: nil)
    }

    /// The Key row of a value that holds at most one mode, such as a recording.
    public static func row(key: String?, mode: String?) -> Row? {
        row(key: key, modes: mode.map { [$0] } ?? [])
    }

    /// The key and its abbreviated mode together: `Dm`, `E dor`, `G`.
    public var shown: String { key + suffix }
}
