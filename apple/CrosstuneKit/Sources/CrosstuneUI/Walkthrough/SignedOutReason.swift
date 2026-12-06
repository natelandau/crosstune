/// Why the signed-out page shows, which sets its words and which button leads.
public enum SignedOutReason: Equatable, Sendable {
    /// The person signed out, or their session ended, during this launch.
    case signedOut
    /// The account was deleted during this launch.
    case accountDeleted
    /// A signed-out launch on a device that has seen the walkthrough. The app cannot know
    /// whether the person still has an account.
    case returning

    /// Whether Sign in is the filled button, over Use without an account. A deleted account
    /// leads with using the app without one, since the account it would sign in to is gone.
    var leadsWithSignIn: Bool { self != .accountDeleted }
}
