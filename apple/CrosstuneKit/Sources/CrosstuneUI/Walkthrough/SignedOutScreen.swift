/// What every Apple device shows while signed out.
public enum SignedOutScreen: Equatable, Sendable {
    /// The first-run walkthrough, for a device that has not seen it.
    case walkthrough
    /// The signed-out page.
    case page(SignedOutReason)

    /// Choose the screen for the signed-out state. A sign-out or deletion during this launch
    /// wins over the walkthrough, since the person has already used the app.
    public init(walkthroughSeen: Bool, signedOutThisLaunch: Bool, accountDeleted: Bool) {
        if accountDeleted {
            self = .page(.accountDeleted)
        } else if signedOutThisLaunch {
            self = .page(.signedOut)
        } else if walkthroughSeen {
            self = .page(.returning)
        } else {
            self = .walkthrough
        }
    }
}
