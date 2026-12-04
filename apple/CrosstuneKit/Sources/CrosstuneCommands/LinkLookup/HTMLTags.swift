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
/// text, and `title` and `textarea` bodies raw text with character references decoded, as
/// Python 3.13.6 and later read them. A start tag that never closes ends the page, as it does for the API's parser, which
/// also keeps the reader linear on a page of unclosed tags.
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
            let markup = readMarkup()
            if case .unclosed = markup {
                if tagStart > textStart { emitText(textStart..<tagStart) }
                return output
            }
            guard case .read(let token) = markup else {
                // Not markup: the "<" is text.
                position = tagStart + 1
                continue
            }
            if tagStart > textStart { emitText(textStart..<tagStart) }
            if let token { output.append(token) }
            if case .start(let name, _)? = token {
                if name == "script" || name == "style" {
                    readRawText(until: name, decodingReferences: false)
                } else if name == "title" || name == "textarea" {
                    readRawText(until: name, decodingReferences: true)
                }
            }
            textStart = position
        }
        if scalars.count > textStart { emitText(textStart..<scalars.count) }
        return output
    }

    private mutating func emitText(_ range: Range<Int>) {
        let text = decodeCharacterReferences(String(String.UnicodeScalarView(scalars[range])))
        if !text.isEmpty { output.append(.text(text)) }
    }

    private enum Markup {
        /// The "<" starts no markup, so it is text.
        case text
        /// A start tag the page never closes.
        case unclosed
        /// Markup, with the token it yields; nil for one that yields none, such as a comment.
        case read(HTMLToken?)
    }

    /// Reads the markup at `position`, which is a "<".
    private mutating func readMarkup() -> Markup {
        let next = position + 1
        guard next < scalars.count else { return .text }
        let first = scalars[next]
        if first == "!" {
            if matches(Self.commentStart, at: position) {
                position = (find(Self.commentEnd, from: position + 4).map { $0 + 3 }) ?? scalars.count
            } else {
                position = (find(">", from: next).map { $0 + 1 }) ?? scalars.count
            }
            return .read(nil)
        }
        if first == "?" {
            position = (find(">", from: next).map { $0 + 1 }) ?? scalars.count
            return .read(nil)
        }
        if first == "/" {
            guard next + 1 < scalars.count, isLetter(scalars[next + 1]) else { return .text }
            var index = next + 1
            let name = readName(&index)
            position = (find(">", from: index).map { $0 + 1 }) ?? scalars.count
            return .read(.end(name: name))
        }
        guard isLetter(first) else { return .text }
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
                return .read(.start(name: name, attributes: attributes))
            }
            if scalar == "/" {
                index += 1
                continue
            }
            attributes.append(readAttribute(&index))
        }
        return .unclosed
    }

    /// Reads the body of `name` up to its end tag as text, markup included. An escapable body,
    /// as a title's, also ends the page's text when its end tag never comes.
    private mutating func readRawText(until name: String, decodingReferences: Bool) {
        let start = position
        var index = position
        while let close = find(Self.endTagStart, from: index) {
            var nameEnd = close + 2
            if readName(&nameEnd) == name {
                emitRawText(start..<close, decodingReferences: decodingReferences)
                position = close
                return
            }
            index = close + 2
        }
        if decodingReferences { emitRawText(start..<scalars.count, decodingReferences: true) }
        position = scalars.count
    }

    private mutating func emitRawText(_ range: Range<Int>, decodingReferences: Bool) {
        guard !range.isEmpty else { return }
        guard decodingReferences else {
            output.append(.text(String(String.UnicodeScalarView(scalars[range]))))
            return
        }
        emitText(range)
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
            valueEnd = find(quote, from: valueStart) ?? scalars.count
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

    private static let commentStart = Array("<!--".unicodeScalars)
    private static let commentEnd = Array("-->".unicodeScalars)
    private static let endTagStart = Array("</".unicodeScalars)

    private func matches(_ pattern: [Unicode.Scalar], at index: Int) -> Bool {
        guard index + pattern.count <= scalars.count else { return false }
        return scalars[index..<(index + pattern.count)].elementsEqual(pattern)
    }

    private func find(_ pattern: [Unicode.Scalar], from index: Int) -> Int? {
        guard let first = pattern.first, index < scalars.count else { return nil }
        var candidate = index
        while candidate + pattern.count <= scalars.count {
            if scalars[candidate] == first, matches(pattern, at: candidate) { return candidate }
            candidate += 1
        }
        return nil
    }

    private func find(_ scalar: Unicode.Scalar, from index: Int) -> Int? {
        guard index < scalars.count else { return nil }
        return scalars[index...].firstIndex(of: scalar)
    }

    private func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && scalar.properties.isAlphabetic
    }

    private func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" || scalar == "\u{0C}"
    }
}

// Python's `html` module: a numeric reference, or up to 32 characters of a name.
private nonisolated(unsafe) let referencePattern = #/&(#[0-9]+;?|#[xX][0-9a-fA-F]+;?|[^\t\n\f <&#;]{1,32};?)/#

/// Decodes character references as Python's `html.unescape` does: every HTML5 name, a name
/// without its semicolon by the longest name it starts with, and the numbers the standard
/// remaps or drops. An unknown name is kept as written.
func decodeCharacterReferences(_ text: String) -> String {
    guard text.contains("&") else { return text }
    return text.replacing(referencePattern) { match in
        let body = String(match.output.1)
        guard body.hasPrefix("#") else { return namedReference(body) }
        let hex = body.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
        var digits = body.dropFirst(hex ? 2 : 1)
        if digits.hasSuffix(";") { digits.removeLast() }
        // A number too long to parse is past the last code point.
        let value = UInt32(digits, radix: hex ? 16 : 10) ?? UInt32.max
        if let remapped = htmlRemappedCodePoints[value] { return remapped }
        if (0xD800...0xDFFF).contains(value) || value > 0x10FFFF { return "\u{FFFD}" }
        if htmlDroppedCodePoints.contains(value) { return "" }
        return Unicode.Scalar(value).map { String(Character($0)) } ?? "\u{FFFD}"
    }
}

// A name without its semicolon is one of the legacy names, so no longer prefix can match.
private let htmlLegacyNameMaxLength = htmlNamedReferences.keys.filter { !$0.hasSuffix(";") }.map(\.count).max() ?? 0

private func namedReference(_ body: String) -> String {
    if let decoded = htmlNamedReferences[body] { return decoded }
    // The longest name the text starts with, as the standard reads a name with no semicolon.
    let scalars = Array(body.unicodeScalars)
    var length = min(scalars.count - 1, htmlLegacyNameMaxLength)
    while length > 1 {
        let name = String(String.UnicodeScalarView(scalars[..<length]))
        if let decoded = htmlNamedReferences[name] {
            return decoded + String(String.UnicodeScalarView(scalars[length...]))
        }
        length -= 1
    }
    return "&" + body
}
