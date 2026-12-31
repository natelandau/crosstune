import LocalAuthentication

/// How a device proves its owner, so a label can name what the system prompt will ask for.
public enum DeviceOwnerMethod: Sendable, CaseIterable {
    case faceID
    case touchID
    case passcode

    /// This device's method now, or nil when it has no passcode and can prove nothing.
    public static func current() -> DeviceOwnerMethod? {
        let context = LAContext()
        var error: NSError?
        if !context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error),
            (error as? LAError)?.code == .passcodeNotSet
        {
            return nil
        }
        var biometryError: NSError?
        let canUseBiometry = context.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics, error: &biometryError)
        // Too many failed attempts block biometry for a while, but it is still enrolled.
        guard canUseBiometry || (biometryError as? LAError)?.code == .biometryLockout else { return .passcode }
        return switch context.biometryType {
        case .faceID: .faceID
        case .touchID: .touchID
        default: .passcode
        }
    }
}
