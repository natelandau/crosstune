import Foundation
import Testing

@testable import CrosstuneCommands

/// The cases the web stats module passes too, so both clients show the same page.
private let fixturesRoot = URL(filePath: #filePath)
    .deletingLastPathComponent()  // CrosstuneCommandsTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // CrosstuneKit
    .deletingLastPathComponent()  // apple
    .deletingLastPathComponent()  // repository root
    .appending(path: "fixtures", directoryHint: .isDirectory)

private let fixtureDirectory = fixturesRoot.appending(path: "stats", directoryHint: .isDirectory)
private let periodFixtureDirectory = fixturesRoot.appending(path: "stats-period", directoryHint: .isDirectory)

private func jsonNames(in directory: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? [])
        .filter { $0.hasSuffix(".json") }
        .sorted()
}

private let fixtureNames = jsonNames(in: fixtureDirectory)
private let periodFixtureNames = jsonNames(in: periodFixtureDirectory)

private struct Fixture: Decodable {
    let input: StatsInput
    let expected: Stats
}

struct ComputeStatsTests {
    @Test func findsTheSharedFixtures() {
        #expect(fixtureNames.count >= 14)
    }

    @Test(arguments: fixtureNames)
    func matchesTheSharedFixture(_ name: String) throws {
        let data = try Data(contentsOf: fixtureDirectory.appending(path: name))
        let fixture = try JSONDecoder().decode(Fixture.self, from: data)
        let stats = computeStats(fixture.input)
        #expect(stats == fixture.expected)
        // String equality is canonical equivalence, which would pass an NFD value where the fixture
        // holds NFC; the encoded bytes keep them apart.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try encoder.encode(stats) == encoder.encode(fixture.expected))
    }
}

private struct PeriodFixture: Decodable {
    struct Case: Decodable {
        let period: Period
        let expected: PeriodStats
    }

    let input: StatsInput
    let overview: StatsOverview
    let periods: [Case]
}

/// The cases of fixtures/stats-period, which the web module passes too.
struct PeriodStatsTests {
    @Test func findsTheSharedFixtures() {
        #expect(periodFixtureNames.count >= 28)
    }

    @Test(arguments: periodFixtureNames)
    func matchesTheSharedFixture(_ name: String) throws {
        let data = try Data(contentsOf: periodFixtureDirectory.appending(path: name))
        let fixture = try JSONDecoder().decode(PeriodFixture.self, from: data)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let overview = computeStatsOverview(fixture.input)
        #expect(overview == fixture.overview)
        let rawExpected = try rawExpectedCases(data)
        #expect(rawExpected.count == fixture.periods.count)
        for (periodCase, rawCase) in zip(fixture.periods, rawExpected) {
            let stats = computePeriodStats(fixture.input, period: periodCase.period)
            #expect(stats == periodCase.expected, "\(periodCase.period)")
            #expect(try encoder.encode(stats) == encoder.encode(periodCase.expected), "\(periodCase.period)")
            // Decoding drops keys the Swift types lack, so only the fixture's own JSON shows a missing field.
            let encoded = try JSONSerialization.jsonObject(with: encoder.encode(stats))
            #expect(withoutNulls(encoded) as? NSDictionary == rawCase, "\(periodCase.period)")
        }
    }

    /// Each case's `expected` object as plain JSON, nulls removed: a nil key may be omitted or null.
    private func rawExpectedCases(_ data: Data) throws -> [NSDictionary] {
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let periods = root?["periods"] as? [[String: Any]] ?? []
        return periods.compactMap { withoutNulls($0["expected"] as Any) as? NSDictionary }
    }

    private func withoutNulls(_ value: Any) -> Any {
        switch value {
        case let object as [String: Any]:
            object.filter { !($0.value is NSNull) }.mapValues(withoutNulls) as NSDictionary
        case let array as [Any]:
            array.map(withoutNulls) as NSArray
        default:
            value
        }
    }

    // All time covers every live recording, so its total must equal the whole-catalog one.
    @Test(arguments: periodFixtureNames)
    func allTimeRecordsWhatTheWholeCatalogDoes(_ name: String) throws {
        let data = try Data(contentsOf: periodFixtureDirectory.appending(path: name))
        let fixture = try JSONDecoder().decode(PeriodFixture.self, from: data)
        let stats = computeStats(fixture.input)
        for periodCase in fixture.periods where periodCase.period == .allTime {
            #expect(stats.recorded == periodCase.expected.recorded)
            #expect(stats.equivalence == periodCase.expected.equivalence)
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
        ("   ", []),
    ])
    func readsPlayerNames(_ text: String, _ names: [String]) {
        #expect(playerNames(text) == names)
    }
}

struct FormatRecordedTests {
    @Test(arguments: [
        (0, "0 min"),
        (59_999, "0 min"),
        (720_000, "12 min"),
        (33_120_000, "9 h 12 min"),
    ])
    func formats(_ ms: Int, _ text: String) {
        #expect(formatRecorded(ms) == text)
    }
}

struct EquivalenceTextTests {
    @Test func everyEquivalenceHasItsText() {
        for entry in equivalences {
            #expect(
                equivalenceText(Stats.Equivalence(id: entry.id, n: 2), tuneTitle: "Sally Ann").hasPrefix("About 2 "))
        }
    }

    @Test(arguments: [
        (Stats.Equivalence(id: .tune, n: 140, tuneID: "t1"), "About 140 times through Soldier's Joy"),
        (Stats.Equivalence(id: .tune, n: 1, tuneID: "t1"), "About 1 time through Soldier's Joy"),
        (Stats.Equivalence(id: .lpSide, n: 3), "About 3 sides of an LP"),
        (Stats.Equivalence(id: .lpSide, n: 1), "About 1 side of an LP"),
        (Stats.Equivalence(id: .bostonDublin, n: 1_200), "About 1,200 flights from Boston to Dublin"),
        (Stats.Equivalence(id: .workWeek, n: 2), "About 2 working weeks"),
        (Stats.Equivalence(id: .crossCountry, n: 1), "About 1 drive from New York to Los Angeles"),
    ])
    func reads(_ equivalence: Stats.Equivalence, _ text: String) {
        #expect(equivalenceText(equivalence, tuneTitle: "Soldier's Joy") == text)
    }
}
