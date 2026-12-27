import CrosstuneVocabulary

/// The tune title in a track title from a music service, without the notes on the recording at its
/// end, such as `(Live)` or `- Remastered 2015`. A note names a recording, never the tune.
public func cleanTrackTitle(_ title: String) -> String {
    let scalars = Array(title.unicodeScalars)
    let brackets = BracketPairs(scalars[...])
    let firstWord = scalars.firstIndex(where: \.isWordCharacter) ?? scalars.endIndex
    var left = scalars.trimmedSpaces()
    while let start = lastNoteStart(in: left, brackets: brackets), firstWord < start {
        left = left[..<start].trimmedSpaces()
    }
    return String(scalars: left)
}

private func lastNoteStart(in title: ScalarText, brackets: BracketPairs) -> Int? {
    if let last = title.last, last == ")" || last == "]", let opening = brackets.partner(of: title.endIndex - 1),
        isRecordingNote(title[(opening + 1)...].dropLast())
    {
        return opening
    }
    let dash = title.indices.last { index in
        ["-", "\u{2013}", "\u{2014}"].contains(title[index]) && index > title.startIndex
            && index + 1 < title.endIndex && isECMAScriptSpace(title[index - 1]) && isECMAScriptSpace(title[index + 1])
    }
    guard let dash, isRecordingNote(title[(dash + 1)...]) else { return nil }
    return dash
}

private func isRecordingNote(_ untrimmed: ScalarText) -> Bool {
    let text = untrimmed.trimmedSpaces()
    return isLiveNote(text) || isFeaturingNote(text) || namesRemaster(text)
}

private func isLiveNote(_ text: ScalarText) -> Bool {
    guard text.hasWord("live", at: text.startIndex) else { return false }
    let afterLive = text.dropFirst(4)
    if afterLive.isEmpty { return true }
    guard afterLive.first.map(isECMAScriptSpace) == true else { return false }
    let rest = afterLive.trimmedSpaces()
    let year = rest.prefix(4)
    if year.count == 4, year.allSatisfy(\.isASCIIDigit) { return isWordEnd(year.endIndex, in: rest) }
    return ["at", "from", "in", "on", "recording", "session", "version"].contains { word in
        rest.hasWord(word, at: rest.startIndex) && isWordEnd(rest.startIndex + word.count, in: rest)
    }
}

private func isFeaturingNote(_ text: ScalarText) -> Bool {
    guard let space = text.firstIndex(where: isECMAScriptSpace) else { return false }
    return ["feat", "feat.", "ft", "ft.", "featuring"].contains(text[..<space].normalizedPhrase())
}

private func namesRemaster(_ text: ScalarText) -> Bool {
    text.split { !$0.isWordCharacter }.contains { word in
        ["remaster", "remastered"].contains(word.normalizedPhrase())
    }
}

private func isWordEnd(_ index: Int, in text: ScalarText) -> Bool {
    index == text.endIndex || !text[index].isWordCharacter
}
