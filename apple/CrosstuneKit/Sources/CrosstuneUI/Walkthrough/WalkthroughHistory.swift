import CrosstuneAuth
import Foundation

/// Remembers whether the first-run walkthrough has been seen on this device, so it shows once.
///
/// Kept in `UserDefaults` rather than the synced store: the rule is about this device, and it
/// outlasts sign-out.
@MainActor
public final class WalkthroughHistory {
    static let key = "walkthrough.seen"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var seen: Bool { defaults.bool(forKey: Self.key) }

    /// Record the walkthrough as seen, so a later signed-out launch skips it.
    public func markSeen() {
        defaults.set(true, forKey: Self.key)
    }

    /// Count a completed sign-in as having seen the walkthrough, so a sign-out later shows the
    /// signed-out page. Opening sign-in and closing it without signing in leaves it unseen.
    public func sessionPhaseChanged(_ phase: AccountSession.Phase) {
        if case .signedIn = phase { markSeen() }
    }

    /// Count a device that is signed in or started without an account as having seen the
    /// walkthrough, so an app update does not show it to a person using the app. A person who
    /// signed out before the update leaves no record, so they see it.
    public func adoptDeviceInUse(_ remembered: RememberedUser) {
        if remembered.userID != nil || remembered.startedWithoutAccount { markSeen() }
    }
}
