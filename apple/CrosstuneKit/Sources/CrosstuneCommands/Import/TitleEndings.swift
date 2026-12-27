import CrosstuneVocabulary

/// A key, a tuning, or both, at the end of a title.
struct TitleEnding {
    let start: Int
    let key: WrittenKey?
    let tuning: WrittenTuning?
}

/// A title with the key and the tuning at its end taken off, such as `Lost Girl (A minor)`.
struct TitleAndEndings {
    let title: ScalarText
    let key: WrittenKey?
    let tuning: WrittenTuning?

    /// Words that make the key or tuning after them a part of the title, as in `Waltz in A`.
    private static let wordsBeforeTitleEnd: Set<String> = [
        "an", "the", "my", "i", "and", "or", "&", "+", "as", "at", "en", "for", "from", "in", "of", "to", "with",
        "chord", "class", "exhibit", "grade", "key", "letter", "model", "no", "no.", "number", "part", "plan",
        "section", "side", "string", "type", "version", "vitamin", "mr", "mr.", "mrs", "mrs.", "ms", "ms.",
        "cross", "double", "drop", "open", "standard",
    ]
    /// Tuning names that are also words in titles, so they stay in front of the letters.
    private static let namesKeptInTitles: Set<String> = ["calico", "dead man", "sawmill", "irish"]

    init(_ written: ScalarText) {
        let brackets = BracketPairs(written)
        var left = written
        var key: WrittenKey?
        var tuning: WrittenTuning?

        while let ending = Self.lastEnding(of: left, brackets: brackets) {
            if ending.key != nil, key != nil { break }
            if ending.tuning != nil, tuning != nil { break }
            var rest = left[..<ending.start].trimmedEnd(where: \.isSpaceOrSeparator)
            guard rest.hasLetterOrNumber else { break }
            if ending.key == nil, let letters = ending.tuning, letters.isLettersOnly {
                rest = Self.withoutTuningName(rest, of: letters.letters)
            }
            key = key ?? ending.key
            tuning = tuning ?? ending.tuning
            left = rest
        }

        let isClear =
            Self.lastEnding(of: left, brackets: brackets) == nil
            && WrittenKey(left, letterCase: .exact) == nil && WrittenTuning.letters(left) == nil
        self.title = isClear ? left : written
        self.key = isClear ? key : nil
        self.tuning = isClear ? tuning : nil
    }

    private static func lastEnding(of title: ScalarText, brackets: BracketPairs) -> TitleEnding? {
        guard let last = title.last else { return nil }
        if last == ")" || last == "]" {
            guard let opening = brackets.partner(of: title.endIndex - 1) else { return nil }
            return endingInBrackets(title, opening: opening, closing: title.endIndex - 1)
        }

        // A key has up to three words, as in `B flat minor`
        var start = title.endIndex
        for _ in 0..<3 {
            guard let space = title[..<start].trimmedEnd(where: isECMAScriptSpace).lastIndex(where: isECMAScriptSpace)
            else { return nil }
            start = space + 1
            let text = title[start...]
            let key = WrittenKey(text, letterCase: .exact)
            let tuning = WrittenTuning.letters(text).map { WrittenTuning(letters: $0, isLettersOnly: true) }
            if key == nil, tuning == nil { continue }
            let wordBefore = lastWord(of: title[..<start])
            if wordsBeforeTitleEnd.contains(wordBefore) || (key != nil && wordBefore == "a") { return nil }
            return TitleEnding(start: start, key: key, tuning: tuning)
        }
        return nil
    }

    private static func lastWord(of text: ScalarText) -> String {
        let text = text.trimmedEnd(where: isECMAScriptSpace)
        let start = text.lastIndex(where: isECMAScriptSpace).map { $0 + 1 } ?? text.startIndex
        // Compared only with short words, so the start of a long one is enough
        return text[start...].prefix(16).normalizedPhrase()
    }

