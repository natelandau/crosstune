import CrosstuneAnalytics
import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneBilling

/// RevenueCat's identity as the tests set it. Nothing here touches the SDK, so a client that reached
/// the store in a test would crash on the unconfigured `Purchases.shared`.
@MainActor private final class FakeIdentity: PurchasesIdentity {
    enum Call: Equatable {
        case configure(apiKey: String, appUserID: String?)
        case logIn(String)
        case logOut
        /// The user whose Premium was asked for.
        case premium(as: String?)
        /// The user a restore attached the device's purchases to.
        case restore(as: String?)
        /// The user a purchase landed on.
        case purchase(as: String?)
    }

    static let anonymousPrefix = "$RCAnonymousID:"

    var appUserID: String?
    /// The user RevenueCat resumes when configured with no ID, as it does after a relaunch.
    var resumedUserID: String?
    /// Whether `logIn` switches the user, or fails and leaves it in place.
    var logInSucceeds = true
    var premiumAnswer = DevicePremium(active: true, expiresAt: nil, checkedAt: Date(timeIntervalSince1970: 0))
    /// Whether `logOut` throws and leaves the user in place, as it does offline.
    var logOutFails = false
    /// Holds `logOut` open until `finishLogOut`.
    var holdsLogOut = false
    /// Holds `premium` open until `finishPremium`.
    var holdsPremium = false
    private(set) var calls: [Call] = []
    private(set) var isConfigured: Bool
    private var logOutCall: CheckedContinuation<Void, Never>?
    private var premiumCall: CheckedContinuation<Void, Never>?
    private var anonymousCount = 0
    private var premiumContinuations: [AsyncStream<DevicePremium>.Continuation] = []
    /// Holds a restore or purchase open until `finishStoreCall`.
    private var storeCall: CheckedContinuation<Void, Never>?

    init(appUserID: String? = nil) {
        self.appUserID = appUserID
        isConfigured = appUserID != nil
    }

    var isAnonymous: Bool { appUserID?.hasPrefix(Self.anonymousPrefix) ?? false }

    func configure(apiKey: String, appUserID: String?) {
        calls.append(.configure(apiKey: apiKey, appUserID: appUserID))
        isConfigured = true
        self.appUserID = appUserID ?? resumedUserID ?? newAnonymousID()
    }

    func logIn(_ appUserID: String) async {
        calls.append(.logIn(appUserID))
        if logInSucceeds { self.appUserID = appUserID }
    }

    func logOut() async throws {
        calls.append(.logOut)
        if holdsLogOut { await withCheckedContinuation { logOutCall = $0 } }
        if logOutFails { throw LogOutFailed() }
        appUserID = newAnonymousID()
    }

    var isInLogOut: Bool { logOutCall != nil }

    func finishLogOut() {
        logOutCall?.resume()
        logOutCall = nil
    }

    func premium() async throws -> DevicePremium {
        calls.append(.premium(as: appUserID))
        if holdsPremium { await withCheckedContinuation { premiumCall = $0 } }
        return premiumAnswer
    }

    var isInPremium: Bool { premiumCall != nil }

    func finishPremium() {
        premiumCall?.resume()
        premiumCall = nil
    }

    func premiumChanges() -> AsyncStream<DevicePremium> {
        let (changes, continuation) = AsyncStream.makeStream(of: DevicePremium.self)
        premiumContinuations.append(continuation)
        return changes
    }

    var isWatchingPremium: Bool { !premiumContinuations.isEmpty }

    /// Reports `premium` to every stream from `premiumChanges`, as RevenueCat reports a new answer.
    func reportPremium(_ premium: DevicePremium) {
        for continuation in premiumContinuations { continuation.yield(premium) }
    }

    private func newAnonymousID() -> String {
        anonymousCount += 1
        return "\(Self.anonymousPrefix)\(anonymousCount)"
    }

    var isInStoreCall: Bool { storeCall != nil }

    func restorePurchases() async throws -> Set<String> {
        await withCheckedContinuation { storeCall = $0 }
        calls.append(.restore(as: appUserID))
        return ["premium"]
    }

    func package(for period: PurchasePeriod) async throws -> (any StorePackage)? {
        FakePackage()
    }

