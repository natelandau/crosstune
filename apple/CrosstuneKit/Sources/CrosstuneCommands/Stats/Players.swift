import CrosstuneVocabulary
import Foundation

private let maxPlayers = 5

private func isNameBreak(_ scalar: Unicode.Scalar) -> Bool {
    scalar == "," || scalar == ";" || scalar == "\r" || scalar == "\n"
}

/// The joining word that starts at `index`, as its end, when whitespace follows it. "and" matches
/// in any ASCII case.
private func joinerEnd(_ scalars: [Unicode.Scalar], at index: Int) -> Int? {
    let end: Int
    if index < scalars.count, ["&", "+", "/"].contains(scalars[index]) {
        end = index + 1
    } else if index + 3 <= scalars.count,
        String(String.UnicodeScalarView(scalars[index..<index + 3])).lowercased() == "and",
        scalars[index..<index + 3].allSatisfy(\.isASCII)
    {
        end = index + 3
    } else {
        return nil
    }
    return end < scalars.count && isECMAScriptSpace(scalars[end]) ? end : nil
}

/// The pieces of `part` between joining words, as JavaScript's `split` on
/// `/\s+(?:and|&|\+|\/)(?=\s)/i` returns them. The whitespace after a joiner stays in the next
/// piece, so two joiners in a row split twice.
private func splitAtJoiners(_ part: [Unicode.Scalar]) -> [String] {
    var pieces: [String] = []
    var pieceStart = 0
    var index = 0
    while index < part.count {
        guard isECMAScriptSpace(part[index]) else {
            index += 1
            continue
        }
        var runEnd = index
        while runEnd < part.count, isECMAScriptSpace(part[runEnd]) { runEnd += 1 }
        if let end = joinerEnd(part, at: runEnd) {
            pieces.append(String(String.UnicodeScalarView(part[pieceStart..<index])))
            pieceStart = end
            index = end
        } else {
            index = runEnd
        }
    }
    pieces.append(String(String.UnicodeScalarView(part[pieceStart...])))
    return pieces
}

/// The names in a recording's free-text players field, trimmed, in the order written. Call it to
/// read who played on a recording the way the Played with card counts them.
func playerNames(_ text: String) -> [String] {
    // Split on scalars, not Characters: "\r\n" is one Character but two breaks to JavaScript.
    Array(text.unicodeScalars)
        .split(omittingEmptySubsequences: false, whereSeparator: isNameBreak)
        .flatMap { part in splitAtJoiners([" "] + part + [" "]) }
        .compactMap(heldSpelling)
}

/// The five names on the most recordings, ties by name in UTF-16 code unit order. Names the
/// catalog filter calls the same merge and show their most common spelling; a name counts once
/// per recording.
func playerCounts(_ recordings: [StatsInput.Recording]) -> [PeriodStats.PlayerCount] {
    let mentions = recordings.flatMap { recording in
        var seen: Set<TextKey> = []
        return playerNames(recording.players ?? "").filter { seen.insert(TextKey(foldText($0))).inserted }
    }
    let counts = groupByFold(mentions) { $0 }
        .map { PeriodStats.PlayerCount(name: $0.shown, count: $0.members.count) }
        .sorted { a, b in a.count != b.count ? a.count > b.count : precedes(a.name, b.name) }
    return Array(counts.prefix(maxPlayers))
}
