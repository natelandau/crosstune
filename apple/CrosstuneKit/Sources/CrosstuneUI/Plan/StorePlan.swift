import CrosstuneBilling
import CrosstuneDiagnostics
import CrosstuneStore

/// Ties the plan, the player, and purchases to the open store. Another account's store gets a new
/// plan, so it starts unknown.
@MainActor
public enum StorePlan {
    /// Makes the plan for `store`, nil without one, and points `player` at it, since the player
    /// outlives a store.
    ///
    /// First names the store's user to `purchases`, so a purchase made for this store lands on
    /// its account and never on the one signed in before. The device store has no account, so it
    /// sells to the anonymous customer, and keeps that customer's Premium while the plan lasts.
    public static func bind(
        _ store: CrosstuneStore?, player: PlayerModel, purchases: (any PurchaseClient)?,
        diagnostics: DiagnosticsClient = .noop
    ) -> PlanModel? {
        let plan = store.map { PlanModel(store: $0) }
        if let store, let purchases {
            if store.isDevice {
                plan?.devicePurchases = followDevicePremium(store, purchases: purchases, diagnostics: diagnostics)
            } else {
                // Runs on the main actor until its first suspension before bind returns, so the client
                // holds the new user ahead of any purchase call queued after this.
                let userID = store.userID
                Task.immediate { await purchases.identify(userID: userID) }
            }
        }
        player.plan = plan
        return plan
    }

    /// Stores the anonymous customer's Premium in the device store now and at each change, so the
    /// device plan follows it and keeps the last answer offline.
    private static func followDevicePremium(
        _ store: CrosstuneStore, purchases: any PurchaseClient, diagnostics: DiagnosticsClient
    ) -> Task<Void, Never> {
        // Starts selling to the anonymous customer before bind returns, as `identify` does.
        Task.immediate {
            await purchases.useAnonymousCustomer()
            // Nil when the store cannot answer, which keeps the stored answer.
            if let premium = await purchases.premiumOnDevice() {
                await save(premium, in: store, diagnostics: diagnostics)
            }
            for await premium in purchases.customerChanges() {
                await save(premium, in: store, diagnostics: diagnostics)
            }
        }
    }

    /// Saves nothing once the plan that started the follow is released, since another store is open.
    private static func save(_ premium: DevicePremium, in store: CrosstuneStore, diagnostics: DiagnosticsClient)
        async
    {
        guard !Task.isCancelled else { return }
        do {
            try await store.write { writer in try DevicePremium.save(premium, writer.db) }
        } catch {
            diagnostics.report(error, area: .plan)
        }
    }
}
