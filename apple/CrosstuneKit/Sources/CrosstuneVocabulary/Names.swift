import Foundation

// The one rule for lists of names (a recording's players, a tune's composer, who a tune was learned
// from). `fixtures/names` pins it, and the API and the web client implement the same rule.

/// Names to add to a list and names to take out of it, as one edit.
public struct NameListChange: Sendable, Hashable {
    public var add: [String]
    public var remove: [String]

    public init(add: [String] = [], remove: [String] = []) {
        self.add = add
        self.remove = remove
    }
}

public enum Names {
    /// Breaks every entry at a comma, semicolon, or line break, trims and collapses spaces, drops
    /// blanks and names that fold to nothing, such as a lone combining mark, and keeps the first of names that fold the same. Call it on every list a person
    /// edits, so a stored name never holds a break and a list never holds one name twice.
    public static func tidy(_ entries: [String]) -> [String] {
        var seen: Set<FoldedText> = []
        var names: [String] = []
        for entry in entries {
            for piece in pieces(of: entry, brokenBy: isNameBreak) {
                let name = collapsedSpaces(piece)
                let key = FoldedText(name)
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                names.append(name)
            }
        }
        return names
    }

    /// The names in older free text: breaks at `,` `;` and line breaks, then at `and`, `&`, `+`,
    /// or `/` between whitespace, in any case, then ``tidy(_:)``. Call it for text no list backs,
    /// such as data from before the lists. A name typed in an editor goes through ``tidy(_:)``
    /// only, so "Simon and Garfunkel" stays one name.
    public static func split(_ text: String?) -> [String] {
        guard let text else { return [] }
        let joined = pieces(of: text, brokenBy: isNameBreak).flatMap {
            splitAtJoiners([" "] + Array($0.unicodeScalars) + [" "])
        }
        return tidy(joined)
    }

    /// The names joined with a comma and a space, stopping before the first name that would make
    /// the text longer than `limit` code points, as the server counts, so a name is never cut. Nil
    /// for no names. Call it to keep a text column in step with its list.
    public static func text(_ names: [String], limit: Int) -> String? {
        var text = ""
        for name in names {
            let next = text.isEmpty ? name : text + ", " + name
            guard next.unicodeScalars.count <= limit else { break }
            text = next
        }
        return text.isEmpty ? nil : text
    }

    /// True when two names fold to the same key, so the editor, filters, Stats, and rename agree.
    public static func same(_ a: String, _ b: String) -> Bool {
        sameText(a, b)
    }

    /// The list without the names in `change.remove`, then with the names in `change.add` at the
    /// end, tidied. A removed name that an added one folds the same as is a respelling, so the new
    /// spelling takes its place.
    public static func applying(_ change: NameListChange, to names: [String]) -> [String] {
        let kept = names.compactMap { name -> String? in
            guard change.remove.contains(where: { same($0, name) }) else { return name }
            return change.add.first { same($0, name) }
        }
        return tidy(kept + change.add)
    }

    /// The list with `from` changed to `to` where it stands, tidied, so renaming into a name the
    /// list already holds keeps one copy, in the first position either held.
    public static func replacing(_ from: String, with to: String, in names: [String]) -> [String] {
        tidy(names.map { same($0, from) ? to : $0 })
    }

    // MARK: - Helpers

    private static func isNameBreak(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "," || scalar == ";" || scalar == "\r" || scalar == "\n"
    }

    /// The pieces between break scalars. Splits on scalars, not Characters: "\r\n" is one
    /// Character but two breaks to JavaScript.
    private static func pieces(of text: String, brokenBy isBreak: (Unicode.Scalar) -> Bool) -> [String] {
        text.unicodeScalars
            .split(omittingEmptySubsequences: false, whereSeparator: isBreak)
            .map { String(String.UnicodeScalarView($0)) }
    }

    /// The text trimmed, with each run of whitespace as one space.
    private static func collapsedSpaces(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        var inSpace = false
        for scalar in trimmedText(text).unicodeScalars {
            if isECMAScriptSpace(scalar) {
                if !inSpace { result.append(" ") }
                inSpace = true
            } else {
                result.append(scalar)
                inSpace = false
            }
        }
        return String(result)
    }

    /// The joining word that starts at `index`, as its end, when whitespace follows it. "and"
    /// matches in any ASCII case.
    private static func joinerEnd(_ scalars: [Unicode.Scalar], at index: Int) -> Int? {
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
    private static func splitAtJoiners(_ part: [Unicode.Scalar]) -> [String] {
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
}
