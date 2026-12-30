import CrosstuneVocabulary

/// A tuning that the app suggests, read into its name and its letters.
struct SuggestedTuning {
    /// The whole text, as a tune holds it.
    let text: String
    /// The name in small letters, or nil when the tuning has only letters.
    let name: String?
    let letters: String
    /// The letters as ``comparableTuningLetters(_:)`` gives them, kept because every row reads them.
    let comparableLetters: TextKey
    fileprivate let nameWords: [TextKey]?

    static let byInstrument: [String: [SuggestedTuning]] = Vocabulary.tuningSuggestions.mapValues { $0.map(Self.init) }

    static let comparableLetters = Set(byInstrument.values.joined().map(\.comparableLetters))

    /// The length of the longest one with its name.
    static let longest = byInstrument.values.joined().map(\.text.unicodeScalars.count).max() ?? 0

    private init(_ text: String) {
        self.text = text
        if let bracket = text.firstIndex(of: "(") {
            name = text[..<bracket].unicodeScalars.normalizedPhrase().text
            letters = String(text[text.index(after: bracket)...].dropLast())
        } else {
            name = nil
            letters = text
        }
        nameWords = name?.split(separator: " ").map { TextKey(String($0)) }
        comparableLetters = comparableTuningLetters(letters.unicodeScalars)
    }
}

/// The letters of a tuning with `#` for each sharp sign.
func withPlainSharps(_ letters: some Sequence<Unicode.Scalar>) -> String {
    String(scalars: letters.map { $0 == "\u{266F}" ? "#" : $0 })
}

/// The letters of a tuning in the form that two are compared in. The case counts for three strings,
/// so `Dad` is a word, and not for more.
func comparableTuningLetters(_ letters: some Sequence<Unicode.Scalar>) -> TextKey {
    let plain = withPlainSharps(letters)
    let strings = plain.unicodeScalars.count { $0 != "#" }
    return TextKey(strings == 3 ? plain : String(scalars: plain.unicodeScalars.map(\.asciiLowercased)))
}

/// The suggested tuning of the instrument that the text gives by its letters, its name, or both,
/// such as `Cross A (AEAE)` for `ae-ae` on a violin.
func suggestedTuning(_ text: String, for instrument: String) -> String? {
    let words = wordsWithoutBrackets(text)
    // Every row is compared with every suggestion, and a long text matches none
    guard words.joined().lazy.filter({ $0 != "-" }).prefix(SuggestedTuning.longest + 1).count <= SuggestedTuning.longest
    else { return nil }
    let letters = tuningLetters(words)
    return SuggestedTuning.byInstrument[instrument]?.first { suggestion in
        if letters == suggestion.comparableLetters { return true }
        guard let nameWords = suggestion.nameWords,
            words.prefix(nameWords.count).map({ $0.normalizedPhrase() }) == nameWords
        else { return false }
        let afterName = words.dropFirst(nameWords.count)
        return afterName.isEmpty || tuningLetters(afterName) == suggestion.comparableLetters
    }?.text
}

/// Whether the whole text is the letters of a tuning that the app suggests for any instrument.
func isTuningInLetters(_ text: ScalarText) -> Bool {
    tuningLetters(text.split(whereSeparator: isECMAScriptSpace)).map(SuggestedTuning.comparableLetters.contains)
        ?? false
}

/// Whether two texts give the same tuning of the instrument, or the same letters.
func isSameTuning(_ one: String, _ other: String, for instrument: String) -> Bool {
    if let suggested = suggestedTuning(one, for: instrument), suggested == suggestedTuning(other, for: instrument) {
        return true
    }
    guard let letters = tuningLetters(wordsWithoutBrackets(one)) else { return false }
    return letters == tuningLetters(wordsWithoutBrackets(other))
}

private func wordsWithoutBrackets(_ text: String) -> [ScalarText] {
    Array(text.unicodeScalars).split { isECMAScriptSpace($0) || ["(", ")", "[", "]"].contains($0) }
}

/// The letters that the words give together, or nil when there are none. Two texts with no letters
/// are not the same tuning.
private func tuningLetters(_ words: some Collection<ScalarText>) -> TextKey? {
    let letters = words.joined().filter { $0 != "-" }
    return letters.isEmpty ? nil : comparableTuningLetters(letters)
}
