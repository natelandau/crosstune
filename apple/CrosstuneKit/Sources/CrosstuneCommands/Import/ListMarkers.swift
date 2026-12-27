import CrosstuneVocabulary

/// Where a bullet, number, or checkbox at the start of a line ends, or nil when there is none. The
/// caller checks what follows: a marker counts only before whitespace or the end of the line.
func listMarkerEnd(in text: ScalarText) -> Int? {
    guard let first = text.first else { return nil }
    let start = text.startIndex
    switch first {
    case "-", "*", "\u{2022}", "\u{25E6}", "\u{25AA}", "\u{2610}", "\u{2611}", "\u{2713}", "\u{2714}":
        return start + 1
    case "[":
        guard text.count >= 3, [" ", "x", "X"].contains(text[start + 1]), text[start + 2] == "]" else { return nil }
        return start + 3
    case "#":
        let end = digitsEnd(in: text, from: start + 1)
        return end > start + 1 ? end : nil
    default:
        let end = digitsEnd(in: text, from: start)
        guard end > start, end < text.endIndex, text[end] == "." || text[end] == ")" else { return nil }
        return end + 1
    }
}

private func digitsEnd(in text: ScalarText, from start: Int) -> Int {
    text[start...].firstIndex { !$0.isASCIIDigit } ?? text.endIndex
}
