import CrosstuneCommands
import CrosstuneTestSupport
import Testing

private struct Input: Decodable, Sendable {
    let place: PlaceAddress
    let accuracyM: Int?
    let homeCountryCode: String?

    enum CodingKeys: String, CodingKey {
        case place
        case accuracyM = "accuracy_m"
        case homeCountryCode = "home_country_code"
    }
}

private struct Expected: Decodable, Sendable, Equatable {
    let recordingName: String?
    let pinAddress: String?
    let pinName: String?

    enum CodingKeys: String, CodingKey {
        case recordingName = "recording_name"
        case pinAddress = "pin_address"
        case pinName = "pin_name"
    }
}

/// Reads fixtures/place-names, which the API's place naming also reads.
@Suite struct SharedPlaceNameCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "place-names", platform: .apple, minimum: 28)

    @Test(arguments: cases)
    fileprivate func namesAPlaceLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) {
        let input = sharedCase.input
        let address = PlaceNames.reverseAddress(input.place, homeCountryCode: input.homeCountryCode)

        #expect(
            Expected(
                recordingName: PlaceNames.automatic(input.place, accuracyM: input.accuracyM), pinAddress: address,
                pinName: PlaceNames.reverseName(input.place, address: address)) == sharedCase.expected)
    }
}
