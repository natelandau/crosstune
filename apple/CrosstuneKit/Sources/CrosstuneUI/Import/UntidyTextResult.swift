import CrosstuneAnalytics
import CrosstuneCommands

/// Tells the texts that AI can be asked to read apart. Texts with the same lines share one answer, as
/// each read costs the person one of a few.
///
/// The style of the line ends, white space at the end of a line, and empty lines around the text make
/// no difference. White space at the start of a line can.
struct TextKey: Hashable, Sendable {
    private let lines: [Substring]

    init(_ text: String) {
        let written = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }
        let lines: [Substring] = written.map { line in
            guard let last = line.lastIndex(where: { !$0.isWhitespace }) else { return "" }
            return line[...last]
        }
        let first = lines.firstIndex { !$0.isEmpty } ?? lines.endIndex
        let end = lines.lastIndex { !$0.isEmpty }.map { $0 + 1 } ?? first
        self.lines = Array(lines[first..<end])
    }
}

/// Tells whether the person declined this list before, however its white space is written. Only for that
/// question: a kept answer belongs to its ``TextKey``, as white space can change what a list says.
struct DeclinedTextKey: Hashable {
    private let words: [Substring.UnicodeScalarView]

    init(_ text: String) { words = Substring(text).unicodeScalars.split { $0.properties.isWhitespace } }

    static func == (a: Self, b: Self) -> Bool { a.words.elementsEqual(b.words) { $0.elementsEqual($1) } }

    func hash(into hasher: inout Hasher) {
        for word in words { hasher.combine(String(word)) }
    }
}

/// The tunes that AI found in a text. None when the read was paid for and gave no tunes.
struct TextAnswer {
    let tunes: [FoundTune]
    /// What is reported when there are no tunes.
    var failure = ImportReadFailure.unreadableFile
    /// Whether ``failure`` was reported. The person can come back to a kept answer, which reads nothing.
    var isFailureReported = false
    /// Whether the person added them, so closing the import loses nothing.
    var isImported = false
}

/// Why AI gave no tunes for a list that the device likely read badly.
enum TextNotReadByAI: Equatable, Sendable {
    /// The person chose Not Now for this list, or turned AI off before it was sent.
    case declined
    case tooLong
    /// AI answered, and the answer is paid for.
    case foundNoTunes(ImportReadFailure)
    /// No answer came: a limit, no connection, or a service that failed.
    case noAnswer(ImportReadFailure)

    /// What is reported. Nil for the person's own choice.
    var failure: ImportReadFailure? {
        switch self {
        case .declined: nil
        case .tooLong: .unreadableFile
        case .foundNoTunes(let failure), .noAnswer(let failure): failure
        }
    }
}

/// What became of a list that the device likely read badly.
struct UntidyTextResult {
    let key: TextKey
    /// Nil when AI read it.
    let notReadByAI: TextNotReadByAI?

    /// Whether AI may read the same list later.
    var canTryAgain: Bool { if case .noAnswer = notReadByAI { true } else { false } }
}