    func purchase(_ package: any StorePackage) async throws -> Bool {
        await withCheckedContinuation { storeCall = $0 }
        calls.append(.purchase(as: appUserID))
        return true
    }

    func finishStoreCall() {
        storeCall?.resume()
        storeCall = nil
    }
}

@MainActor @Test(.timeLimit(.minutes(1))) func theFirstIdentifyConfiguresWithTheUsersID() async {
    let identity = FakeIdentity()
    await RevenueCatPurchases(apiKey: "key", identity: identity).identify(userID: "user_a")
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a")])
}

@MainActor @Test(.timeLimit(.minutes(1))) func theSameIDAgainDoesNothing() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    await client.identify(userID: "user_a")
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a")])
}

@MainActor @Test(.timeLimit(.minutes(1))) func aDifferentIDLogsIn() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    await client.identify(userID: "user_b")
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a"), .logIn("user_b")])
}

@MainActor @Test(.timeLimit(.minutes(1))) func anIDIsTrimmedTheWayRevenueCatTrimsIt() async {
    let identity = FakeIdentity()
    await RevenueCatPurchases(apiKey: "key", identity: identity).identify(userID: " user_a\n")
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a")])
}

@MainActor @Test(.timeLimit(.minutes(1)), arguments: ["", "   ", "\n\t"])
func aBlankIDNeverConfigures(_ userID: String) async {
    let identity = FakeIdentity()
    await RevenueCatPurchases(apiKey: "key", identity: identity).identify(userID: userID)
    #expect(identity.calls.isEmpty)
}

@MainActor @Test(.timeLimit(.minutes(1)), arguments: ["", "   "])
func aBlankIDAfterARealOneLeavesNoAccountToSellTo(_ blank: String) async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    await client.identify(userID: blank)
    #expect(await client.purchase(.annual) == .failed)
    #expect(await client.restore() == .failed)
    await #expect(throws: (any Error).self) { try await client.offers() }
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a")])
}

@MainActor @Test(.timeLimit(.minutes(1))) func aPurchaseBeforeAnyIdentifyFailsWithoutTheStore() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    #expect(await client.purchase(.annual) == .failed)
    #expect(await client.restore() == .failed)
    #expect(identity.calls.isEmpty)
}

@MainActor @Test(.timeLimit(.minutes(1))) func aPurchaseFailsWithoutTheStoreWhenLogInLeftTheOldAccount() async {
    let identity = FakeIdentity(appUserID: "user_a")
    identity.logInSucceeds = false
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_b")
    #expect(await client.purchase(.annual) == .failed)
    #expect(await client.restore() == .failed)
    #expect(identity.appUserID == "user_a")
}

private struct FakePackage: StorePackage {}

private struct LogOutFailed: Error {}

@MainActor
@Test(.timeLimit(.minutes(1)), arguments: [FakeIdentity.Call.restore(as: "user_a"), .purchase(as: "user_a")])
private func aStoreCallLandsOnTheAccountThatStartedItThroughAnAccountSwitch(_ call: FakeIdentity.Call) async throws {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    // Each runs until it waits, so the store call is held and the sign-in waits behind it.
    let storeCall = Task.immediate {
        if case .restore = call { _ = await client.restore() } else { _ = await client.purchase(.annual) }
    }
    try #require(identity.isInStoreCall)
    let signIn = Task.immediate { await client.identify(userID: "user_b") }
    #expect(identity.calls.last == .configure(apiKey: "key", appUserID: "user_a"))
    identity.finishStoreCall()

    await storeCall.value
    await signIn.value
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a"), call, .logIn("user_b")])
}

@MainActor @Test(.timeLimit(.minutes(1))) func theAnonymousCustomerConfiguresWithNoID() async throws {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.useAnonymousCustomer()
    let purchase = Task { await client.purchase(.annual) }
    try await eventually { identity.isInStoreCall }
    identity.finishStoreCall()
    #expect(await purchase.value == .completed)
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: nil), .purchase(as: "$RCAnonymousID:1")])
}

/// Configured with no ID, RevenueCat resumes the account it held before a relaunch, which a purchase
/// without an account must never land on.
@MainActor @Test(.timeLimit(.minutes(1))) func theAnonymousCustomerLeavesAnAccountRevenueCatResumed() async {
    let identity = FakeIdentity()
    identity.resumedUserID = "user_a"
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.useAnonymousCustomer()
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: nil), .logOut])
    #expect(identity.isAnonymous)
}

