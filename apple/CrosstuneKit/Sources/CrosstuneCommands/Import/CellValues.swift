import CrosstuneVocabulary

/// The one to four modes that the whole text gives, one for each part of the tune, or nil when a
/// word is not a mode. Every mode can have the letter of its part before it, as in
/// `A: Mixolydian; B: Other`.
func writtenModes(_ text: ScalarText) -> [String]? {
    let words = text.split(omittingEmptySubsequences: false) { [",", ";", "/", "&"].contains($0) }
    guard words.count <= Vocabulary.Limits.Tune.modes else { return nil }
    let lettered = zip(["a", "b", "c", "d"], words).compactMap(modeOfPart)
    if lettered.count == words.count { return lettered }
    let modes = words.compactMap { WrittenKey.modeWords[$0.normalizedPhrase()] }
    return modes.count == words.count ? modes : nil
}

/// The mode after the letter of a part and a `:`.
private func modeOfPart(_ letter: String, _ text: ScalarText) -> String? {
    guard let colon = text.firstIndex(of: ":"), text[..<colon].normalizedPhrase() == letter else { return nil }
    let word = text[(colon + 1)...].normalizedPhrase()
    return word == "other" ? word : WrittenKey.modeWords[word]
}

/// The time signature that the whole text gives, or nil when the app has none like it.
func writtenTimeSignature(_ text: ScalarText) -> String? {
    let numbers = text.split(separator: "/", omittingEmptySubsequences: false).map {
        String(scalars: $0.trimmedSpaces())
    }
    let written = numbers.joined(separator: "/")
    return numbers.count == 2 && Vocabulary.timeSignatures.contains(written) ? written : nil
}
