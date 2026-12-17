import CrosstuneVocabulary
import Foundation

/// A tune's key with its first mode, as a row shows it and as a screen reader should hear it.
public struct KeyModeText: Hashable, Sendable {
    /// The key as stored, trimmed.
    public let key: String
    /// What follows the key on a row: `m`, ` dor`, ` mix`, ` modal`, or nothing for major.
    public let suffix: String
    /// The full name, "E dorian". A mode this build cannot name, or `other`, leaves the key alone.
    public let spoken: String

    /// Nil for a tune with no key, which shows no mode either.
    public init?(key: String?, modes: [String]) {
        guard let key = key?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return nil }
        self.key = key
        guard let mode = modes.first, Self.isNamed(mode), let suffix = Vocabulary.modeAbbreviations[mode] else {
            suffix = ""
            spoken = key
            return
        }
        self.suffix = suffix
        spoken = "\(key) \(mode)"
    }

    /// A key as a screen reader should say it, "B flat" or "F sharp", since it reads "Bb" as two
    /// letters. Any other text comes back as it is.
    public static func spokenKey(_ key: String) -> String {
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

    /// The key and its abbreviated mode together: `Dm`, `E dor`, `G`.
    public var shown: String { key + suffix }
}
