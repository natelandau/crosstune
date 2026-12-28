import CrosstuneVocabulary

/// Whether the rules of ``ListReader`` cannot read a list well: it has many lines of prose or of
/// titles between commas, or a long list gave one tune. `read` is what the reader gave for `text`.
///
/// - Throws: `CancellationError` once the task is cancelled.
public func needsAI(_ text: String, read: ListRead) throws -> Bool {
    if read.lineCount > 20, read.tunes.count == 1 { return true }

    var longLines = 0
    var linesOfTitles = 0
    var check = CancellationCheck()
    for source in ListReader.linesWithText(of: text) {
        try check.step()
        let line = ListLine(source)
        if line.text.count > 80 { longLines += 1 }
        if line.pieces().contains(where: hasThreeTitlesBetweenCommas) { linesOfTitles += 1 }
    }
    return longLines * 5 > read.lineCount || linesOfTitles * 5 > read.lineCount
}

private func hasThreeTitlesBetweenCommas(_ piece: LinePiece) -> Bool {
    let parts = withoutAddresses(piece).compactMap(\.character).split(separator: ",")
    return parts.lazy.filter { isTitleBetweenCommas($0.trimmedSpaces()) }.prefix(3).count == 3
}

private func isTitleBetweenCommas(_ text: ScalarText) -> Bool {
    // A letter, and not a number, so `1952` is no title
    guard text.contains(where: { $0.isLetterOrNumber && !$0.isNumber }) else { return false }
    return WrittenKey(text, letterCase: .exact) == nil && WrittenTuning(inBrackets: text) == nil
        && !["the", "a", "an"].contains(text.normalizedPhrase())
}

extension Unicode.Scalar {
    fileprivate var isNumber: Bool {
        switch properties.generalCategory {
        case .decimalNumber, .letterNumber, .otherNumber: true
        default: false
        }
    }
}
