import Foundation

/// An unsigned JWT whose subject is `userID`, shaped like a Clerk session token. `id` tells two
/// tokens of one user apart.
public func sessionToken(_ userID: String, id: Int = 1) -> String {
    sessionToken(payload: #"{"sub":"\#(userID)","jti":"\#(id)"}"#)
}

/// An unsigned JWT that holds `payload`.
public func sessionToken(payload: String) -> String {
    let encoded = Data(payload.utf8).base64EncodedString()
        .replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    return "header.\(encoded).signature"
}
