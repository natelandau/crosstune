import CrosstuneCommands
import CrosstuneTestSupport
import Testing

private struct Place: Decodable, Sendable {
    let key: String
    let lat: Double
    let lon: Double
    let count: Int
}

private struct Input: Decodable, Sendable {
    let places: [Place]
    let level: Double
}

private struct Offset: Decodable, Sendable {
    let x: Double
    let y: Double
}

private struct Group: Decodable, Sendable {
    let members: [String]
    let lat: Double
    let lon: Double
    let count: Int
    let offset: Offset
}

private struct Expected: Decodable, Sendable {
    let groups: [Group]
    let splitLevel: Double?

    enum CodingKeys: String, CodingKey {
        case groups
        case splitLevel = "split_level"
    }
}

/// Reads fixtures/pin-groups, which the web client's map also reads.
@Suite struct SharedPinGroupCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "pin-groups", platform: .apple, minimum: 13)

    @Test(arguments: cases)
    fileprivate func groupsLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) {
        let places = sharedCase.input.places.map {
            PinInput(key: $0.key, lat: $0.lat, lon: $0.lon, count: $0.count)
        }
        let expected = sharedCase.expected

        let groups = groupPins(places, level: sharedCase.input.level)

        #expect(groups.map(\.members) == expected.groups.map(\.members))
        #expect(groups.map(\.count) == expected.groups.map(\.count))
        for (group, expectedGroup) in zip(groups, expected.groups) {
            #expect(abs(group.lat - expectedGroup.lat) < 1e-6)
            #expect(abs(group.lon - expectedGroup.lon) < 1e-6)
            #expect(abs(group.offset.x - expectedGroup.offset.x) < 1e-6)
            #expect(abs(group.offset.y - expectedGroup.offset.y) < 1e-6)
        }
        if let level = expected.splitLevel {
            #expect(splitLevel(places) == level)
        }
    }
}
