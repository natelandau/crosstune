import CrosstuneAnalytics
import CrosstuneDiagnostics
import CrosstuneStore
import Foundation
import RevenueCat
import StoreKit

#if canImport(AppKit)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

/// The App Store through RevenueCat, signed in as the Clerk user, or as RevenueCat's anonymous
/// customer on a device with no account.
///
/// RevenueCat is configured only once the app names a customer. A purchase lands on whichever
/// customer RevenueCat holds, so every store call first switches RevenueCat to the one named.
@MainActor public final class RevenueCatPurchases: PurchaseClient {
    /// The RevenueCat customer that purchases and restores land on.
    private enum Customer: Equatable {
        /// The signed-in account's, by its Clerk user ID.
        case account(String)
        /// RevenueCat's anonymous customer, which RevenueCat merges into an account at sign-in.
        case anonymous

        /// The ID RevenueCat is configured with, nil for the anonymous customer.
        var appUserID: String? {
            if case .account(let userID) = self { userID } else { nil }
        }
    }

    fileprivate static let premiumEntitlement = "premium"
    /// Apple's subscription settings, for wherever the system sheet is not to hand.
    nonisolated public static let appleSubscriptionsURL = URL(string: "https://apps.apple.com/account/subscriptions")!

    private let apiKey: String
    private let identity: any PurchasesIdentity
    private let diagnostics: DiagnosticsClient
    private var customer: Customer?
    /// The `logIn` or `logOut` under way. RevenueCat changes customer only when it ends, so every
    /// store call waits for it before judging which customer RevenueCat holds.
    private var customerSwitch: Task<Void, Never>?
    /// Purchases and restores in flight, each holding the logged-in account until it ends.
    private var accountHolds = 0
    private var holdWaiters: [CheckedContinuation<Void, Never>] = []

    public convenience init(apiKey: String, diagnostics: DiagnosticsClient = .noop) {
        self.init(apiKey: apiKey, identity: RevenueCatIdentity(), diagnostics: diagnostics)
    }

    init(apiKey: String, identity: any PurchasesIdentity, diagnostics: DiagnosticsClient = .noop) {
        self.apiKey = apiKey
        self.identity = identity
        self.diagnostics = diagnostics
    }

    public func identify(userID: String) async {
        // RevenueCat trims IDs and treats a blank one as none, which would mean an anonymous ID.
        // A blank ID forgets the user, so nothing sells on the previous account.
        let userID = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !userID.isEmpty else {
            customer = nil
            return
        }
        customer = .account(userID)
        _ = await switchToCustomer()
    }

    public func useAnonymousCustomer() async {
        customer = .anonymous
        _ = await switchToCustomer()
    }

    public func signedOut() async {
        customer = nil
        guard identity.isConfigured else { return }
        while true {
            if let customerSwitch {
                await customerSwitch.value
                continue
            }
            // A purchase or restore in flight finishes on the account that started it.
            if accountHolds > 0 {
                await withCheckedContinuation { holdWaiters.append($0) }
                continue
            }
            guard customer == nil, !identity.isAnonymous else { return }
            await runSwitch(to: .anonymous)
            return
        }
    }

    public func premiumOnDevice() async -> DevicePremium? {
        guard customer == .anonymous, await switchToCustomer() else { return nil }
        let premium: DevicePremium
        do {
            premium = try await identity.premium()
        } catch {
            if !isOffline(errorCode(of: error)) { diagnostics.report(error, area: .purchase) }
            return nil
        }
        // A sign-in while RevenueCat answered would make this the account's Premium.
        return holdsAnonymousCustomer ? premium : nil
    }

    public func customerChanges() -> AsyncStream<DevicePremium> {
        let (changes, continuation) = AsyncStream.makeStream(of: DevicePremium.self)
        let task = Task { [weak self] in
            defer { continuation.finish() }
            guard let self, customer == .anonymous else { return }
            // A failed switch, such as offline, still configures, so the stream starts and the
            // switch is tried again at the next answer.
            _ = await switchToCustomer()
            guard identity.isConfigured else { return }
            for await premium in identity.premiumChanges() {
                guard customer == .anonymous else { return }
                // RevenueCat reports every customer it holds, such as an account it resumed.
                if holdsAnonymousCustomer {
                    continuation.yield(premium)
                } else {
                    _ = await switchToCustomer()
                }
            }
        }
        continuation.onTermination = { _ in task.cancel() }
        return changes
    }

