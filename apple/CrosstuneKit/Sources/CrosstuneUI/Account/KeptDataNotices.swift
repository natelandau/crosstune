import CrosstuneAuth
import Observation

/// The signed-out page's notices of kept folders, and Review, which shows a folder's contents only
/// after the device owner check passes, since the folder may be another person's.
@MainActor
@Observable
final class KeptDataNotices {
    private(set) var accounts: [KeptAccounts.Account] = []
    /// What Review shows now, nil while the signed-out page shows alone.
    var review: KeptDataReview?
    /// True while the device owner check is up, so Review starts no second check.
    private(set) var isConfirmingOwner = false

    @ObservationIgnored private let list: @MainActor () async -> [KeptAccounts.Account]
    @ObservationIgnored private let confirmOwner: @MainActor (_ reason: String) async -> Bool

    /// - Parameters:
    ///   - list: Reads the folders this device kept for accounts no one is signed in to.
    ///   - confirmOwner: Runs the device owner check, with the reason the system prompt shows.
    init(
        list: @escaping @MainActor () async -> [KeptAccounts.Account],
        confirmOwner: @escaping @MainActor (_ reason: String) async -> Bool
    ) {
        self.list = list
        self.confirmOwner = confirmOwner
    }

    /// The page's notices, unsent work first.
    var notices: [KeptDataNotice] {
        var notices: [KeptDataNotice] = []
        if accounts.contains(where: { !$0.isDeleted }) { notices.append(.keptWork) }
        if accounts.contains(where: \.isDeleted) { notices.append(.deletedAccount) }
        return notices
    }

    /// Reads the kept folders again. Call when the page shows, after the deleted check, and when
    /// a Review closes.
    func refresh() async {
        accounts = await list()
    }

    /// Shows what `notice` stands for, once the device owner check passes. Asks every time, so
    /// whoever holds the device now proves they own it. A failed check shows nothing, and a call
    /// while a check is up does nothing.
    func review(_ notice: KeptDataNotice) async {
        guard !isConfirmingOwner else { return }
        isConfirmingOwner = true
        let confirmed = await confirmOwner(KeptWorkReview.ownerCheckReason)
        isConfirmingOwner = false
        guard confirmed else { return }
        switch notice {
        case .keptWork:
            let userIDs = accounts.filter { !$0.isDeleted }.map(\.userID)
            guard !userIDs.isEmpty else { return }
            review = .keptWork(userIDs: userIDs)
        case .deletedAccount:
            guard let deleted = accounts.first(where: \.isDeleted) else { return }
            review = .deletedAccount(userID: deleted.userID)
        }
    }
}
