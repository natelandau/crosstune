import Foundation
import LocalAuthentication
import Testing

@testable import CrosstuneAuth

/// What the system's owner check answered, as a test names it.
enum OwnerCheckAnswer: Sendable, CustomTestStringConvertible {
    case answered(Bool)
    case refused(LAError.Code)
    case otherError

    var testDescription: String {
        switch self {
        case .answered(let passed): "answered \(passed)"
        case .refused(let code): "LAError \(code.rawValue)"
        case .otherError: "another error"
        }
    }

    var outcome: Result<Bool, any Error> {
        switch self {
        case .answered(let passed): .success(passed)
        case .refused(let code): .failure(LAError(code))
        case .otherError: .failure(CocoaError(.featureUnsupported))
        }
    }
}

/// A device with no passcode has nothing to prove its owner with, so the check passes there.
/// Every other refusal, such as a cancel, a failed match, or a lockout, still refuses.
@Test(arguments: [
    (OwnerCheckAnswer.answered(true), true),
    (.answered(false), false),
    (.refused(.passcodeNotSet), true),
    (.refused(.userCancel), false),
    (.refused(.authenticationFailed), false),
    (.refused(.biometryLockout), false),
    (.refused(.systemCancel), false),
    (.otherError, false),
])
func theOwnerCheckPassesOnlyOnAMatchOrADeviceWithNoPasscode(answer: OwnerCheckAnswer, passes: Bool) {
    #expect(LocalAuthenticationCheck.passed(answer.outcome) == passes)
}
