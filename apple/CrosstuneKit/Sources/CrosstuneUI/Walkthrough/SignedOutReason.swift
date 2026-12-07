/// Why the signed-out page shows, which sets its words.
public enum SignedOutReason: Equatable, Sendable {
    /// The person signed out, or their session ended, during this launch.
    case signedOut
    /// A signed-out launch on a device that has seen the walkthrough, or one whose account was
    /// deleted. The app cannot know whether the person still has an account.
    case returning
}
