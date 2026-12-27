import CrosstuneVocabulary

/// The suggested tuning of the instrument that the text gives by its letters, its name, or both,
/// such as `Cross A (AEAE)` for `ae-ae` on a violin.
func suggestedTuning(_ text: String, for instrument: String) -> String? {
    let words = wordsWithoutBrackets(text)
    return suggestionsByInstrument[instrument]?.first { suggestion in
        if words.isEmpty { return false }
        if tuningLetters(words) == suggestion.letters { return true }
        let nameCount = suggestion.name.count
        guard nameCount > 0, words.prefix(nameCount).map({ $0.normalizedPhrase() }) == suggestion.name else {
            return false
        }
        return words.count == nameCount || tuningLetters(words.dropFirst(nameCount)) == suggestion.letters
    }?.text
}

/// Whether two texts give the same tuning of the instrument, or the same letters.
func isSameTuning(_ one: String, _ other: String, for instrument: String) -> Bool {
    if let suggested = suggestedTuning(one, for: instrument), suggested == suggestedTuning(other, for: instrument) {
        return true
    }
    guard let letters = tuningLetters(wordsWithoutBrackets(one)[...]) else { return false }
    return letters == tuningLetters(wordsWithoutBrackets(other)[...])
}

private struct Suggestion {
    let text: String
    /// The words of the name in small letters, or empty when the tuning has only letters.
    let name: [String]
    let letters: [Unicode.Scalar]?
}

private let suggestionsByInstrument: [String: [Suggestion]] = Vocabulary.tuningSuggestions.mapValues { suggestions in
    suggestions.map { text in
        let words = wordsWithoutBrackets(text)
        return Suggestion(
            text: text, name: words.dropLast().map { $0.normalizedPhrase() }, letters: tuningLetters(words.suffix(1)))
    }
}

private func wordsWithoutBrackets(_ text: String) -> [ScalarText] {
    Array(text.unicodeScalars).split { isECMAScriptSpace($0) || ["(", ")", "[", "]"].contains($0) }
}

/// The letters of a tuning in the form that two are compared in, or nil when there are none. Case
/// counts for three strings only.
private func tuningLetters(_ words: some Collection<ScalarText>) -> [Unicode.Scalar]? {
    let written = words.joined()
    // A hyphen counts for nothing only between letters
    guard let first = words.first?.first, let last = Array(written).last, first != "-", last != "-" else { return nil }
    let letters = written.filter { $0 != "-" }.map { $0 == "\u{266F}" ? "#" : $0 }
    let strings = letters.count { $0 != "#" }
    return strings == 3 ? letters : letters.map(\.asciiLowercased)
}
