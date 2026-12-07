import Foundation
import LocalAuthentication
import os

private let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "device-owner-check")

/// Asks the person to prove they own this device, so data from an account that is signed out is
/// shown only to them.
public protocol DeviceOwnerCheck: Sendable {
    /// Whether the person passed the check. `reason` is shown in the system prompt.
    func confirm(reason: String) async -> Bool
}

/// Confirms the device owner with Face ID, Touch ID, Optic ID, or the device passcode. On a device
/// with no passcode, the check passes.
public struct LocalAuthenticationCheck: DeviceOwnerCheck {
    public init() {}

    public func confirm(reason: String) async -> Bool {
        do {
            let passed = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return Self.passed(.success(passed))
        } catch {
            return Self.passed(.failure(error))
        }
    }

    /// Whether the check passed, given what the system's owner check answered.
    static func passed(_ outcome: Result<Bool, any Error>) -> Bool {
        switch outcome {
        case .success(let passed):
            return passed
        case .failure(let error as LAError) where error.code == .passcodeNotSet:
            // With no passcode, nothing on the device can prove its owner, and the data would
            // otherwise stay out of reach for good.
            logger.notice("The device owner check passed: this device has no passcode")
            return true
        case .failure(let error as LAError):
            // A cancel or a failed match is an expected answer, not a fault.
            logger.notice("The device owner check did not pass: LAError \(error.code.rawValue, privacy: .public)")
            return false
        case .failure(let error):
            logger.error("The device owner check failed: \(error, privacy: .private)")
            return false
        }
    }
}

/// Answers every device owner check with `answer`, for tests and previews.
public struct FixedDeviceOwnerCheck: DeviceOwnerCheck {
    public let answer: Bool

    public init(answer: Bool) {
        self.answer = answer
    }

    public func confirm(reason: String) async -> Bool { answer }
}
