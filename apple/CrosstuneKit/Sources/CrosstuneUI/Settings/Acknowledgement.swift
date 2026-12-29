import Foundation

/// An open source package in the app, with the texts it asks an app to show. The list is
/// `Acknowledgements.json`, which `just apple::acknowledgements` makes from the packages the app
/// is built with.
struct Acknowledgement: Decodable, Hashable, Identifiable {
    let identity: String
    let name: String
    private let license: String
    /// The package's NOTICE file, then the name and license of each library inside the package.
    private let notice: String?

    var id: String { identity }

    /// The license, then the notice, as paragraphs that fit any width.
    var licenseParagraphs: [String] {
        Self.paragraphs(of: license) + Self.paragraphs(of: notice ?? "")
    }

    /// Every package, in the order they show.
    static let all: [Acknowledgement] = {
        do {
            return try load()
        } catch {
            preconditionFailure("Expected a readable Acknowledgements.json in the app's resources: \(error)")
        }
    }()

    /// Reads the packages from the app's resources.
    /// - Throws: `CocoaError` when the file is not there, or `DecodingError` when it is not the
    ///   expected JSON.
    static func load() throws -> [Acknowledgement] {
        guard let url = Bundle.module.url(forResource: "Acknowledgements", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: "Acknowledgements.json"])
        }
        return try decode(Data(contentsOf: url))
    }

    static func decode(_ data: Data) throws -> [Acknowledgement] {
        struct Document: Decodable {
            let packages: [Acknowledgement]
        }
        return try JSONDecoder().decode(Document.self, from: data).packages
    }

    /// Splits a license file at its blank lines, and joins the lines its author broke to fit a
    /// fixed width, which would break again at odd places on a narrow screen. No word changes.
    static func paragraphs(of text: String) -> [String] {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .split { $0.allSatisfy(\.isWhitespace) }
            .map { joinWrappedLines(Array($0)) }
    }

    /// The longest line of a block whose lines were broken to fit a width. A block with only
    /// shorter lines, such as a title, was broken on purpose, and one with a longer line was
    /// never broken to fit.
    private static let wrapWidths = 60...100

    private static func joinWrappedLines(_ lines: [Substring]) -> String {
        let width = lines.map(\.count).max() ?? 0
        var joined = ""
        var previousCount = 0
        /// Whether the line before only draws a line, such as "=====".
        var previousIsRule = false
        for line in lines {
            let words = line.trimmingCharacters(in: .whitespaces)
            if joined.isEmpty == false {
                let firstWord = words.prefix { $0.isWhitespace == false }
                // Authors also break a line early, so one that is nearly full counts as full.
                let isFull = previousCount + 1 + firstWord.count > width || previousCount * 3 >= width * 2
                let wraps =
                    wrapWidths.contains(width) && isFull && previousIsRule == false
                    && startsOwnLine(words) == false
                joined += wraps ? " " : "\n"
            }
            joined += words
            previousCount = line.count
            previousIsRule = words.contains { $0.isLetter || $0.isNumber } == false
        }
        return joined
    }

    /// Whether a line starts a list item, a heading, a drawn line, a block of code, or a
    /// statement of a short notice, which its author put on a line of its own.
    private static func startsOwnLine(_ line: String) -> Bool {
        line.prefixMatch(of: /[*\-#`=]|\d+\.\s|Copyright|Licensed under|See https?:|SPDX-/) != nil
    }
}
