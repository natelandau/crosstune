import CrosstuneAnalytics
import CrosstuneBilling
import CrosstuneStore
@_spi(Testing) import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneAuth
@testable import CrosstuneUI

@MainActor
@Suite struct AfterPurchaseOfferTests {
    private let client = FakePurchaseClient()
    private let sink = RecordingAnalyticsSink()

    private func model(deviceStore: CrosstuneStore?) -> PurchaseModel {
        PurchaseModel(client: client, refresh: {}, sync: {}, analytics: sink.client, deviceStore: deviceStore)
    }

    @Test func afterPurchaseOfferShowsOnce() async throws {
        let root = TemporaryRoot()
        let store = try root.open(CrosstuneStore.deviceStoreID)
        client.devicePremium = DevicePremium(active: true, expiresAt: nil, checkedAt: Date())
        let model = model(deviceStore: store)

        await model.buy(from: .planGroup)
        #expect(model.accountOfferDue)
        model.accountOfferPresented()
        #expect(model.accountOfferDue == false)

        // A later purchase on the same device, as after a lapse, never offers again.
        await model.buy(from: .planGroup)
        #expect(model.accountOfferDue == false)
        #expect(try await store.meta(.afterPurchaseOfferShown, as: Bool.self) == true)
    }

    @Test func aPurchaseOnAnAccountOffersNothing() async throws {
        let model = model(deviceStore: nil)
        await model.buy(from: .planGroup)
        #expect(model.line == .subscribed)
        #expect(model.accountOfferDue == false)
    }
}

/// Replaces Clerk with an Apple flow that holds until `finish()`, as Apple's sheet stays up
/// until the person acts.
private final class SuspendingClerkCalls: ClerkSignUpCalls, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?
    private var calls = 0

    var callCount: Int { lock.withLock { calls } }

    func apple() async throws {
        await withCheckedContinuation { continuation in
            let started = lock.withLock {
                calls += 1
                self.continuation = continuation
                return self.started
            }
            started?.resume()
        }
    }

    func google() async throws { try await apple() }
    var hasSession: Bool { get async { true } }

    /// Returns once `apple()` is waiting.
    func waitForCall() async {
        await withCheckedContinuation { started in
            let waiting = lock.withLock {
                if continuation != nil { return true }
                self.started = started
                return false
            }
            if waiting { started.resume() }
        }
    }

    func finish() {
        lock.withLock { continuation }?.resume()
    }
}

@MainActor
@Suite struct SignUpFlowTests {
    @MainActor final class Taps {
        var buttons: [SignUpButton] = []
    }

    private let taps = Taps()

    private func flow(_ calls: some ClerkSignUpCalls = StubClerkSignUpCalls()) -> SignUpFlow {
        let flow = SignUpFlow(signUp: NativeSignUp(calls: calls))
        let taps = taps
        flow.started = { taps.buttons.append($0) }
        return flow
    }

    @Test func threeEqualButtonsAppleFirst() {
        #expect(
            SignUpButton.allCases.map(\.label) == [
                SignUpButton.signUpWithApple, SignUpButton.signUpWithGoogle, SignUpButton.signUpWithEmail,
            ])
        #expect(SignUpButton.allCases.map(\.method) == [.apple, .google, .email])
    }

    @Test func appleAndGoogleRowsCarryTheirMarksAndEmailNone() {
        #expect(SignUpButton.allCases.map(\.mark) == [.symbol("apple.logo"), .asset(.googleG), nil])
    }

    @Test func everySignUpTitleStacksAfterSignUp() {
        #expect(
            SignUpButton.allCases.map { SignUpButton.stackedLabel($0.label) } == [
                "Sign up\nwith Apple", "Sign up\nwith Google", "Sign up\nwith email",
            ])
        #expect(SignUpButton.stackedLabel("Done") == "Done")
    }

    @Test func aTapReportsItsButton() async {
        let flow = flow()
        await flow.signUp(with: .google)
        #expect(taps.buttons == [.google])
    }

    @Test func emailOpensClerksSignUp() async {
        let flow = flow()
        await flow.signUp(with: .email)
        #expect(flow.authMode == .signUp)
    }

    @Test func needsFormOpensClerksSignInOrUp() async {
        let flow = flow(StubClerkSignUpCalls(sessionAfterCall: false))
        await flow.signUp(with: .apple)
        #expect(flow.authMode == .signIn)
        #expect(flow.failure == nil)
    }

    @Test func aSecondTapWhileASignUpRunsDoesNothing() async {
        let calls = SuspendingClerkCalls()
        let flow = flow(calls)

        let first = Task { await flow.signUp(with: .apple) }
        await calls.waitForCall()
        #expect(flow.signingUp == .apple)

        await flow.signUp(with: .google)
        await flow.signUp(with: .email)
        #expect(taps.buttons == [.apple])
        #expect(calls.callCount == 1)
        #expect(flow.authMode == nil)

        calls.finish()
        await first.value
        #expect(flow.signingUp == nil)
    }

    @Test func signedInOrCancelledPresentsNothing() async {
        for calls in [
            StubClerkSignUpCalls(sessionAfterCall: true),
            StubClerkSignUpCalls(error: CancellationError(), sessionAfterCall: false),
        ] {
            let flow = flow(calls)
            await flow.signUp(with: .google)
            #expect(flow.authMode == nil)
            #expect(flow.failure == nil)
        }
    }

    @Test func anErrorShowsUntilTheNextTap() async {
        let error = URLError(.notConnectedToInternet)
        let flow = flow(StubClerkSignUpCalls(error: error, sessionAfterCall: false))
        await flow.signUp(with: .apple)
        #expect(flow.failure == failureMessage(error))
        #expect(flow.authMode == nil)

        await flow.signUp(with: .email)
        #expect(flow.failure == nil)
    }
}
