import CrosstuneCommands
import CrosstuneTestSupport
import Testing

private struct Input: Decodable, Sendable {
    let url: String
}

private struct Expected: Decodable, Sendable, Equatable {
    let provider: String
    let providerRef: String?
    let url: String

    enum CodingKeys: String, CodingKey {
        case provider, url
        case providerRef = "provider_ref"
    }
}

/// Reads fixtures/link-detection, which the API's detection and the web client's also read.
@Suite struct SharedLinkDetectionCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "link-detection", platform: .apple, minimum: 50)

    @Test(arguments: cases)
    fileprivate func detectsAndCleansUpLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) {
        let detected = detectProvider(sharedCase.input.url)
        let cleaned = normalizeURL(
            sharedCase.input.url, provider: detected.provider, providerRef: detected.providerRef)

        #expect(
            Expected(provider: detected.provider, providerRef: detected.providerRef, url: cleaned)
                == sharedCase.expected)
    }
}
