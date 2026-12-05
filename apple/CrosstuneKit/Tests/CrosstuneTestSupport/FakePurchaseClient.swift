import CrosstuneAnalytics
import CrosstuneBilling
import CrosstuneStore

/// A store that answers with whatever a test sets and keeps every call, for a test to read back.
@MainActor public final class FakePurchaseClient: PurchaseClient {
    public var offersResult: Result<[PurchaseOffer], any Error> = .success([
        PurchaseOffer(period: .annual, price: "A$1", amount: 49.99),
        PurchaseOffer(period: .monthly, price: "M$1", amount: 4.99),
    ])
    public var purchaseResult: PurchaseResult = .completed
    public var restoreResult: RestoreResult = .restored
    public var storefront: String? = "USA"
    /// What `premiumOnDevice` answers: nil as when the store cannot be reached.
    public var devicePremium: DevicePremium?
    /// Holds `premiumOnDevice` open until `finishPremiumAnswer`.
    public var holdsPremiumAnswer = false
    private var premiumAnswer: CheckedContinuation<Void, Never>?

    public private(set) var identified: [String] = []
    public private(set) var purchased: [PurchasePeriod] = []
    public private(set) var restores = 0
    public private(set) var manageShown = 0
    public private(set) var anonymousCustomerUses = 0
    public private(set) var signOuts = 0
    private var changeContinuations: [AsyncStream<DevicePremium>.Continuation] = []

    public init() {}

    public func identify(userID: String) async {
        identified.append(userID)
    }

    public func useAnonymousCustomer() async {
        anonymousCustomerUses += 1
    }

    public func signedOut() async {
        signOuts += 1
    }

    public func premiumOnDevice() async -> DevicePremium? {
        if holdsPremiumAnswer { await withCheckedContinuation { premiumAnswer = $0 } }
        return devicePremium
    }

    public var isAnsweringPremium: Bool { premiumAnswer != nil }

    public func finishPremiumAnswer() {
        premiumAnswer?.resume()
        premiumAnswer = nil
    }

    public func customerChanges() -> AsyncStream<DevicePremium> {
        let (changes, continuation) = AsyncStream.makeStream(of: DevicePremium.self)
        changeContinuations.append(continuation)
        return changes
    }

    /// Reports `premium` to every stream from `customerChanges`, as the store reports a renewal.
    public func reportCustomerChange(_ premium: DevicePremium) {
        for continuation in changeContinuations { continuation.yield(premium) }
    }

    public func offers() async throws -> [PurchaseOffer] {
        try offersResult.get()
    }

    public func purchase(_ period: PurchasePeriod) async -> PurchaseResult {
        purchased.append(period)
        return purchaseResult
    }

    public func restore() async -> RestoreResult {
        restores += 1
        return restoreResult
    }

    public func showManageSubscriptions() async {
        manageShown += 1
    }

    public func storefrontCountryCode() async -> String? {
        storefront
    }
}
