import Foundation
import GRDB

/// The Premium purchase a device with no account holds, as the purchase client last reported it.
/// The device store keeps it because it has no entitlements row from a server.
public struct DevicePremium: Codable, Sendable, Equatable {
    public let active: Bool
    /// When the purchase ends, nil when it does not expire.
    public let expiresAt: Date?
    /// When the purchase client last reported it.
    public let checkedAt: Date

    public init(active: Bool, expiresAt: Date?, checkedAt: Date) {
        self.active = active
        self.expiresAt = expiresAt
        self.checkedAt = checkedAt
    }

    /// The stored purchase, nil until one is reported. Read it inside the transaction that judges the plan.
    public static func current(_ db: Database) throws -> DevicePremium? {
        try MetaKey.devicePremium.value(in: db)
    }

    /// Store the purchase the purchase client reported, replacing any earlier one, so the device plan follows it.
    public static func save(_ premium: DevicePremium, _ db: Database) throws {
        try Meta.set(db, .devicePremium, to: premium)
    }
}
