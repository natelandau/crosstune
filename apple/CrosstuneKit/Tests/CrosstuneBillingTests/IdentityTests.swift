import CrosstuneAnalytics
import CrosstuneStore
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
    private(set) var calls: [Call] = []
    private(set) var isConfigured: Bool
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
        appUserID = newAnonymousID()
    }

    func premium() async throws -> DevicePremium {
        calls.append(.premium(as: appUserID))
        return premiumAnswer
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

@MainActor @Test func theFirstIdentifyConfiguresWithTheUsersID() async {
    let identity = FakeIdentity()
    await RevenueCatPurchases(apiKey: "key", identity: identity).identify(userID: "user_a")
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a")])
}

@MainActor @Test func theSameIDAgainDoesNothing() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    await client.identify(userID: "user_a")
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a")])
}

@MainActor @Test func aDifferentIDLogsIn() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    await client.identify(userID: "user_b")
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a"), .logIn("user_b")])
}

@MainActor @Test func anIDIsTrimmedTheWayRevenueCatTrimsIt() async {
    let identity = FakeIdentity()
    await RevenueCatPurchases(apiKey: "key", identity: identity).identify(userID: " user_a\n")
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a")])
}

@MainActor @Test(arguments: ["", "   ", "\n\t"])
func aBlankIDNeverConfigures(_ userID: String) async {
    let identity = FakeIdentity()
    await RevenueCatPurchases(apiKey: "key", identity: identity).identify(userID: userID)
    #expect(identity.calls.isEmpty)
}

@MainActor @Test(arguments: ["", "   "])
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

@MainActor @Test func aPurchaseBeforeAnyIdentifyFailsWithoutTheStore() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    #expect(await client.purchase(.annual) == .failed)
    #expect(await client.restore() == .failed)
    #expect(identity.calls.isEmpty)
}

@MainActor @Test func aPurchaseFailsWithoutTheStoreWhenLogInLeftTheOldAccount() async {
    let identity = FakeIdentity(appUserID: "user_a")
    identity.logInSucceeds = false
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_b")
    #expect(await client.purchase(.annual) == .failed)
    #expect(await client.restore() == .failed)
    #expect(identity.appUserID == "user_a")
}

private struct FakePackage: StorePackage {}

@MainActor @Test(arguments: [FakeIdentity.Call.restore(as: "user_a"), .purchase(as: "user_a")])
private func aStoreCallLandsOnTheAccountThatStartedItThroughAnAccountSwitch(_ call: FakeIdentity.Call) async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    let storeCall = Task {
        if case .restore = call { _ = await client.restore() } else { _ = await client.purchase(.annual) }
    }
    while !identity.isInStoreCall { await Task.yield() }

    let signIn = Task { await client.identify(userID: "user_b") }
    for _ in 0..<20 { await Task.yield() }
    identity.finishStoreCall()

    await storeCall.value
    await signIn.value
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a"), call, .logIn("user_b")])
}

@MainActor @Test func theAnonymousCustomerConfiguresWithNoID() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.useAnonymousCustomer()
    let purchase = Task { await client.purchase(.annual) }
    while !identity.isInStoreCall { await Task.yield() }
    identity.finishStoreCall()
    #expect(await purchase.value == .completed)
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: nil), .purchase(as: "$RCAnonymousID:1")])
}

/// Configured with no ID, RevenueCat resumes the account it held before a relaunch, which a purchase
/// without an account must never land on.
@MainActor @Test func theAnonymousCustomerLeavesAnAccountRevenueCatResumed() async {
    let identity = FakeIdentity()
    identity.resumedUserID = "user_a"
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.useAnonymousCustomer()
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: nil), .logOut])
    #expect(identity.isAnonymous)
}

@MainActor @Test func aSignInAfterTheAnonymousCustomerLogsIn() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.useAnonymousCustomer()
    await client.identify(userID: "user_a")
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: nil), .logIn("user_a")])
}

@MainActor @Test func aSignOutLogsOutAndSellsToNoOne() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    await client.signedOut()
    #expect(await client.purchase(.annual) == .failed)
    #expect(await client.premiumOnDevice() == nil)
    #expect(identity.calls == [.configure(apiKey: "key", appUserID: "user_a"), .logOut])
}

@MainActor @Test func onlyTheAnonymousCustomerReportsPremiumOnTheDevice() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.identify(userID: "user_a")
    #expect(await client.premiumOnDevice() == nil)

    await client.useAnonymousCustomer()
    #expect(await client.premiumOnDevice() == identity.premiumAnswer)
    #expect(identity.calls.last == .premium(as: "$RCAnonymousID:1"))
}

@MainActor @Test func customerChangesEndOnceAnAccountSignsIn() async {
    let identity = FakeIdentity()
    let client = RevenueCatPurchases(apiKey: "key", identity: identity)
    await client.useAnonymousCustomer()
    let renewed = DevicePremium(active: true, expiresAt: nil, checkedAt: Date(timeIntervalSince1970: 1))
    let accounts = DevicePremium(active: false, expiresAt: nil, checkedAt: Date(timeIntervalSince1970: 2))
    let received = Task {
        var received: [DevicePremium] = []
        for await premium in client.customerChanges() { received.append(premium) }
        return received
    }
    while !identity.isWatchingPremium { await Task.yield() }
    identity.reportPremium(renewed)
    for _ in 0..<20 { await Task.yield() }

    await client.identify(userID: "user_a")
    identity.reportPremium(accounts)
    #expect(await received.value == [renewed])
}
