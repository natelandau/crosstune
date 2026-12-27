import CrosstuneVocabulary

/// One place on a line: a character, or a whole address, which the rules count as one character
/// of its own kind.
struct LineElement {
    enum Content {
        case character(Unicode.Scalar)
        /// An index into the line's addresses.
        case address(Int)
    }

    let content: Content
    /// The Markdown link whose text holds this element, as an index into the line's addresses.
    var markdownLink: Int?

    var character: Unicode.Scalar? {
        if case .character(let scalar) = content { scalar } else { nil }
    }

    var address: Int? {
        if case .address(let index) = content { index } else { nil }
    }

    var isAddress: Bool { address != nil }
    var isSpace: Bool { character.map(isECMAScriptSpace) ?? false }
    var isWordCharacter: Bool { character?.isWordCharacter ?? false }
    var isSpaceOrSeparator: Bool { character?.isSpaceOrSeparator ?? false }
}

/// An address on a line.
struct LineAddress {
    let url: ScalarText
    /// Where the address is on the line. A Markdown link is at its `[`.
    let place: Int
    /// Whether the address came with a text that names the kind of link and no tune, such as
    /// `[video](...)`.
    var isLabelLink = false
}

/// A line of a list with its addresses set aside and its Markdown marks and markers removed.
struct ListLine {
    let elements: [LineElement]
    let addresses: [LineAddress]
    /// What the line says without its addresses.
    let text: [Unicode.Scalar]

    /// Reads a trimmed line. A cell of a table keeps its markers, unless it holds a title.
    init(_ line: ScalarText, removesMarkers: Bool = true) {
        let linked = LinkedLine(line)
        addresses = linked.addresses
        let unmarked = withoutMarks(linked.elements)
        elements = removesMarkers ? Self.withoutMarkers(unmarked) : unmarked
        text = withoutAddresses(elements[...]).compactMap(\.character)
    }

    private static func withoutMarkers(_ untrimmed: [LineElement]) -> [LineElement] {
        guard let first = untrimmed.firstIndex(where: { !$0.isSpace }),
            let last = untrimmed.lastIndex(where: { !$0.isSpace })
        else { return [] }
        let line = untrimmed[first...last]

        // An address is no part of a marker, so any character that starts none can stand for it
        let characters = line.map { $0.character ?? "\u{FFFC}" }
        var rest = characters[...]
        while let end = listMarkerEnd(in: rest), end == rest.endIndex || isECMAScriptSpace(rest[end]) {
            rest = rest[rest.skippingSpaces(from: end)...]
        }
        guard rest.startIndex > 0 else { return Array(line) }

        // A link whose text was only a marker keeps its address
        let removed = line.prefix(rest.startIndex)
        let kept = line.dropFirst(rest.startIndex)
        let keptLinks = Set(kept.compactMap(\.markdownLink))
        var addresses: [LineElement] = []
        for case let link? in removed.map(\.markdownLink) where !keptLinks.contains(link) {
            if addresses.last?.address != link {
                addresses.append(LineElement(content: .address(link), markdownLink: nil))
            }
        }
        return addresses + kept
    }
}

/// The elements with their addresses taken out. Beside each one, the separators that only led to
/// it go too, so `Lost Girl - https://example.com/1` gives `Lost Girl`.
func withoutAddresses(_ elements: ArraySlice<LineElement>) -> [LineElement] {
    var kept: [LineElement] = []
    var index = elements.startIndex

    func takeRunAfter() -> ArraySlice<LineElement> {
        let end = elements[index...].firstIndex { !$0.isSpaceOrSeparator } ?? elements.endIndex
        defer { index = end }
        return elements[index..<end]
    }
    func takeRunBefore() -> [LineElement] {
        let start = (kept.lastIndex { !$0.isSpaceOrSeparator } ?? -1) + 1
        // A slice would share the storage, and the removal would then copy the whole line
        let run = Array(kept[start...])
        kept.removeSubrange(start...)
        return run
    }

    while index < elements.endIndex {
        guard elements[index].isAddress else {
            kept.append(elements[index])
            index += 1
            continue
        }

        index += 1
        var before = takeRunBefore()
        var after = takeRunAfter()
        while index < elements.endIndex {
            if elements[index].isAddress {
                index += 1
                after = takeRunAfter()
            } else if isBracketPair(kept.last?.character, elements[index].character) {
                kept.removeLast()
                index += 1
                before = takeRunBefore()
                after = takeRunAfter()
            } else {
                break
            }
        }

        guard let left = kept.last, index < elements.endIndex else { continue }
        if let opening = left.character, ["(", "[", "<"].contains(opening) { continue }
        if let next = elements[index].character, [".", "!", "?", ")", "]", ">"].contains(next) { continue }
        if after.contains(where: { $0.character?.isSeparator == true }) {
            kept += after
        } else if before.contains(where: { $0.character?.isSeparator == true }) {
            kept += before
        } else {
            kept.append(LineElement(content: .character(" "), markdownLink: nil))
        }
    }
    return kept
}

private func isBracketPair(_ opening: Unicode.Scalar?, _ closing: Unicode.Scalar?) -> Bool {
    switch (opening, closing) {
    case ("(", ")"), ("[", "]"), ("<", ">"): true
    default: false
    }
}
