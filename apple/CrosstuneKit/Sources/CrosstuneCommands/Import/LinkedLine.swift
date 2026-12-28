import CrosstuneVocabulary

/// A line with each Markdown link replaced by its text, and each address by one element.
struct LinkedLine {
    private(set) var elements: [LineElement] = []
    private(set) var addresses: [LineAddress] = []

    private let line: [Unicode.Scalar]

    init(_ line: ScalarText) {
        self.line = Array(line)
        var index = 0
        for link in markdownLinks(in: self.line) {
            let hasImageSign = link.text.lowerBound - 2 >= index && self.line[link.text.lowerBound - 2] == "!"
            let start = link.text.lowerBound - (hasImageSign ? 2 : 1)
            appendText(index..<start, markdownLink: nil)
            append(link)
            index = link.end
        }
        appendText(index..<self.line.count, markdownLink: nil)
    }

    private mutating func append(_ link: MarkdownLink) {
        let address = addresses.count
        let firstElement = elements.count
        addresses.append(LineAddress(url: line[link.address], place: link.text.lowerBound - 1))
        appendText(link.text, markdownLink: address)

        if isLinkTextWithNoTitle(elements[firstElement...].map { $0.character ?? " " }[...]) {
            elements.removeSubrange(firstElement...)
            elements.append(LineElement(content: .address(address), markdownLink: nil))
            addresses[address].isLabelLink = true
        }
    }

    private mutating func appendText(_ range: Range<Int>, markdownLink: Int?) {
        var index = range.lowerBound
        while index < range.upperBound {
            let canStartAddress = index == 0 || !line[index - 1].isWordCharacter
            if canStartAddress, let end = bareAddressEnd(in: line[index..<range.upperBound]) {
                elements.append(LineElement(content: .address(addresses.count), markdownLink: markdownLink))
                addresses.append(LineAddress(url: line[index..<end], place: index))
                index = end
            } else {
                elements.append(LineElement(content: .character(line[index]), markdownLink: markdownLink))
                index += 1
            }
        }
    }
}

/// Whether a link with this text has no title: the text is empty, only a marker, or only words
/// for a kind of link.
func isLinkTextWithNoTitle(_ text: ScalarText) -> Bool {
    let phrase = text.trimmed { !$0.isLetterOrNumber }
    if phrase.isEmpty { return true }
    let trimmed = text.trimmedSpaces()
    if listMarkerEnd(in: trimmed) == trimmed.endIndex { return true }

    var words = phrase.split(whereSeparator: isECMAScriptSpace)[...]
    while let word = words.first {
        if let second = words.dropFirst().first,
            linkLabels.contains(phrase[word.startIndex..<second.endIndex].normalizedPhrase())
        {
            words = words.dropFirst(2)
        } else if linkLabels.contains(word.normalizedPhrase()) {
            words = words.dropFirst()
        } else {
            return false
        }
    }
    return true
}

private let linkLabels: Set<TextKey> = [
    "apple music", "bandcamp", "internet archive", "slippery-hill", "slippery hill", "soundcloud", "spotify", "tidal",
    "youtube", "youtube music",
    "abc", "audio", "here", "link", "links", "listen", "mp3", "notation", "pdf", "recording", "recordings",
    "sheet music", "source", "tab", "tabs", "video", "videos",
]

private struct MarkdownLink {
    let text: Range<Int>
    let address: Range<Int>
    /// The index after the last `)`.
    let end: Int
}

private func markdownLinks(in line: [Unicode.Scalar]) -> [MarkdownLink] {
    var links: [MarkdownLink] = []
    var openBrackets: [Int] = []
    // Both are read many times, and finding them again for each link makes a long line slow
    let roundBrackets = BracketPairs(line[...])
    let spaces = line.indices.filter { isECMAScriptSpace(line[$0]) }
    var nextSpace = 0

    var index = 0
    while index < line.count {
        if line[index] == "[" {
            openBrackets.append(index)
        } else if line[index] == "]", let opening = openBrackets.popLast(), index + 1 < line.count,
            line[index + 1] == "(", opening > links.last?.text.lowerBound ?? -1
        {
            let start = line.skippingSpaces(from: index + 2)
            while nextSpace < spaces.count, spaces[nextSpace] < start { nextSpace += 1 }
            let space = nextSpace < spaces.count ? spaces[nextSpace] : line.count
            let addressEnd = min(space, roundBrackets.partner(of: index + 1) ?? line.count)
            if let afterScheme = addressSchemeEnd(in: line[start...]), afterScheme < addressEnd,
                let end = markdownLinkEnd(in: line, afterAddress: addressEnd)
            {
                links.append(MarkdownLink(text: (opening + 1)..<index, address: start..<addressEnd, end: end))
                index = end
                continue
            }
        }
        index += 1
    }
    return links
}

/// The end of the link, past an optional link title in quotes, or nil when no `)` ends it.
private func markdownLinkEnd(in line: [Unicode.Scalar], afterAddress addressEnd: Int) -> Int? {
    var index = line.skippingSpaces(from: addressEnd)
    if index < line.count, line[index] == "\"" || line[index] == "'" {
        guard let quote = line[(index + 1)...].firstIndex(of: line[index]) else { return nil }
        index = line.skippingSpaces(from: quote + 1)
    }
    return index < line.count && line[index] == ")" ? index + 1 : nil
}

/// The index after `http://` or `https://` at the start of the text.
private func addressSchemeEnd(in text: ScalarText) -> Int? {
    for scheme in ["http://", "https://"] where text.hasWord(scheme, at: text.startIndex) {
        return text.startIndex + scheme.count
    }
    return nil
}

/// Where an address at the start of the text ends, without the punctuation of the sentence
/// around it.
private func bareAddressEnd(in text: ScalarText) -> Int? {
    guard let afterScheme = addressSchemeEnd(in: text) else { return nil }
    let longest = text.prefix { !isECMAScriptSpace($0) && !["<", ">", "\"", "|"].contains($0) }
    let brackets = BracketPairs(longest)
    let end =
        longest.indices.last { index in
            switch longest[index] {
            case ".", ",", ";", ":", "!", "?", "'", "*", "~", "`": false
            case ")", "]": brackets.partner(of: index) != nil
            default: true
            }
        }.map { $0 + 1 } ?? longest.startIndex
    return end > afterScheme ? end : nil
}
