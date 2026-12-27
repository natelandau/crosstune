import CrosstuneVocabulary

/// A key as a person writes it, such as `Em` or `B-flat mixolydian`.
struct WrittenKey: Hashable {
    let key: String
    /// The mode, or empty when the text gives none.
    let modes: [String]
}

/// Whether the letter case of a key counts. In a title it does, so the word `am` is not A minor.
enum KeyCase {
    case exact
    case any
}

extension WrittenKey {
    /// The words for each mode. `m` is not here: it counts only directly after the key.
    static let modeWords: [String: String] = [
        "major": "major", "maj": "major",
        "minor": "minor", "min": "minor",
        "mixolydian": "mixolydian", "mixo": "mixolydian", "mix": "mixolydian",
        "dorian": "dorian", "dor": "dorian",
        "modal": "modal",
    ]
    private static let modeSuffixes = ["m": "minor", "min": "minor", "maj": "major"]
    private static let accidentalWords = ["sharp": "#", "flat": "b"]
    private static let keys = Set(Vocabulary.allKeys)

    /// The key that the whole text gives.
    init?(_ text: ScalarText, letterCase: KeyCase) {
        guard let match = Self.prefixes(of: text, letterCase: letterCase).first(where: { $0.end == text.endIndex })
        else { return nil }
        self = match.key
    }

    /// Every key that the text can start with, each with the index where it ends. `A minor tune`
    /// starts with `A`, `A min`, and `A minor`: the caller knows which end it can use.
    static func prefixes(of text: ScalarText, letterCase: KeyCase) -> [(key: WrittenKey, end: Int)] {
        guard let first = text.first else { return [] }
        let letter = letterCase == .any ? first.asciiUppercased : first
        guard ("A"..."G").contains(letter) else { return [] }
        let afterLetter = text.startIndex + 1

        var matches: [(key: WrittenKey, end: Int)] = []
        func addKeys(accidental: String, end: Int, takesSuffix: Bool) {
            let key = String(letter) + accidental
            guard keys.contains(key) else { return }
            matches.append((WrittenKey(key: key, modes: []), end))
            if takesSuffix {
                for (suffix, mode) in modeSuffixes {
                    let isWritten =
                        letterCase == .any
                        ? text.hasWord(suffix, at: end) : text[end...].starts(with: suffix.unicodeScalars)
                    if isWritten { matches.append((WrittenKey(key: key, modes: [mode]), end + suffix.count)) }
                }
            }
            guard let wordStart = wordStart(in: text, after: end) else { return }
            for (word, mode) in modeWords where text.hasWord(word, at: wordStart) {
                matches.append((WrittenKey(key: key, modes: [mode]), wordStart + word.count))
            }
        }

        addKeys(accidental: "", end: afterLetter, takesSuffix: true)
        if afterLetter < text.endIndex, let sign = accidental(text[afterLetter], letterCase: letterCase) {
            addKeys(accidental: sign, end: afterLetter + 1, takesSuffix: true)
        }
        if let wordStart = wordStart(in: text, after: afterLetter) {
            for (word, sign) in accidentalWords where text.hasWord(word, at: wordStart) {
                addKeys(accidental: sign, end: wordStart + word.count, takesSuffix: false)
            }
        }
        return matches
    }

    private static func accidental(_ scalar: Unicode.Scalar, letterCase: KeyCase) -> String? {
        switch scalar {
        case "#", "\u{266F}": "#"
        case "b", "\u{266D}": "b"
        case "B" where letterCase == .any: "b"
        default: nil
        }
    }

    /// Where a word starts after whitespace or one hyphen, or nil when neither is at `index`.
    private static func wordStart(in text: ScalarText, after index: Int) -> Int? {
        guard index < text.endIndex else { return nil }
        if text[index] == "-" { return index + 1 }
        let start = text.skippingSpaces(from: index)
        return start > index ? start : nil
    }
}

extension Unicode.Scalar {
    fileprivate var asciiUppercased: Unicode.Scalar {
        ("a"..."z").contains(self) ? Unicode.Scalar(UInt8(value - 32)) : self
    }
}

/// A tuning as a person writes it, held as the letters of a tuning that the app suggests.
struct WrittenTuning: Equatable {
    let letters: String
    /// Whether the text is the letters and nothing more.
    let isLettersOnly: Bool
}