@MainActor @Test(.timeLimit(.minutes(1))) func aSignInAfterTheAnonymousCustomerLogsIn() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.useAnonymousCustomer()
    await client.identify(userID: "user_a")
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: nil), .logIn("user_a")])
}

@MainActor @Test(.timeLimit(.minutes(1))) func aSignOutLogsOutAndSellsToNoOne() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    await client.signedOut()
    #expect(await client.purchase(.annual) == .failed)
    #expect(await client.premiumOnDevice() == nil)
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a"), .logOut])
}

@MainActor @Test(.timeLimit(.minutes(1))) func onlyTheAnonymousCustomerReportsPremiumOnTheDevice() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    #expect(await client.premiumOnDevice() == nil)

    await client.useAnonymousCustomer()
    #expect(await client.premiumOnDevice() == identity.premiumAnswer)
    #expect(identity.calls.last == .premium(as: "$RCAnonymousID:1"))
}

@MainActor @Test(.timeLimit(.minutes(1))) func customerChangesEndOnceAnAccountSignsIn() async throws {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.useAnonymousCustomer()
    let renewed = DevicePremium(active: true, expiresAt: nil, checkedAt: Date(timeIntervalSince1970: 1))
    let accounts = DevicePremium(active: false, expiresAt: nil, checkedAt: Date(timeIntervalSince1970: 2))
    var changes = client.customerChanges().makeAsyncIterator()
    try await eventually { identity.isWatchingPremium }
    identity.reportPremium(renewed)
    #expect(await changes.next() == renewed)

    await client.identify(userID: "user_a")
    identity.reportPremium(accounts)
    #expect(await changes.next() == nil)
}

@MainActor @Test(.timeLimit(.minutes(1))) func aSignInWhileRevenueCatAnswersReportsNoDevicePremium() async throws {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.useAnonymousCustomer()
    identity.holdsPremium = true
    let answer = Task { await client.premiumOnDevice() }
    try await eventually { identity.isInPremium }

    await client.identify(userID: "user_a")
    identity.finishPremium()

    #expect(await answer.value == nil)
}

/// RevenueCat switches customer only when `logOut` ends, so a sign-in and a purchase started while
/// it runs wait for it, and the purchase lands on the account.
@MainActor @Test(.timeLimit(.minutes(1))) func aPurchaseDuringALogOutLandsOnTheAccountThatSignedIn() async throws {
    let identity = FakeIdentity()
    identity.resumedUserID = "user_a"
    identity.holdsLogOut = true
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    let anonymous = Task { await client.useAnonymousCustomer() }
    try await eventually { identity.isInLogOut }

    // Each runs until it waits for the log-out, so the sign-in names the account before the
    // purchase starts.
    let signIn = Task.immediate { await client.identify(userID: "user_a") }
    let purchase = Task.immediate { await client.purchase(.annual) }
    identity.finishLogOut()
    try await eventually { identity.isInStoreCall }
    identity.finishStoreCall()

    await anonymous.value
    await signIn.value
    #expect(await purchase.value == .completed)
    #expect(
        identity.calls == [
            .configure(apiKey: "key", appUserID: nil), .logOut, .logIn("user_a"), .purchase(as: "user_a"),
        ])
}

@MainActor @Test(.timeLimit(.minutes(1)))
func customerChangesTryTheAnonymousCustomerAgainAfterAFailedSwitch() async throws {
    let identity = FakeIdentity()
    identity.resumedUserID = "user_a"
    identity.logOutFails = true
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.useAnonymousCustomer()
    #expect(identity.appUserID == "user_a")

    let accounts = DevicePremium(active: true, expiresAt: nil, checkedAt: Date(timeIntervalSince1970: 1))
    let anonymous = DevicePremium(active: false, expiresAt: nil, checkedAt: Date(timeIntervalSince1970: 2))
    let first = Task {
        var changes = client.customerChanges().makeAsyncIterator()
        return await changes.next()
    }
    try await eventually { identity.isWatchingPremium }
    identity.logOutFails = false
    identity.reportPremium(accounts)
    try await eventually { identity.isAnonymous }
    identity.reportPremium(anonymous)

    #expect(await first.value == anonymous)
}
