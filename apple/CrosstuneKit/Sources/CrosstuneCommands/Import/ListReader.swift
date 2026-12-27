import CrosstuneVocabulary

/// The tunes read from a list, and how many lines it holds that are not blank, headings included.
public struct ListRead: Equatable, Sendable {
    public let tunes: [FoundTune]
    public let lineCount: Int

    public init(tunes: [FoundTune], lineCount: Int) {
        self.tunes = tunes
        self.lineCount = lineCount
    }
}

/// Reads a pasted or opened list into tunes, with the keys, tunings, statuses, and links it gives.
/// The rules, and the order they run in, are in `fixtures/import/README.md`, which the web client
/// follows too.
public enum ListReader {
    /// - Throws: ``ImportTextError/tooLarge`` when a line is too long.
    public static func read(_ text: String) throws(ImportTextError) -> ListRead {
        guard importLines(of: text).allSatisfy({ $0.utf16Count <= TableSize.characterLimitOfCell }) else {
            throw .tooLarge
        }
        var tunes: [FoundTune] = []
        var lineCount = 0
        var headings = HeadingsInForce()

        for source in linesWithText(of: text) {
            lineCount += 1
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
        }
        return ListRead(tunes: tunes, lineCount: lineCount)
    }

    /// The trimmed lines of a list that are not blank.
    static func linesWithText(of text: String) -> [ScalarText] {
        importLines(of: text).map { $0.trimmedSpaces() }.filter { !$0.isEmpty }
    }
}
