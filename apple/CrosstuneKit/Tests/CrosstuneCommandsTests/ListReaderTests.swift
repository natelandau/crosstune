import Foundation
import Testing

@testable import CrosstuneCommands

/// The cases the web client's list reader passes too, so both clients read a list the same way.
private let importFixtures = URL(filePath: #filePath)
    .deletingLastPathComponent()  // CrosstuneCommandsTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // CrosstuneKit
    .deletingLastPathComponent()  // apple
    .deletingLastPathComponent()  // repository root
    .appending(path: "fixtures/import")

private func sharedCases<Case: Decodable>(_ file: String) -> [Case] {
    (try? JSONDecoder().decode([Case].self, from: Data(contentsOf: importFixtures.appending(path: file)))) ?? []
}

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

private let listCases: [ListCase] = sharedCases("list.json")
private let needsAICases: [NeedsAICase] = sharedCases("needs-ai.json")
private let trackTitleCases: [TrackTitleCase] = sharedCases("track-titles.json")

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

struct ListReaderTests {
    @Test func findsTheSharedCases() {
        #expect(listCases.isEmpty == false)
        #expect(needsAICases.isEmpty == false)
        #expect(trackTitleCases.isEmpty == false)
    }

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