    private static func withoutTuningName(_ title: ScalarText, of letters: String) -> ScalarText {
        for name in WrittenTuning.names[letters] ?? [] where !namesKeptInTitles.contains(name) {
            var start = title.endIndex
            var isWholeWord = true
            for _ in name.split(separator: " ") {
                let before = title[..<start].trimmedEnd(where: isECMAScriptSpace)
                guard let space = before.lastIndex(where: isECMAScriptSpace) else {
                    isWholeWord = false
                    break
                }
                start = space + 1
            }
            guard isWholeWord, title[start...].normalizedPhrase() == name else { continue }
            let rest = title[..<start].trimmedEnd(where: \.isSpaceOrSeparator)
            if rest.hasLetterOrNumber { return rest }
        }
        return title
    }

    /// The ending in the brackets at these two places.
    static func endingInBrackets(_ text: ScalarText, opening: Int, closing: Int) -> TitleEnding? {
        keyAndTuning(inBrackets: text[(opening + 1)..<closing]).map {
            TitleEnding(start: opening, key: $0.key, tuning: $0.tuning)
        }
    }

    /// The key, the tuning, or one of each that brackets hold, or nil when they hold anything else.
    static func keyAndTuning(inBrackets text: ScalarText) -> (key: WrittenKey?, tuning: WrittenTuning?)? {
        let inside = text.trimmedSpaces()
        if let key = WrittenKey(inside, letterCase: .exact) { return (key, nil) }
        if let tuning = WrittenTuning(inBrackets: inside) { return (nil, tuning) }

        // One of each has at most three words for the key and three for the tuning
        let words = inside.split(maxSplits: 6) { isECMAScriptSpace($0) || [",", ";", "/"].contains($0) }
        guard (2...6).contains(words.count) else { return nil }
        for (before, after) in zip(words, words.dropFirst()) {
            let first = inside[..<before.endIndex]
            let second = inside[after.startIndex...]
            if let key = WrittenKey(first, letterCase: .exact), let tuning = WrittenTuning(inBrackets: second) {
                return (key, tuning)
            }
            if let tuning = WrittenTuning(inBrackets: first), let key = WrittenKey(second, letterCase: .exact) {
                return (key, tuning)
            }
        }
        return nil
    }
}

/// The endings at the start of a text, with only whitespace and separators between them.
struct LeadingEndings {
    /// Whether the text holds endings and nothing else.
    let isWholeText: Bool
    /// Where the last ending that surely belongs to the title before it ends: one in brackets, or
    /// one with a separator after it that has whitespace or a link after it.
    let endOfTitleBefore: Int?

    /// `isBeforeLink` says that a link comes directly after the text.
    init(_ text: ScalarText, isBeforeLink: Bool) {
        let brackets = BracketPairs(text)
        var endOfTitleBefore: Int?
        var foundEnding = false
        var index = text[...].firstIndex { !$0.isSpaceOrSeparator } ?? text.endIndex
        while index < text.endIndex {
            let isInBrackets: Bool
            if let closing = brackets.partner(of: index), closing > index,
                TitleAndEndings.endingInBrackets(text, opening: index, closing: closing) != nil
            {
                index = closing + 1
                isInBrackets = true
            } else if let end = Self.bareEndingEnd(in: text[index...]) {
                index = end
                isInBrackets = false
            } else {
                break
            }
            foundEnding = true

            let next = text[index...].firstIndex { !$0.isSpaceOrSeparator } ?? text.endIndex
            let hasSeparatorAfter = (index..<next).contains { separator in
                text[separator].isSeparator
                    && (separator + 1 == text.endIndex ? isBeforeLink : isECMAScriptSpace(text[separator + 1]))
            }
            if isInBrackets || hasSeparatorAfter { endOfTitleBefore = index }
            if next == index { break }
            index = next
        }
        self.isWholeText = foundEnding && index == text.endIndex
        self.endOfTitleBefore = endOfTitleBefore
    }

    /// Where the longest key or tuning in letters at the start of the text ends, when a whole word
    /// ends there.
    private static func bareEndingEnd(in text: ScalarText) -> Int? {
        func isWordEnd(_ index: Int) -> Bool { index == text.endIndex || text[index].isSpaceOrSeparator }
        let keyEnd = WrittenKey.prefixes(of: text, letterCase: .exact).map(\.end).filter(isWordEnd).max()
        if let keyEnd { return keyEnd }
        let word = text.prefix { !$0.isSpaceOrSeparator }
        return WrittenTuning.letters(word) == nil ? nil : word.endIndex
    }
}
