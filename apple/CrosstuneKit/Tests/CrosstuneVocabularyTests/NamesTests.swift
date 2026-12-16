import Foundation
import Testing

@testable import CrosstuneVocabulary

/// The cases of fixtures/names, which the API and the web client pass too.
private let namesFixtureDirectory = URL(filePath: #filePath)
    .deletingLastPathComponent()  // CrosstuneVocabularyTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // CrosstuneKit
    .deletingLastPathComponent()  // apple
    .deletingLastPathComponent()  // repository root
    .appending(path: "fixtures/names")

private struct NamesCase: Decodable, CustomTestStringConvertible, Sendable {
    struct Input: Decodable, Sendable {
        let op: String
        let text: String?
        let entries: [String]?
        let limit: Int?

        enum CodingKeys: String, CodingKey { case op, value, limit }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            op = try container.decode(String.self, forKey: .op)
            limit = try container.decodeIfPresent(Int.self, forKey: .limit)
            text = try? container.decode(String.self, forKey: .value)
            entries = try? container.decode([String].self, forKey: .value)
        }
    }

    struct Expected: Decodable, Sendable {
        let names: [String]?
        let text: String?
    }

    let description: String
    let input: Input
    let expected: Expected

    var testDescription: String { description }
}

private let namesCases: [NamesCase] = {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: namesFixtureDirectory.path())) ?? []
    return files.filter { $0.hasSuffix(".json") }.sorted().compactMap { file in
        try? JSONDecoder().decode(NamesCase.self, from: Data(contentsOf: namesFixtureDirectory.appending(path: file)))
    }
}()

struct NamesTests {
    @Test func findsTheSharedFixtures() {
        #expect(namesCases.count >= 11)
    }

    @Test(arguments: namesCases)
    fileprivate func passesTheSharedCase(_ sharedCase: NamesCase) throws {
        let input = sharedCase.input
        switch input.op {
        case "tidy":
            #expect(Names.tidy(try #require(input.entries)) == sharedCase.expected.names)
        case "split":
            #expect(Names.split(input.text) == sharedCase.expected.names)
        case "text":
            #expect(
                Names.text(try #require(input.entries), limit: try #require(input.limit)) == sharedCase.expected.text)
        default:
            Issue.record("Unknown op \(input.op), expected tidy, split, or text")
        }
    }

    @Test(arguments: [
        ("Ruth Adams, Ben and Ada", ["Ruth Adams", "Ben", "Ada"]),
        ("Anderson & Brandy", ["Anderson", "Brandy"]),
        ("Ruth, , & Ben", ["Ruth", "Ben"]),
        ("Ada / Ben + Cy; Dee\nEve", ["Ada", "Ben", "Cy", "Dee", "Eve"]),
        ("Ada AND Ben\r\nCy", ["Ada", "Ben", "Cy"]),
        ("Ada & & Ben", ["Ada", "Ben"]),
        ("Ada/Ben", ["Ada/Ben"]),
        ("ada and Ada", ["ada"]),
        ("   ", []),
    ])
    func splitsOlderText(_ text: String, _ names: [String]) {
        #expect(Names.split(text) == names)
    }

    @Test func splitsNoTextToNoNames() {
        #expect(Names.split(nil) == [])
    }

    @Test func callsNamesThatFoldTheSameTheSameName() {
        #expect(Names.same("Br\u{FB}ce Molsky", " bruce molsky "))
        #expect(!Names.same("Bruce", "Bruce Molsky"))
    }

    @Test func appliesARemovalBeforeAnAddition() {
        let change = NameListChange(add: ["Rayna Gellert", "bruce"], remove: ["BRUCE"])

        #expect(Names.applying(change, to: ["Ed Haley", "Bruce"]) == ["Ed Haley", "Rayna Gellert", "bruce"])
    }

    @Test(arguments: [
        (["Bruce", "Rayna Gellert"], "Bruce", "Rayna Gellert", ["Rayna Gellert"]),
        (["Rayna Gellert", "Bruce"], "Bruce", "rayna gellert", ["Rayna Gellert"]),
        (["Ed Haley", "Bruce"], "Bruce", "Bruce Molsky", ["Ed Haley", "Bruce Molsky"]),
        (["Ed Haley"], "Bruce", "Bruce Molsky", ["Ed Haley"]),
    ])
    func replacesANameInPlaceAndKeepsOneCopy(
        _ names: [String], _ from: String, _ replacement: String, _ expected: [String]
    ) {
        #expect(Names.replacing(from, with: replacement, in: names) == expected)
    }
}
