import CrosstuneAPI
import CrosstuneTestSupport
import Testing

private struct Input: Decodable, Sendable {
    let payload: String?
}

private struct Expected: Decodable, Sendable {
    let subject: String?
}

/// Reads fixtures/token-subject, which the web client's API client also reads.
@Suite struct SharedTokenSubjectCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "token-subject", platform: .apple, minimum: 6)

    @Test(arguments: cases)
    fileprivate func readsTheSubjectLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) {
        let token = sharedCase.input.payload.map(sessionToken(payload:)) ?? "header"
        #expect(SessionToken.subject(of: token) == sharedCase.expected.subject)
    }
}
