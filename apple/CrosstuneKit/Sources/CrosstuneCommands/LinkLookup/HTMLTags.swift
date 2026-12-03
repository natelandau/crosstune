import Foundation

/// One attribute of a start tag. A value-less attribute, as `<audio controls>`, has a nil value.
struct HTMLAttribute: Equatable, Sendable {
    let name: String
    let value: String?
}

/// One piece of a page, in document order.
enum HTMLToken: Equatable, Sendable {
    case start(name: String, attributes: [HTMLAttribute])
    case end(name: String)
    case text(String)
}

/// Reads a page into tags and text the way the API's parser, Python's `html.parser`, reads it,
/// so the Apple app and the API read the same title from the same page. Tag and attribute names
/// are lowercased; character references in text and attribute values are decoded; comments,
/// declarations, and processing instructions are skipped; `script` and `style` bodies are raw
/// text. Text after the last tag is dropped, as the API's parser holds it back until more
/// input that never comes.
func htmlTokens(_ html: String) -> [HTMLToken] {
    var reader = HTMLReader(Array(html.unicodeScalars))
    return reader.tokens()
}

private struct HTMLReader {
    let scalars: [Unicode.Scalar]
    var position = 0
    var output: [HTMLToken] = []

    init(_ scalars: [Unicode.Scalar]) {
        self.scalars = scalars
    }

    mutating func tokens() -> [HTMLToken] {
        var textStart = 0
        while position < scalars.count {
            guard scalars[position] == "<" else {
                position += 1
                continue
            }
            let tagStart = position
            guard let token = readMarkup() else {
                // Not markup: the "<" is text.
                position = tagStart + 1
                continue
            }
            if tagStart > textStart { emitText(textStart..<tagStart) }
            if let token { output.append(token) }
            if case .start(let name, _)? = token, name == "script" || name == "style" {
                readRawText(until: name)
            }
            textStart = position
        }
        return output
    }

    private mutating func emitText(_ range: Range<Int>) {
        let text = decodeCharacterReferences(String(String.UnicodeScalarView(scalars[range])))
        if !text.isEmpty { output.append(.text(text)) }
    }

    /// Reads the markup at `position`, which is a "<". Returns nil when it is not markup, and
    /// `.some(nil)` for markup that yields no token, such as a comment.
    private mutating func readMarkup() -> HTMLToken?? {
        let next = position + 1
        guard next < scalars.count else { return nil }
        let first = scalars[next]
        if first == "!" {
            if matches("<!--", at: position) {
                position = (find("-->", from: position + 4).map { $0 + 3 }) ?? scalars.count
            } else {
                position = (find(">", from: next).map { $0 + 1 }) ?? scalars.count
            }
            return .some(nil)
        }
        if first == "?" {
            position = (find(">", from: next).map { $0 + 1 }) ?? scalars.count
            return .some(nil)
        }
        if first == "/" {
            guard next + 1 < scalars.count, isLetter(scalars[next + 1]) else { return nil }
            var index = next + 1
            let name = readName(&index)
            position = (find(">", from: index).map { $0 + 1 }) ?? scalars.count
            return .some(.end(name: name))
        }
        guard isLetter(first) else { return nil }
        var index = next
        let name = readName(&index)
        var attributes: [HTMLAttribute] = []
        while index < scalars.count {
            skipSpace(&index)
            guard index < scalars.count else { break }
            let scalar = scalars[index]
            if scalar == ">" {
                index += 1
                position = index
                return .some(.start(name: name, attributes: attributes))
            }
            if scalar == "/" {
                index += 1
                continue
            }
            attributes.append(readAttribute(&index))
        }
        // A start tag the page never closes is text, as the API's parser leaves it.
        return nil
    }

    private mutating func readRawText(until name: String) {
        let start = position
        var index = position
        while let close = find("</", from: index) {
            var nameEnd = close + 2
            if readName(&nameEnd) == name {
                if close > start {
                    output.append(.text(String(String.UnicodeScalarView(scalars[start..<close]))))
                }
                position = close
                return
            }
            index = close + 2
        }
        position = scalars.count
    }

