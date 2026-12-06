import CrosstuneAuth

/// The signed-out page's words.
enum SignedOutCopy {
    static let signedOutHeadline = "You're signed out"
    static let signedOutBody =
        "Sign in to pick up where you left off. Your tunes, lists, and recordings are saved to your account."

    static let accountDeletedHeadline = "Your account is deleted"

    static let returningBody =
        "Sign in to get your tunes, lists, and recordings, or use Crosstune on this device without an account."

    static let useWithoutAccount = "Use without an account"

    static func headline(for reason: SignedOutReason) -> String {
        switch reason {
        case .signedOut: signedOutHeadline
        case .accountDeleted: accountDeletedHeadline
        case .returning: WalkthroughCopy.welcomeHeadline
        }
    }

    static func body(for reason: SignedOutReason) -> String {
        switch reason {
        case .signedOut: signedOutBody
        case .accountDeleted: DeletedNotice.text
        case .returning: returningBody
        }
    }
}
