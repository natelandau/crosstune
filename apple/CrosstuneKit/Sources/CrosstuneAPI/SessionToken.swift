import Foundation

/// Reads a session token without verifying it, which only the server does.
public enum SessionToken {
    /// The user a JWT names in its `sub` claim, to tell whose token Clerk handed out. Nil when the
    /// token is not a JWT or names no user.
    public static func subject(of token: String) -> String? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count > 1 else { return nil }
        // JWTs use unpadded base64url, which Foundation does not decode.
        let base64 = parts[1].replacing("-", with: "+").replacing("_", with: "/")
        let padding = String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let payload = Data(base64Encoded: base64 + padding) else { return nil }
        return try? JSONDecoder().decode(Claims.self, from: payload).sub
    }

    private struct Claims: Decodable {
        let sub: String
    }
}