    private func readName(_ index: inout Int) -> String {
        let start = index
        while index < scalars.count, !isSpace(scalars[index]), scalars[index] != ">", scalars[index] != "/" {
            index += 1
        }
        return String(String.UnicodeScalarView(scalars[start..<index])).lowercased()
    }

    private func readAttribute(_ index: inout Int) -> HTMLAttribute {
        let start = index
        while index < scalars.count, !isSpace(scalars[index]), !["=", ">", "/"].contains(scalars[index]) {
            index += 1
        }
        // A lone "=" with no name still advances, so a malformed tag cannot stall the reader.
        if index == start { index += 1 }
        let name = String(String.UnicodeScalarView(scalars[start..<index])).lowercased()
        var probe = index
        skipSpace(&probe)
        guard probe < scalars.count, scalars[probe] == "=" else { return HTMLAttribute(name: name, value: nil) }
        index = probe + 1
        skipSpace(&index)
        guard index < scalars.count else { return HTMLAttribute(name: name, value: "") }
        let quote = scalars[index]
        let valueStart: Int
        let valueEnd: Int
        if quote == "\"" || quote == "'" {
            valueStart = index + 1
            valueEnd = find(String(quote), from: valueStart) ?? scalars.count
            index = min(valueEnd + 1, scalars.count)
        } else {
            valueStart = index
            while index < scalars.count, !isSpace(scalars[index]), scalars[index] != ">" { index += 1 }
            valueEnd = index
        }
        let raw = String(String.UnicodeScalarView(scalars[valueStart..<valueEnd]))
        return HTMLAttribute(name: name, value: decodeCharacterReferences(raw))
    }

    private func skipSpace(_ index: inout Int) {
        while index < scalars.count, isSpace(scalars[index]) { index += 1 }
    }

    private func matches(_ literal: String, at index: Int) -> Bool {
        let pattern = Array(literal.unicodeScalars)
        guard index + pattern.count <= scalars.count else { return false }
        return Array(scalars[index..<(index + pattern.count)]) == pattern
    }

    private func find(_ literal: String, from index: Int) -> Int? {
        let pattern = Array(literal.unicodeScalars)
        var candidate = index
        while candidate + pattern.count <= scalars.count {
            if scalars[candidate] == pattern[0], matches(literal, at: candidate) { return candidate }
            candidate += 1
        }
        return nil
    }

    private func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && scalar.properties.isAlphabetic
    }

    private func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" || scalar == "\u{0C}"
    }
}

private let namedReferences: [String: String] = [
    "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
]
// HTML lets these four appear without their semicolon, and the API's parser decodes them so.
private let referencesWithoutSemicolon: Set<String> = ["amp", "lt", "gt", "quot"]
private nonisolated(unsafe) let referencePattern = #/&(#[xX][0-9A-Fa-f]+|#[0-9]+|[A-Za-z][A-Za-z0-9]*)(;?)/#

/// Decodes the numeric references and the common named ones, as Python's `html.unescape` does.
/// An unknown name is kept as written.
func decodeCharacterReferences(_ text: String) -> String {
    guard text.contains("&") else { return text }
    return text.replacing(referencePattern) { match in
        let body = String(match.output.1)
        let hasSemicolon = !match.output.2.isEmpty
        if body.hasPrefix("#") {
            let hex = body.dropFirst().first == "x" || body.dropFirst().first == "X"
            let digits = hex ? body.dropFirst(2) : body.dropFirst()
            let value = UInt32(digits, radix: hex ? 16 : 10) ?? 0
            let valid = value != 0 && value <= 0x10FFFF && !(0xD800...0xDFFF).contains(value)
            return String(Character(Unicode.Scalar(valid ? value : 0xFFFD)!))
        }
        if let decoded = namedReferences[body], hasSemicolon || referencesWithoutSemicolon.contains(body) {
            return decoded
        }
        return String(match.output.0)
    }
}
