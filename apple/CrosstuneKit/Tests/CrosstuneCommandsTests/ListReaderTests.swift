import Testing

@testable import CrosstuneCommands

private struct ListCase: Decodable, CustomTestStringConvertible, Sendable {
    struct Expected: Decodable, Sendable {
        let tunes: [ExpectedTune]
        let lineCount: Int
    }

    struct ExpectedTune: Decodable, Sendable {
        let title: String
        let key: String?
        let modes: [String]
        let tuning: String?
        let status: String?
        let links: [String]
    }

    let name: String
    let input: String
    let expected: Expected

    var testDescription: String { name }
}

private struct NeedsAICase: Decodable, CustomTestStringConvertible, Sendable {
    let name: String
    let input: String
    let needsAI: Bool

    var testDescription: String { name }
}

private struct TrackTitleCase: Decodable, CustomTestStringConvertible, Sendable {
    let name: String
    let input: String
    let title: String

    var testDescription: String { name }
}

/// The cases in `fixtures/import`, so this client and the web client read a list the same way.
private let listCases: [ListCase] = importCases("list.json")
private let needsAICases: [NeedsAICase] = importCases("needs-ai.json")
private let trackTitleCases: [TrackTitleCase] = importCases("track-titles.json")

/// The values of a tune that a list can give. Text is held as scalars, since `==` on `String`
/// calls canonically equivalent spellings equal.
private struct ListValues: Equatable {
    let title: [Unicode.Scalar]
    let key: String?
    let modes: [String]
    let tuning: String?
    let status: String?
    let links: [[Unicode.Scalar]]

    init(_ tune: FoundTune) {
        title = Array(tune.title.unicodeScalars)
        key = tune.key
        modes = tune.modes
        tuning = tune.looseTuning
        status = tune.status
        links = tune.links.map { Array($0.url.unicodeScalars) }
    }

    init(_ tune: ListCase.ExpectedTune) {
        title = Array(tune.title.unicodeScalars)
        key = tune.key
        modes = tune.modes
        tuning = tune.tuning
        status = tune.status
        links = tune.links.map { Array($0.unicodeScalars) }
    }
}

private func found(_ title: String, _ urls: String...) -> FoundTune {
    FoundTune(title: title, links: urls.map { FoundLink(url: $0) })
}

struct ListReaderTests {
    @Test(arguments: listCases)
    fileprivate func readsTheSharedList(_ fixture: ListCase) {
        let read = ListReader.read(fixture.input)
        #expect(read.tunes.map { ListValues($0) } == fixture.expected.tunes.map { ListValues($0) })
        #expect(read.lineCount == fixture.expected.lineCount)
    }

    @Test(arguments: needsAICases)
    fileprivate func sendsTheSharedListToAIOnlyWhenTheRulesCannotReadIt(_ fixture: NeedsAICase) {
        #expect(needsAI(fixture.input, read: ListReader.read(fixture.input)) == fixture.needsAI)
    }

    @Test(arguments: trackTitleCases)
    fileprivate func cleansTheSharedTrackTitle(_ fixture: TrackTitleCase) {
        #expect(Array(cleanTrackTitle(fixture.input).unicodeScalars) == Array(fixture.title.unicodeScalars))
    }

    @Test func everyTuneKeepsItsLineAsWritten() {
        let read = ListReader.read("Known:\r\n  1. **Silver Spear** D / Mason's Apron \r\nReel")
        let medley = "1. **Silver Spear** D / Mason's Apron"
        #expect(read.tunes.map(\.source) == [medley, medley, "Reel"])
    }

    /// The marker of a list can be inside the link's text, and only a symbol is left without it.
    @Test(arguments: [
        ("[1. ▶](https://example.com/1)", [found("", "https://example.com/1")]),
        ("[[x] ▶](https://example.com/1)", [found("", "https://example.com/1")]),
        ("[#3 ▶](https://example.com/1)", [found("", "https://example.com/1")]),
        (
            "[1. ▶](https://example.com/1) [Lost Girl](https://example.com/2)",
            [found("", "https://example.com/1"), found("Lost Girl", "https://example.com/2")]
        ),
        ("[1. ▶](https://example.com/1) / Lost Girl", [found("Lost Girl", "https://example.com/1")]),
        (
            "[1. ▶](https://example.com/1) / Lost Girl https://example.com/2",
            [found("Lost Girl", "https://example.com/1", "https://example.com/2")]
        ),
        (
            "Lost John / [--- / Lost Girl](https://example.com/1)",
            [found("Lost John"), found("Lost Girl", "https://example.com/1")]
        ),
    ])
    func keepsALinkWhoseTextHasNoTitleLeft(_ list: String, _ expected: [FoundTune]) {
        #expect(ListReader.read(list).tunes.map { ListValues($0) } == expected.map { ListValues($0) })
    }

    /// Unicode case rules turn a dotless i into `I` and a long s into `S`, but only `a` to `z` have
    /// a case here.
    @Test(arguments: [
        ("Cluck Old Hen A m\u{131}xolydian", FoundTune(title: "Cluck Old Hen A m\u{131}xolydian")),
        ("Cluck Old Hen A \u{17F}harp", FoundTune(title: "Cluck Old Hen A \u{17F}harp")),
        ("Cluck Old Hen (H\u{131}gh Bass)", FoundTune(title: "Cluck Old Hen (H\u{131}gh Bass)")),
        ("Tune\u{17F} to learn:\nLost Girl", FoundTune(title: "Lost Girl")),
        ("Key of G \u{17F}harp:\nLost Girl", FoundTune(title: "Lost Girl")),
        (
            "[L\u{131}nk](https://example.com/1)",
            FoundTune(title: "L\u{131}nk", links: [FoundLink(url: "https://example.com/1")])
        ),
        ("Lost Girl http\u{17F}://example.com/1", FoundTune(title: "Lost Girl http\u{17F}://example.com/1")),
    ])
    func matchesOnlyASCIILettersWhenCaseDoesNotMatter(_ list: String, _ expected: FoundTune) throws {
        let tunes = ListReader.read(list).tunes
        #expect(tunes.count == 1)
        let tune = try #require(tunes.first)
        #expect(ListValues(tune) == ListValues(expected))
    }
}
