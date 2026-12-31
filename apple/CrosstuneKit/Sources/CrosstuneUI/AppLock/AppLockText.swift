import CrosstuneAuth

/// The words of the App Lock page, the lock screen, and the system prompts they open.
public enum AppLockText {
    public static let title = "App Lock"
    public static let off = "Off"
    public static let requireAfter = "Require After"
    public static let requireAfterHelp =
        "How long you can be away before Crosstune locks. Closing the app always locks it."
    public static let lockedTitle = "Crosstune Is Locked"
    public static let unlock = "Unlock"
    public static let unlockReason = "Unlock Crosstune"
    public static let changeReason = "Change App Lock"

    /// The switch's label for how this device proves its owner, nil with no passcode.
    static func require(_ method: DeviceOwnerMethod?) -> String {
        switch method {
        case .faceID: "Require Face ID"
        case .touchID: "Require Touch ID"
        case .passcode, nil: "Require Passcode"
        }
    }

    static func help(_ method: DeviceOwnerMethod?) -> String {
        switch method {
        case .faceID: help(asksFor: "Face ID or your passcode")
        case .touchID: help(asksFor: "Touch ID or your passcode")
        case .passcode: help(asksFor: "your passcode")
        case nil: "Set a passcode in the Settings app on this device to use App Lock."
        }
    }

    private static func help(asksFor proof: String) -> String {
        "Asks for \(proof) when you open Crosstune. This applies to this device only. "
            + "Widgets still show your tunes and recordings."
    }

    static func delay(_ delay: AppLockDelay) -> String {
        switch delay {
        case .immediately: "Immediately"
        case .fifteenMinutes: "15 minutes"
        case .thirtyMinutes: "30 minutes"
        case .oneHour: "1 hour"
        }
    }
}
