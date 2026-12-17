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
            if let single = try? container.decode(String.self, forKey: .value) {
                (text, entries) = (single, nil)
            } else {
                (text, entries) = (nil, try container.decode([String].self, forKey: .value))
            }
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

private let namesFixtureFiles: [String] = {
    do {
        return try FileManager.default.contentsOfDirectory(atPath: namesFixtureDirectory.path())
            .filter { $0.hasSuffix(".json") }.sorted()
    } catch {
        fatalError("Cannot list \(namesFixtureDirectory.path()), expected the fixtures/names folder: \(error)")
    }
}()

/// Traps on a missing folder or a case that does not decode, so a bad fixture fails the suite.
private let namesCases: [NamesCase] = namesFixtureFiles.map { file in
    do {
        let data = try Data(contentsOf: namesFixtureDirectory.appending(path: file))
        return try JSONDecoder().decode(NamesCase.self, from: data)
    } catch {
        fatalError("Cannot decode fixtures/names/\(file), expected a case with input and expected: \(error)")
    }
}

struct NamesTests {
    @Test func findsTheSharedFixtures() {
        #expect(namesCases.count == namesFixtureFiles.count)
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

    /// A name that folds to nothing, such as a lone combining mark, is blank.
    @Test(
        arguments: [
            (["\u{0301}"], []),
            (["  \u{0301} ", "Ann"], ["Ann"]),
            (["Ann, \u{0301}\u{0300}"], ["Ann"]),
        ] as [([String], [String])])
    func dropsANameThatFoldsToNothing(_ entries: [String], _ names: [String]) {
        #expect(Names.tidy(entries) == names)
        #expect(Names.split(entries.joined(separator: ",")) == names)
    }

    @Test func splitsNoTextToNoNames() {
        #expect(Names.split(nil) == [])
    }

    @Test func measuresTheTextLimitInCodePoints() {
        // "Ann, \u{1F3BB} Bo" is 9 code points but 10 UTF-16 code units.
        #expect(Names.text(["Ann", "\u{1F3BB} Bo"], limit: 9) == "Ann, \u{1F3BB} Bo")
        #expect(Names.text(["Ann", "\u{1F3BB} Bo"], limit: 8) == "Ann")
    }

    @Test func callsNamesThatFoldTheSameTheSameName() {
        #expect(Names.same("Br\u{FB}ce Molsky", " bruce molsky "))
        #expect(!Names.same("Bruce", "Bruce Molsky"))
    }

    @Test(arguments: [
        // A removal by the same name, then the additions appended and tidied.
        (["Ada", "Ben"], ["ADA"], ["Cy, Dee", "ben"], ["Ben", "Cy", "Dee"]),
        // A removed name that an added one folds the same as is a respelling, in place.
        (["tommy jarrell", "Ben"], ["tommy jarrell"], ["Tommy Jarrell", "Cy"], ["Tommy Jarrell", "Ben", "Cy"]),
    ])
    func appliesARemovalBeforeAnAddition(
        _ names: [String], _ remove: [String], _ add: [String], _ expected: [String]
    ) {
        #expect(Names.applying(NameListChange(add: add, remove: remove), to: names) == expected)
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