    public func offers() async throws -> [PurchaseOffer] {
        guard await switchToCustomer() else { throw StoreUnavailable() }
        let offering = try await Purchases.shared.offerings().current
        let offers = [(PurchasePeriod.annual, offering?.annual), (.monthly, offering?.monthly)].compactMap {
            period, package in
            package.map {
                PurchaseOffer(
                    period: period, price: $0.storeProduct.localizedPriceString, amount: $0.storeProduct.price)
            }
        }
        guard !offers.isEmpty else { throw StoreUnavailable() }
        return offers
    }

    public func purchase(_ period: PurchasePeriod) async -> PurchaseResult {
        guard let buyer = customer, await switchToCustomer() else { return .failed }
        holdAccount()
        defer { releaseAccount() }
        do {
            guard let package = try await identity.package(for: period) else { return .failed }
            // A sign-in can switch accounts while the offerings load.
            if let customerSwitch { await customerSwitch.value }
            guard customer == buyer, isCurrent(buyer) else { return .failed }
            return try await identity.purchase(package) ? .completed : .cancelled
        } catch {
            return failedPurchase(error, diagnostics: diagnostics)
        }
    }

    public func restore() async -> RestoreResult {
        guard await switchToCustomer() else { return .failed }
        holdAccount()
        defer { releaseAccount() }
        do {
            let active = try await identity.restorePurchases()
            return active.contains(Self.premiumEntitlement) ? .restored : .nothing
        } catch {
            return failedRestore(error, diagnostics: diagnostics)
        }
    }

    /// Always Apple's own subscription settings. RevenueCat's version follows the customer's management
    /// URL, which can lead to a web billing portal instead.
    public func showManageSubscriptions() async {
        #if canImport(UIKit) && !canImport(AppKit)
            let scene =
                UIApplication.shared.connectedScenes
                .first { $0.activationState == .foregroundActive } as? UIWindowScene
            if let scene, (try? await AppStore.showManageSubscriptions(in: scene)) != nil { return }
            _ = await UIApplication.shared.open(Self.appleSubscriptionsURL)
        #elseif canImport(AppKit)
            NSWorkspace.shared.open(Self.appleSubscriptionsURL)
        #endif
    }

    public func storefrontCountryCode() async -> String? {
        await StoreKit.Storefront.current?.countryCode
    }

    /// Whether RevenueCat holds the named customer. Configures on the first call, and switches again
    /// when a sign-in or sign-out changed the customer or an earlier switch failed, so a purchase
    /// never lands on the previous one.
    private func switchToCustomer() async -> Bool {
        guard let customer else { return false }
        if !identity.isConfigured {
            identity.configure(apiKey: apiKey, appUserID: customer.appUserID)
        }
        while true {
            guard self.customer == customer else { return false }
            if let customerSwitch {
                await customerSwitch.value
                continue
            }
            if isCurrent(customer) { return true }
            // A purchase or restore lands on whoever is logged in when it reaches RevenueCat, so
            // another customer waits for every one in flight to finish.
            if accountHolds > 0 {
                await withCheckedContinuation { holdWaiters.append($0) }
                continue
            }
            await runSwitch(to: customer)
            return self.customer == customer && isCurrent(customer)
        }
    }

    /// Switches RevenueCat to `customer` as the one switch under way, which every other store call
    /// waits for.
    private func runSwitch(to customer: Customer) async {
        let customerSwitch = Task {
            switch customer {
            case .account(let userID): await identity.logIn(userID)
            case .anonymous: await logOut()
            }
            // Cleared inside the task, so no waiter resumes to find the finished switch still set.
            self.customerSwitch = nil
        }
        self.customerSwitch = customerSwitch
        await customerSwitch.value
    }

    /// Whether RevenueCat holds the anonymous customer the app names.
    private var holdsAnonymousCustomer: Bool {
        customer == .anonymous && isCurrent(.anonymous)
    }

    /// Whether RevenueCat holds `customer`. Configured with no ID, RevenueCat resumes the last user it
    /// held, which may be an account.
    private func isCurrent(_ customer: Customer) -> Bool {
        switch customer {
        case .account(let userID): identity.appUserID == userID
        case .anonymous: identity.isConfigured && identity.isAnonymous
        }
    }

