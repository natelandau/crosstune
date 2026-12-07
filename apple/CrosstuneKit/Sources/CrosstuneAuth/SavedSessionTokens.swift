import Foundation
import Security
import Synchronization

/// Keeps each account's latest session token on this device, so the app can still ask the API
/// about an account after it signs out of that account.
public protocol SessionTokenStore: Sendable {
    /// Replace `userID`'s saved token with `token`.
    func save(_ token: String, for userID: String) throws
    /// The token saved for `userID`, or nil when none is saved.
    func token(for userID: String) throws -> String?
    /// Forget `userID`'s saved token. Removing a token that is not saved does nothing.
    func remove(for userID: String) throws
    /// The users with a saved token, so a launch can find tokens that outlived their folders.
    func savedUserIDs() throws -> Set<String>
}

/// A Keychain call that did not succeed.
public struct SessionTokenKeychainError: Error, CustomStringConvertible {
    /// What the call tried to do, such as "save".
    public let operation: String
    /// The user whose token the call was for, or "every user" for a call that lists them.
    public let userID: String
    public let status: OSStatus

    public var description: String {
        let message = SecCopyErrorMessageString(status, nil).map { $0 as String } ?? "unknown error"
        return "Keychain \(operation) of the session token for \(userID) returned \(status) (\(message)); "
            + "expected errSecSuccess"
    }
}

/// Saves session tokens as Keychain generic passwords, one per account, readable only on this
/// device once it has been unlocked after a restart.
public struct KeychainSessionTokens: SessionTokenStore {
    /// The Keychain service every saved session token is under. The account is the user ID.
    static let service = "app.crosstune.session-token"

    /// On macOS the file-based keychain ignores the accessibility setting and lets other apps ask
    /// for the item, so the app uses the data protection keychain. That one needs a signed app's
    /// entitlements, which a test host lacks.
    let usesDataProtectionKeychain: Bool

    public init() {
        self.init(usesDataProtectionKeychain: true)
    }

    init(usesDataProtectionKeychain: Bool) {
        self.usesDataProtectionKeychain = usesDataProtectionKeychain
    }

    public func save(_ token: String, for userID: String) throws {
        let data = Data(token.utf8)
        let updated = update(data, for: userID)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else {
            throw SessionTokenKeychainError(operation: "update", userID: userID, status: updated)
        }
        var attributes = query(for: userID)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(attributes as CFDictionary, nil)
        if added == errSecSuccess { return }
        // Another request's first save for this user added the item between the update and the add.
        guard added == errSecDuplicateItem else {
            throw SessionTokenKeychainError(operation: "add", userID: userID, status: added)
        }
        let retried = update(data, for: userID)
        guard retried == errSecSuccess else {
            throw SessionTokenKeychainError(operation: "update", userID: userID, status: retried)
        }
    }

    private func update(_ data: Data, for userID: String) -> OSStatus {
        SecItemUpdate(query(for: userID) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    }

    public func token(for userID: String) throws -> String? {
        var search = query(for: userID)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw SessionTokenKeychainError(operation: "read", userID: userID, status: status)
        }
        return String(decoding: data, as: UTF8.self)
    }

    public func remove(for userID: String) throws {
        let status = SecItemDelete(query(for: userID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SessionTokenKeychainError(operation: "delete", userID: userID, status: status)
        }
    }

    public func savedUserIDs() throws -> Set<String> {
        var search = query(for: nil)
        search[kSecReturnAttributes as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        // Values are CFTypes of several kinds, as every Security framework result is.
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            throw SessionTokenKeychainError(operation: "list", userID: "every user", status: status)
        }
        return Set(items.compactMap { $0[kSecAttrAccount as String] as? String })
    }

    /// The query for `userID`'s token, or for every saved token when `userID` is nil. Values are
    /// CFTypes of several kinds, as every Security framework query is.
    private func query(for userID: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecUseDataProtectionKeychain as String: usesDataProtectionKeychain,
        ]
        if let userID { query[kSecAttrAccount as String] = userID }
        return query
    }
}

/// Keeps session tokens in memory only, for tests and previews.
public final class InMemorySessionTokens: SessionTokenStore {
    private let saved = Mutex<[String: String]>([:])

    public init() {}

    public func save(_ token: String, for userID: String) throws {
        saved.withLock { $0[userID] = token }
    }

    public func token(for userID: String) throws -> String? {
        saved.withLock { $0[userID] }
    }

    public func remove(for userID: String) throws {
        _ = saved.withLock { $0.removeValue(forKey: userID) }
    }

    public func savedUserIDs() throws -> Set<String> {
        saved.withLock { Set($0.keys) }
    }
}
