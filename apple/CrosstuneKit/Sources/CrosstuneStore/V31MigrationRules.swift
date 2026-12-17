import Foundation

// Frozen at v31, as the server's and the web client's migrations froze them: the rules and values
// the v31 migration reads. A shipped migration never changes, so these copies never follow a later
// change to the live rules in `Names` and `Vocabulary`.
enum V31MigrationRules {
    static let maxNames = 50
    /// The source the server's migration gives a live Slippery-Hill import.
    static let slipperyHillSourceName = "Slippery-Hill"
    /// The longest each text column of names may be, in code points.
    static let playersLength = 200
    static let composerLength = 200
    static let learnedFromLength = 200

    /// The names joined with a comma and a space, stopping before the first name that would make
    /// the text longer than `limit` code points. Nil for no names.
    static func text(_ names: [String], limit: Int) -> String? {
        var text = ""
        for name in names {
            let next = text.isEmpty ? name : text + ", " + name
            guard next.unicodeScalars.count <= limit else { break }
            text = next
        }
        return text.isEmpty ? nil : text
    }

    /// Breaks at commas, semicolons, and line breaks, then at "and", "&", "+", or "/" between
    /// whitespace, in any case. Trims, single-spaces, drops names that fold to nothing, keeps the
    /// first of names that fold the same, and keeps at most the first ``maxNames`` names.
    static func names(_ text: String?) -> [String] {
        guard let text else { return [] }
        // Compared by UTF-16 code unit, as JavaScript compares, never by canonical equivalence.
        var seen: Set<[UInt16]> = []
        var names: [String] = []
        let parts = text.unicodeScalars.split(
            omittingEmptySubsequences: false, whereSeparator: { [",", ";", "\r", "\n"].contains($0) })
        for part in parts {
            for piece in splitAtJoiners([" "] + Array(part) + [" "]) {
                let name = collapsedSpaces(piece)
                let key = Array(fold(name).utf16)
                guard !key.isEmpty, seen.insert(key).inserted else { continue }
                names.append(name)
                if names.count == maxNames { return names }
            }
        }
        return names
    }

    /// ECMAScript's whitespace and line terminators.
    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20, 0xA0, 0xFEFF, 0x2028, 0x2029: true
        default: scalar.properties.generalCategory == .spaceSeparator
        }
    }

    private static func trimmed(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let first = scalars.firstIndex(where: { !isSpace($0) }),
            let last = scalars.lastIndex(where: { !isSpace($0) })
        else { return "" }
        return String(scalars[first...last])
    }

    private static func collapsedSpaces(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        var inSpace = false
        for scalar in trimmed(text).unicodeScalars {
            if isSpace(scalar) {
                if !inSpace { result.append(" ") }
                inSpace = true
            } else {
                result.append(scalar)
                inSpace = false
            }
        }
        return String(result)
    }

    /// Trimmed, decomposed, stripped of nonspacing marks, lowercased with no locale, final sigma
    /// as plain sigma.
    private static func fold(_ text: String) -> String {
        var bare = String.UnicodeScalarView()
        bare.append(
            contentsOf: trimmed(text).decomposedStringWithCanonicalMapping.unicodeScalars.filter {
                $0.properties.generalCategory != .nonspacingMark
            })
        return (String(bare) as NSString).lowercased
            .replacingOccurrences(of: "\u{3C2}", with: "\u{3C3}", options: .literal)
    }

    /// The end of the joining word that starts at `index`, when whitespace follows it.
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
        return end < scalars.count && isSpace(scalars[end]) ? end : nil
    }

    /// The pieces between joining words, as JavaScript's `split` on
    /// `/\s+(?:and|&|\+|\/)(?=\s)/i` returns them.
    private static func splitAtJoiners(_ part: [Unicode.Scalar]) -> [String] {
        var pieces: [String] = []
        var pieceStart = 0
        var index = 0
        while index < part.count {
            guard isSpace(part[index]) else {
                index += 1
                continue
            }
            var runEnd = index
            while runEnd < part.count, isSpace(part[runEnd]) { runEnd += 1 }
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