extension WrittenTuning {
    /// The names of each suggested tuning, in small letters, by its letters.
    static let names: [String: Set<String>] = {
        var names: [String: Set<String>] = [:]
        for suggestion in Vocabulary.tuningSuggestions.values.joined() {
            guard let bracket = suggestion.firstIndex(of: "(") else {
                names[suggestion] = names[suggestion] ?? []
                continue
            }
            let letters = String(suggestion[suggestion.index(after: bracket)...].dropLast())
            names[letters, default: []].insert(suggestion[..<bracket].unicodeScalars.normalizedPhrase())
        }
        return names
    }()

    /// The names that give their letters with nothing else: those of one tuning only. `irish` has
    /// one, but it is more often the kind of tune.
    private static let lettersByName: [String: String] = {
        var letters: [String: [String]] = [:]
        for (tuning, tuningNames) in names {
            for name in tuningNames where name != "irish" { letters[name, default: []].append(tuning) }
        }
        return letters.compactMapValues { $0.count == 1 ? $0.first : nil }
    }()

    /// The suggested letters by how a person can write them. A tuning of three strings keeps its
    /// case, so `Dad` is a word.
    private static let lettersByLowercase: [String: String] = {
        let long = names.keys.filter { !isThreeStrings($0) }
        // Two tunings that differ only in case must not stop an import, so one of them wins
        return Dictionary(long.map { ($0.unicodeScalars.normalizedPhrase(), $0) }, uniquingKeysWith: min)
    }()

    private static func isThreeStrings(_ letters: String) -> Bool {
        letters.count { $0 != "#" } == 3
    }

    /// The suggested tuning whose letters are the whole text.
    static func letters(_ text: ScalarText) -> String? {
        // Longer than every tuning, so a long word costs nothing more
        guard text.count <= 12 else { return nil }
        let written = String(scalars: text.lazy.map { $0 == "\u{266F}" ? "#" : $0 })
        if names[written] != nil { return written }
        return lettersByLowercase[written.unicodeScalars.normalizedPhrase()]
    }

    /// The tuning that the whole text gives as brackets in a title can hold it: the letters, a name
    /// of one tuning only, or a name and then its letters.
    init?(inBrackets text: ScalarText) {
        if let letters = Self.letters(text) {
            self.init(letters: letters, isLettersOnly: true)
        } else if let letters = Self.lettersByName[text.normalizedPhrase()] {
            self.init(letters: letters, isLettersOnly: false)
        } else if let letters = Self.lettersAfterName(text) {
            self.init(letters: letters, isLettersOnly: false)
        } else {
            return nil
        }
    }

    private static func lettersAfterName(_ text: ScalarText) -> String? {
        let lettersStart: Int?
        var letters: ScalarText
        if let last = text.last, last == ")" || last == "]" {
            lettersStart = text.lastIndex(of: last == ")" ? "(" : "[")
            letters = lettersStart.map { text[($0 + 1)...].dropLast().trimmedSpaces() } ?? []
        } else {
            lettersStart = text.lastIndex(where: isECMAScriptSpace).map { $0 + 1 }
            letters = lettersStart.map { text[$0...] } ?? []
        }
        guard let lettersStart, let tuning = Self.letters(letters),
            names[tuning]?.contains(text[..<lettersStart].normalizedPhrase()) == true
        else { return nil }
        return tuning
    }
}

/// The status that a heading or a cell names.
enum WrittenStatus {
    private static let phrases: [String: [String]] = [
        "known": ["known", "known tunes", "learned", "learned tunes", "tunes i know", "tunes i've learned"],
        "learning": [
            "learning", "currently learning", "working on", "currently working on", "tunes i'm learning",
            "tunes i am learning", "tunes i'm working on", "tunes i am working on",
        ],
        "want_to_learn": [
            "unknown", "want to learn", "want_to_learn", "to learn", "tunes to learn", "i want to learn",
            "tunes i want to learn",
        ],
    ]
    private static let statuses: [String: String] = byPhrase(phrases)
    /// Phrases that can also be a title, so they need something beside them that shows a status.
    private static let ambiguousStatuses: [String: String] = byPhrase([
        "known": ["know", "i know"], "learning": ["in progress"],
    ])

    private static func byPhrase(_ phrases: [String: [String]]) -> [String: String] {
        Dictionary(
            uniqueKeysWithValues: phrases.flatMap { status, phrases in phrases.map { ($0, status) } })
    }

    /// The status that the whole text names. `isMarked` says that something beside the text, such
    /// as `#`, `:`, or its column, shows that it is not a title.
    static func status(_ text: ScalarText, isMarked: Bool) -> String? {
        let phrase = Array(text.lazy.map { $0 == "\u{2019}" ? "'" : $0 }).normalizedPhrase()
        return statuses[phrase] ?? (isMarked ? ambiguousStatuses[phrase] : nil)
    }
}
