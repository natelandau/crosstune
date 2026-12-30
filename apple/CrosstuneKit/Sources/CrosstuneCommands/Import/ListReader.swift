import CrosstuneVocabulary

/// The tunes read from a list, and how many lines it holds that are not blank, headings included.
public struct ListRead: Equatable, Sendable {
    private static let lineLimit = 100_000
    private static let tuneLimit = 100_000

    public private(set) var tunes: [FoundTune]
    public private(set) var lineCount: Int

    public init(tunes: [FoundTune], lineCount: Int) {
        self.tunes = tunes
        self.lineCount = lineCount
    }
}

/// Reads a pasted or opened list into tunes, with the keys, tunings, statuses, and links it gives.
/// The rules, and the order they run in, are in `fixtures/import/README.md`, which the web client
/// follows too.
public enum ListReader {
    /// - Throws: ``ImportTextError/tooLarge`` when there are too many lines or tunes, or a line is too
    ///   long. `CancellationError` once the task is cancelled.
    public static func read(_ text: String) throws -> ListRead {
        var read = ListRead(tunes: [], lineCount: 0)
        try read.add(text)
        return read
    }

    /// The trimmed lines of a list that are not blank.
    static func linesWithText(of text: String) -> [ScalarText] {
        importLines(of: text).map { $0.trimmedSpaces() }.filter { !$0.isEmpty }
    }
}

extension ListRead {
    /// Reads the next part of a list. The headings of the earlier parts are not in force in it.
    mutating func add(_ text: String) throws {
        let sources = ListReader.linesWithText(of: text)
        lineCount += sources.count
        guard lineCount <= Self.lineLimit,
            sources.allSatisfy({ $0.utf16Count <= TableSize.characterLimitOfCell })
        else { throw ImportTextError.tooLarge }
        var headings = HeadingsInForce()

        var check = CancellationCheck()
        for source in sources {
            try check.step()
            let line = ListLine(source)
            if let heading = ListHeading(line.text[...]) {
                headings.add(heading)
                continue
            }
            // Built once, since one long line can give thousands of tunes
            let writtenLine = String(scalars: source)
            for tune in line.tunes() {
                let key = tune.values.key ?? headings.key
                tunes.append(
                    FoundTune(
                        title: String(scalars: tune.title), key: key?.key, modes: key?.modes ?? [],
                        looseTuning: tune.values.tuning, status: headings.status, links: line.links(of: tune),
                        source: writtenLine))
            }
            guard tunes.count <= Self.tuneLimit else { throw ImportTextError.tooLarge }
        }
    }
}
