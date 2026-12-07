/// The signed-out page's words.
public enum SignedOutCopy {
    static let signedOutHeadline = "You're signed out"
    static let signedOutBody =
        "Sign in to pick up where you left off. Your tunes, lists, and recordings are saved to your account."

    static let returningBody =
        "Sign in to get your tunes, lists, and recordings, or use Crosstune on this device without an account."

    static let useWithoutAccount = "Use Without an Account"

    /// Says that unsent work is kept for an account no one is signed in to, without naming it.
    public static let keptWorkNotice =
        "Recordings that haven't uploaded are saved on this device. Sign in to upload them."
    /// Says that a deleted account's data waits on this device, without naming the account.
    public static let deletedAccountNotice = "Recordings from a deleted account are still on this device."
    public static let review = "Review"

    static func headline(for reason: SignedOutReason) -> String {
        switch reason {
        case .signedOut: signedOutHeadline
        case .returning: WalkthroughCopy.welcomeHeadline
        }
    }

    static func body(for reason: SignedOutReason) -> String {
        switch reason {
        case .signedOut: signedOutBody
        case .returning: returningBody
        }
    }
}
