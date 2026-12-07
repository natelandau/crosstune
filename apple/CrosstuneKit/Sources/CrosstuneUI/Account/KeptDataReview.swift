import Foundation

/// What Review shows once the device owner is confirmed.
enum KeptDataReview: Hashable, Sendable, Identifiable {
    /// The unsent work of each kept account, one section per folder.
    case keptWork(userIDs: [String])
    /// The account-deleted screen of one deleted account. Several wait their turn.
    case deletedAccount(userID: String)

    var id: Self { self }
}
