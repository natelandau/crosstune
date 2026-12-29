import CrosstuneVocabulary

// The classes of characters that `fixtures/import/README.md` names. Everything here works on
// Unicode scalars: `Character` groups several of them, and `==` on `String` calls composed and
// decomposed letters equal, while the shared rules do neither.

typealias ScalarText = ArraySlice<Unicode.Scalar>

extension Unicode.Scalar {
    var isLetterOrNumber: Bool {
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
            .decimalNumber, .letterNumber, .otherNumber:
            true
        default: false
        }
    }

    /// Whether the General_Category is a letter, which leaves out signs that only look like one.
    var isLetter: Bool {
        switch properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    var isWordCharacter: Bool {
        switch properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: isLetterOrNumber
        }
    }

    var isSeparator: Bool {
        switch self {
        case "|", ",", ";", ":", "/", "-", "\u{2013}", "\u{2014}", "\u{B7}", "\u{2022}", "&", "+": true
        default: false
        }
    }

    var isSpaceOrSeparator: Bool { isECMAScriptSpace(self) || isSeparator }

    /// Whether the character can stand between the values that brackets hold, as in `(A, AEAE)`.
    var isEndingSeparator: Bool { isECMAScriptSpace(self) || [",", ";", "/"].contains(self) }

    var isASCIIDigit: Bool { ("0"..."9").contains(self) }

    /// The small letter for `A` to `Z`, and any other scalar unchanged.
    var asciiLowercased: Unicode.Scalar {
        ("A"..."Z").contains(self) ? Unicode.Scalar(UInt8(value + 32)) : self
    }
}

// A `String` that a file holds is never compared with `==`, or used as a key, when it can be long:
// both go through all the combining marks at its end each time. Its `TextKey` compares by code unit.
extension TextKey: ExpressibleByStringLiteral {
    public init(stringLiteral value: String) { self.init(value) }
}

extension String {
    init(scalars: some Sequence<Unicode.Scalar>) {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        self = String(view)
    }
}

extension Collection where Element == Unicode.Scalar {
    /// The number of UTF-16 code units, which every client counts the limits in.
    var utf16Count: Int { reduce(0) { $0 + UTF16.width($1) } }

    var hasLetterOrNumber: Bool { contains { $0.isLetterOrNumber } }

    /// The first index at or after `start` that holds no whitespace.
    func skippingSpaces(from start: Index) -> Index {
        self[start...].firstIndex { !isECMAScriptSpace($0) } ?? endIndex
    }

    /// Whether the text at `start` is `word`, given in small letters. ASCII case does not matter.
    func hasWord(_ word: String, at start: Index) -> Bool {
        self[start...].lazy.map(\.asciiLowercased).starts(with: word.unicodeScalars)
    }
}

extension BidirectionalCollection {
    /// The collection without the elements that match at each end.
    func trimmed(where matches: (Element) -> Bool) -> SubSequence {
        guard let first = firstIndex(where: { !matches($0) }), let last = lastIndex(where: { !matches($0) })
        else { return self[endIndex...] }
        return self[first...last]
    }
}

extension BidirectionalCollection where Element == Unicode.Scalar {
    func trimmedSpaces() -> SubSequence { trimmed(where: isECMAScriptSpace) }

    func trimmedEnd(where matches: (Unicode.Scalar) -> Bool) -> SubSequence {
        guard let last = lastIndex(where: { !matches($0) }) else { return self[..<startIndex] }
        return self[...last]
    }

    /// The words between whitespace, in ASCII small letters, with one space between them. A phrase
    /// read this way can be compared with one from a table.
    func normalizedPhrase() -> TextKey {
        let words = split(whereSeparator: isECMAScriptSpace).map { word in
            String(scalars: word.lazy.map(\.asciiLowercased))
        }
        return TextKey(words.joined(separator: " "))
    }
}

/// Whether the text holds only signs that people put in a cell to leave it empty, such as `-`, `?`,
/// and `...`.
func isWithoutValue(_ text: some Sequence<Unicode.Scalar>) -> Bool {
    text.allSatisfy { $0.isSpaceOrSeparator || [".", "?", "*", "_", "~", "="].contains($0) }
}

/// The lines of a text, split on `\r\n`, `\r`, and `\n`. The null character, which the server cannot
/// store, becomes U+FFFD.
func importLines(of text: String) -> [ScalarText] {
    let scalars = text.unicodeScalars.map { $0 == "\0" ? "\u{FFFD}" : $0 }
    var lines: [ScalarText] = []
    var start = 0
    for (index, scalar) in scalars.enumerated() where scalar == "\r" || scalar == "\n" {
        if scalar == "\n", index > 0, scalars[index - 1] == "\r" {
            start = index + 1
            continue
        }
        lines.append(scalars[start..<index])
        start = index + 1
    }
    lines.append(scalars[start...])
    return lines
}

/// The parts of a text between `" / "`, from left to right, so each separator uses its own
/// characters. `keeps` says for the place of a `/` that it separates nothing.
func partsBetweenSlashes<Element>(
    _ text: ArraySlice<Element>, scalar: (Element) -> Unicode.Scalar?, keeps: (Int) -> Bool = { _ in false }
) -> [ArraySlice<Element>] {
    var parts: [ArraySlice<Element>] = []
    var start = text.startIndex
    var index = start
    while index + 2 < text.endIndex {
        if scalar(text[index]) == " ", scalar(text[index + 1]) == "/", scalar(text[index + 2]) == " ",
            !keeps(index + 1)
        {
            parts.append(text[start..<index])
            index += 3
            start = index
        } else {
            index += 1
        }
    }
    return parts + [text[start...]]
}

/// The partner of each bracket in a text. A closing bracket belongs to the last opening bracket of
/// its kind that is still open, counted from the left, so a partner stays the same when the text
/// is cut at its end.
struct BracketPairs {
    private var partners: [Int: Int] = [:]

    init(_ text: ScalarText) {
        var openRound: [Int] = []
        var openSquare: [Int] = []
        for index in text.indices {
            switch text[index] {
            case "(": openRound.append(index)
            case "[": openSquare.append(index)
            case ")": pair(openRound.popLast(), with: index)
            case "]": pair(openSquare.popLast(), with: index)
            default: break
            }
        }
    }

    func partner(of index: Int) -> Int? { partners[index] }

    private mutating func pair(_ opening: Int?, with closing: Int) {
        guard let opening else { return }
        partners[opening] = closing
        partners[closing] = opening
    }
}
