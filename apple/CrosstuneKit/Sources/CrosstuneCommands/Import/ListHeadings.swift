import CrosstuneVocabulary

/// A line of a list that gives values to the tunes under it.
struct ListHeading {
    enum Value: Equatable {
        case status(String)
        case key(WrittenKey)
    }

    /// The number of `#`, or nil for a heading without one.
    let level: Int?
    /// What the heading names, or nil when it names neither a status nor a key.
    let value: Value?

    /// Reads a line's text, or gives nil when it is not a heading.
    init?(_ line: ScalarText) {
        let isMarkdown = line.first == "#"
        let isMarked = isMarkdown || line.last == ":"
        var text = line
        if isMarkdown {
            text = text.drop { $0 == "#" }.trimmedSpaces()
            let withoutClosing = text.trimmedEnd { $0 == "#" }
            if withoutClosing.endIndex < text.endIndex, withoutClosing.last.map(isECMAScriptSpace) == true {
                text = withoutClosing.trimmedSpaces()
            }
        }
        if text.last == ":" { text = text.dropLast().trimmedSpaces() }

        level = isMarkdown ? line.prefix { $0 == "#" }.count : nil
        if let status = WrittenStatus.status(text, isMarked: isMarked) {
            value = .status(status)
        } else if let key = Self.key(text, isMarked: isMarked) {
            value = .key(key)
        } else {
            value = nil
        }
        if !isMarked, value == nil { return nil }
    }

    /// The key of a phrase such as `Key of G`, `Key: G`, `Tunes in G`, or `G tunes`.
    private static func key(_ text: ScalarText, isMarked: Bool) -> WrittenKey? {
        if isMarked, let key = WrittenKey(text, letterCase: .any) { return key }
        if let afterIn = afterWords(["tunes", "in"], in: text) { return WrittenKey(afterIn, letterCase: .any) }
        if let afterOf = afterWords(["key", "of"], in: text) { return WrittenKey(afterOf, letterCase: .any) }
        if let afterKey = afterWords(["key"], in: text) {
            let written = afterKey.first == ":" ? afterKey.dropFirst().trimmedSpaces() : afterKey
            return WrittenKey(written, letterCase: .any)
        }
        if text.hasWord("key:", at: text.startIndex) {
            return WrittenKey(text.dropFirst(4).trimmedSpaces(), letterCase: .any)
        }
        if let space = text.lastIndex(where: isECMAScriptSpace), text[(space + 1)...].normalizedPhrase() == "tunes" {
            return WrittenKey(text[..<space].trimmedSpaces(), letterCase: .any)
        }
        return nil
    }

    /// The text after these words and the whitespace that follows each of them.
    private static func afterWords(_ words: [String], in text: ScalarText) -> ScalarText? {
        var rest = text
        for word in words {
            guard rest.hasWord(word, at: rest.startIndex) else { return nil }
            let afterWord = rest.dropFirst(word.count)
            guard afterWord.first.map(isECMAScriptSpace) == true else { return nil }
            rest = afterWord.trimmedSpaces()
        }
        return rest
    }
}

/// The headings above a line that still count for it, the outer ones first.
struct HeadingsInForce {
    private var headings: [ListHeading] = []

    var status: String? {
        for heading in headings.reversed() {
            if case .status(let status) = heading.value { return status }
        }
        return nil
    }

    var key: WrittenKey? {
        for heading in headings.reversed() {
            if case .key(let key) = heading.value { return key }
        }
        return nil
    }

    mutating func add(_ heading: ListHeading) {
        if let level = heading.level {
            headings.removeAll { $0.level.map { $0 >= level } ?? true }
        } else if let value = heading.value {
            // The kind that came first is the outer one, so a new one of it ends all that is inside
            if let same = headings.firstIndex(where: { $0.value?.isSameKind(as: value) == true }) {
                headings.removeSubrange(same...)
            }
        } else {
            headings.removeAll()
        }
        if heading.value != nil { headings.append(heading) }
    }
}

extension ListHeading.Value {
    fileprivate func isSameKind(as other: Self) -> Bool {
        switch (self, other) {
        case (.status, .status), (.key, .key): true
        default: false
        }
    }
}
