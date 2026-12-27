import CrosstuneVocabulary

/// The one to four modes that the whole text gives, one for each part of the tune, or nil when a
/// word is not a mode.
func writtenModes(_ text: ScalarText) -> [String]? {
    let words = text.split(omittingEmptySubsequences: false) { [",", ";", "/", "&"].contains($0) }
    guard words.count <= Vocabulary.Limits.Tune.modes else { return nil }
    let modes = words.compactMap { WrittenKey.modeWords[$0.normalizedPhrase()] }
    return modes.count == words.count ? modes : nil
}

/// The time signature that the whole text gives, or nil when the app has none like it.
func writtenTimeSignature(_ text: ScalarText) -> String? {
    let numbers = text.split(separator: "/", omittingEmptySubsequences: false).map {
        String(scalars: $0.trimmedSpaces())
    }
    let written = numbers.joined(separator: "/")
    return numbers.count == 2 && Vocabulary.timeSignatures.contains(written) ? written : nil
}
