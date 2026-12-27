import CrosstuneCommands
import Testing

private struct DelimitedCase: Decodable, CustomTestStringConvertible, Sendable {
    enum Source: String, Decodable, Sendable { case file, paste }

    let name: String
    let text: String
    let from: Source
    let expected: [[String]]?

    var testDescription: String { name }
}

/// The cases in `fixtures/import`, so this client and the web client cut a text the same way.
private let delimitedCases: [DelimitedCase] = importCases("delimited.json")

struct DelimitedTextTests {
    @Test(arguments: delimitedCases)
    fileprivate func cutsTheSharedText(_ fixture: DelimitedCase) {
        let rows =
            switch fixture.from {
            case .file: DelimitedText.rows(inFile: fixture.text)
            case .paste: DelimitedText.rows(inPaste: fixture.text)
            }
        #expect(rows == fixture.expected)
    }
}
