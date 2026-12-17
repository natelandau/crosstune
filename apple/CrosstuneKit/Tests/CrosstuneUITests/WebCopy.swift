import Foundation
import Testing

/// The source of one of the web's files, `path` relative to the repository root.
private func webSource(_ path: String) throws -> String {
    let file = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: path)
    return try String(contentsOf: file, encoding: .utf8)
}

/// The template literal the function `name` returns in the web's copy file at `path`, its
/// `${argument}` places unfilled. Reads an exported function that returns the template and an
/// exported arrow function constant whose body is the template, with or without a declared
/// return type.
func webTemplate(_ name: String, in path: String) throws -> String? {
    let source = try webSource(path)
    if let start = source.range(of: "export function \(name)("),
        let end = source.range(of: "\n}", range: start.upperBound..<source.endIndex)
    {
        return source[start.upperBound..<end.lowerBound].firstMatch(of: /return `([^`]*)`/).map { String($0.1) }
    }
    guard let start = source.range(of: "export const \(name) = (") else { return nil }
    return source[start.upperBound...].prefixMatch(of: /[^)]*\)(?:\s*:[^=]*)?\s*=>\s*`([^`]*)`/).map { String($0.1) }
}

/// The line of the web's tip `tip` for `input`, `touch` or `mouse`, in its tip copy file, its
/// `${argument}` places unfilled.
func webTipLine(_ tip: String, input: String) throws -> String? {
    let source = try webSource("web/src/features/tips/tipCopy.ts")
    guard let section = source.range(of: "\n  \(input): {"),
        let entry = source.range(of: "\n    \(tip): {", range: section.upperBound..<source.endIndex),
        let end = source.range(of: "\n    },", range: entry.upperBound..<source.endIndex)
    else { return nil }
    return source[entry.upperBound..<end.lowerBound].firstMatch(of: /line: `([^`]*)`/).map { String($0.1) }
}

/// The web's string constants by name, read from one of its copy files, `path` relative to the
/// repository root. Only plain quoted strings are read; template literals and functions are not.
func webCopy(_ path: String) throws -> [String: String] {
    let text = try webSource(path)
    let pattern = try NSRegularExpression(
        pattern: #"export const (\w+) =\s*(['"])(.*?)\2\n"#, options: [.dotMatchesLineSeparators])
    var found: [String: String] = [:]
    for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        if let name = Range(match.range(at: 1), in: text), let value = Range(match.range(at: 3), in: text) {
            // The one escape the copy files use, for a space a line must not break at.
            found[String(text[name])] = String(text[value]).replacing("\\u00A0", with: "\u{00A0}")
        }
    }
    return found
}

/// Expects each Apple string to equal the web constant it names in the copy file at `path`, so
/// both clients say the same words whatever the wording becomes.
func expectMatchesWeb(
    _ path: String, _ pairs: [(name: String, value: String)], sourceLocation: SourceLocation = #_sourceLocation
) throws {
    let web = try webCopy(path)
    for (name, value) in pairs {
        let expected = try #require(web[name], "\(path) has no constant \(name)", sourceLocation: sourceLocation)
        #expect(value == expected, "\(name)", sourceLocation: sourceLocation)
    }
}
