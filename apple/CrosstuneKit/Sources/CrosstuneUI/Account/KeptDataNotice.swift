import Foundation

/// One line the signed-out page shows about what this device kept. It never names the account,
/// and one line stands for every folder of its kind, so the page never tells how many there are.
enum KeptDataNotice: Hashable, Sendable {
    /// Work an account no one is signed in to has not uploaded.
    case keptWork
    /// What a deleted account left.
    case deletedAccount

    var text: String {
        switch self {
        case .keptWork: SignedOutCopy.keptWorkNotice
        case .deletedAccount: SignedOutCopy.deletedAccountNotice
        }
    }

    /// What VoiceOver calls the notice's Review, so two notices' buttons differ.
    var reviewAccessibilityLabel: String {
        switch self {
        case .keptWork: Self.reviewKeptWorkLabel
        case .deletedAccount: Self.reviewDeletedAccountLabel
        }
    }

    nonisolated static let reviewKeptWorkLabel = "Review recordings that haven't uploaded"
    nonisolated static let reviewDeletedAccountLabel = "Review recordings from a deleted account"
}
