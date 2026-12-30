import AuthenticationServices
import Foundation
import Testing

@testable import CrosstuneAuth

@Test(.timeLimit(.minutes(1)), arguments: [SignUpProvider.apple, .google])
func aSessionAfterTheCallIsSignedIn(provider: SignUpProvider) async throws {
    let signUp = NativeSignUp(calls: StubClerkSignUpCalls())
    #expect(try await signUp.run(provider) == .signedIn)
}

@Test(.timeLimit(.minutes(1)), arguments: [SignUpProvider.apple, .google])
func noSessionAfterTheCallNeedsTheForm(provider: SignUpProvider) async throws {
    let signUp = NativeSignUp(calls: StubClerkSignUpCalls(sessionAfterCall: false))
    #expect(try await signUp.run(provider) == .needsForm)
}

@Test(
    .timeLimit(.minutes(1)),
    arguments: [
        (.apple, ASAuthorizationError(.canceled)),
        (.google, ASWebAuthenticationSessionError(.canceledLogin)),
        (.google, CancellationError()),
        (.google, URLError(.cancelled)),
    ] as [(SignUpProvider, any Error)])
func closingTheProvidersSheetIsCancelled(provider: SignUpProvider, error: any Error) async throws {
    let signUp = NativeSignUp(calls: StubClerkSignUpCalls(error: error, sessionAfterCall: false))
    #expect(try await signUp.run(provider) == .cancelled)
}

@Test(.timeLimit(.minutes(1))) func otherErrorsThrowRatherThanOpenTheForm() async {
    // A failed verification ends with no session, and must surface its error, not the form.
    let signUp = NativeSignUp(
        calls: StubClerkSignUpCalls(error: URLError(.notConnectedToInternet), sessionAfterCall: false))
    await #expect(throws: URLError(.notConnectedToInternet)) {
        try await signUp.run(.apple)
    }
}
