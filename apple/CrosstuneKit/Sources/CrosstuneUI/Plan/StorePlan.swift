import CrosstuneBilling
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
    /// names no one.
    public static func bind(
        _ store: CrosstuneStore?, player: PlayerModel, purchases: (any PurchaseClient)?
    ) -> PlanModel? {
        if let store, !store.isDevice, let purchases {
            // Runs on the main actor until its first suspension before bind returns, so the client
            // holds the new user ahead of any purchase call queued after this.
            let userID = store.userID
            Task.immediate { await purchases.identify(userID: userID) }
        }
        let plan = store.map { PlanModel(store: $0) }
        player.plan = plan
        return plan
    }
}