    /// Starts a new anonymous customer. A failure leaves the account in place, which every store call
    /// checks for, so only an unexpected one is reported. Never asked of an anonymous customer.
    private func logOut() async {
        guard !identity.isAnonymous else { return }
        do {
            try await identity.logOut()
        } catch {
            if !isOffline(errorCode(of: error)) { diagnostics.report(error, area: .purchase) }
        }
    }

    private func holdAccount() {
        accountHolds += 1
    }

    private func releaseAccount() {
        accountHolds -= 1
        guard accountHolds == 0 else { return }
        let waiters = holdWaiters
        holdWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }
}

/// The parts of RevenueCat that decide which account a purchase or restore lands on.
@MainActor protocol PurchasesIdentity {
    var isConfigured: Bool { get }
    /// Nil until configured.
    var appUserID: String? { get }
    /// Whether the current user is RevenueCat's anonymous customer. False until configured.
    var isAnonymous: Bool { get }
    /// With a nil `appUserID`, resumes the last user RevenueCat held, or starts an anonymous one.
    func configure(apiKey: String, appUserID: String?)
    /// Leaves the current user in place when it fails.
    func logIn(_ appUserID: String) async
    /// Starts a new anonymous customer. Leaves the current user in place when it throws.
    func logOut() async throws
    /// The current user's Premium, from RevenueCat or its cache.
    func premium() async throws -> DevicePremium
    /// The current user's Premium each time RevenueCat's answer changes, starting with the latest.
    func premiumChanges() -> AsyncStream<DevicePremium>
    /// Attaches the device's purchases to the current user, returning the IDs of the entitlements
    /// active afterward.
    func restorePurchases() async throws -> Set<String>
    /// The current offering's package for `period`, or nil when it has none.
    func package(for period: PurchasePeriod) async throws -> (any StorePackage)?
    /// Buys `package` as the current user, returning false when the buyer cancels.
    func purchase(_ package: any StorePackage) async throws -> Bool
}

/// A package from `PurchasesIdentity.package(for:)`, bought with `PurchasesIdentity.purchase(_:)`.
protocol StorePackage: Sendable {}

extension Package: StorePackage {}

private struct RevenueCatIdentity: PurchasesIdentity {
    var isConfigured: Bool { Purchases.isConfigured }

    var appUserID: String? { Purchases.isConfigured ? Purchases.shared.appUserID : nil }

    var isAnonymous: Bool { Purchases.isConfigured && Purchases.shared.isAnonymous }

    func configure(apiKey: String, appUserID: String?) {
        Purchases.logLevel = .warn
        Purchases.configure(withAPIKey: apiKey, appUserID: appUserID)
    }

    func logIn(_ appUserID: String) async {
        _ = try? await Purchases.shared.logIn(appUserID)
    }

    func logOut() async throws {
        _ = try await Purchases.shared.logOut()
    }

    func premium() async throws -> DevicePremium {
        devicePremium(try await Purchases.shared.customerInfo())
    }

    func premiumChanges() -> AsyncStream<DevicePremium> {
        let (changes, continuation) = AsyncStream.makeStream(of: DevicePremium.self)
        let task = Task {
            for await info in Purchases.shared.customerInfoStream {
                continuation.yield(devicePremium(info))
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return changes
    }

    private func devicePremium(_ info: CustomerInfo) -> DevicePremium {
        let premium = info.entitlements[RevenueCatPurchases.premiumEntitlement]
        return DevicePremium(
            active: premium?.isActive ?? false, expiresAt: premium?.expirationDate, checkedAt: info.requestDate)
    }

    func restorePurchases() async throws -> Set<String> {
        Set(try await Purchases.shared.restorePurchases().entitlements.active.keys)
    }

    func package(for period: PurchasePeriod) async throws -> (any StorePackage)? {
        let offering = try await Purchases.shared.offerings().current
        return period == .annual ? offering?.annual : offering?.monthly
    }

    func purchase(_ package: any StorePackage) async throws -> Bool {
        guard let package = package as? Package else { throw StoreUnavailable() }
        return try await !Purchases.shared.purchase(package: package).userCancelled
    }
}

private struct StoreUnavailable: Error {}
