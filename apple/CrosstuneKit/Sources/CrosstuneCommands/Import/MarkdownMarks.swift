import CrosstuneVocabulary

/// The line without its pairs of Markdown marks. A mark with no pair stays, as in `a_b_c`.
func withoutMarks(_ elements: [LineElement]) -> [LineElement] {
    let marks: [(character: Unicode.Scalar, length: Int)] = [
        ("*", 2), ("_", 2), ("~", 2), ("*", 1), ("_", 1), ("`", 1),
    ]
    var elements = elements
    for mark in marks where elements.contains(where: { $0.character == mark.character }) {
        var pairs = MarkPairs(elements, character: mark.character, length: mark.length)
        elements = pairs.removeAll()
    }
    return elements
}

/// Removes the pairs of one mark. Removing a pair brings its neighbors together, which can make a
/// new mark, so the line is a linked list. Every search goes on from where the last one ended:
/// starting again for each pair makes a long line slow.
private struct MarkPairs {
    /// Between two ends, at 0 and `end`, so each element has a neighbor on both sides.
    private let elements: [LineElement]
    private let character: Unicode.Scalar
    private let length: Int
    private let end: Int
    private var next: [Int]
    private var previous: [Int]

    init(_ elements: [LineElement], character: Unicode.Scalar, length: Int) {
        self.elements = elements
        self.character = character
        self.length = length
        end = elements.count + 1
        next = Array(1...(end + 1))
        previous = Array(-1..<end)
    }

    private func element(_ position: Int) -> LineElement? {
        position > 0 && position < end ? elements[position - 1] : nil
    }

    /// The position after the mark at `position`, or nil when there is no mark there.
    private func markEnd(_ position: Int) -> Int? {
        var position = position
        for _ in 0..<length {
            guard element(position)?.character == character else { return nil }
            position = next[position]
        }
        return position
    }

    private func openingMarkEnd(_ position: Int) -> Int? {
        guard let markEnd = markEnd(position), element(previous[position])?.isWordCharacter != true,
            element(markEnd)?.isSpace != true
        else { return nil }
        return markEnd
    }

    private func isClosingMark(_ position: Int) -> Bool {
        guard let markEnd = markEnd(position) else { return false }
        return element(previous[position])?.isSpace != true && element(markEnd)?.isWordCharacter != true
    }

    private mutating func removeMark(from start: Int, to markEnd: Int) {
        let before = previous[start]
        next[before] = markEnd
        previous[markEnd] = before
    }

    mutating func removeAll() -> [LineElement] {
        var opening = next[0]
        var content = opening
        var closing = opening
        while opening != end {
            guard let openingEnd = openingMarkEnd(opening) else {
                opening = next[opening]
                continue
            }
            // A closing mark comes after a word character or an address
            content = max(content, openingEnd)
            while let element = element(content), !element.isWordCharacter, !element.isAddress {
                content = next[content]
            }
            guard content != end else { break }
            closing = max(closing, next[content])
            while closing != end, !isClosingMark(closing) { closing = next[closing] }
            guard let closingEnd = markEnd(closing) else { break }

            removeMark(from: closing, to: closingEnd)
            closing = closingEnd
            let before = previous[opening]
            removeMark(from: opening, to: openingEnd)
            // The characters before the pair can now start a mark
            opening = before
            for _ in 1..<length where opening != 0 { opening = previous[opening] }
            if opening == 0 { opening = next[0] }
        }

        var kept: [LineElement] = []
        var position = next[0]
        while let element = element(position) {
            kept.append(element)
            position = next[position]
        }
        return kept
    }
}
