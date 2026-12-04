import Foundation
import GRDB

public enum PlanKind: Sendable, Equatable {
    /// No entitlements row is stored yet. Gates nothing: the server enforces, and a device that
    /// has not pulled must not show disabled rows.
    case unknown
    case premium
    case free
}

/// Where the live Premium grant came from, as the server names it.
public enum PlanSource: String, Sendable {
    case trial
    case apple
    case stripe
    case comp

    /// The billing providers, in the order the account's subscriptions are listed.
    public static let paid: [PlanSource] = [.apple, .stripe]
}

/// What the account may use at one instant, judged on the device from the stored entitlements
/// row and the device clock, so an offline device still turns free on time.
public struct Plan: Sendable, Equatable {
    public var kind: PlanKind
    /// The live grant's source; nil unless Premium, or when the server names a source this build
    /// does not know.
    public var source: PlanSource?
    /// The reported grant's expiry, before any leeway.
    public var premiumEndsAt: Date?
    /// The plan's synced storage, nil while the plan is unknown.
    public var quotaBytes: Int64?
    /// How many recordings play; nil unless free.
    public var recordingLimit: Int?
    /// Whether the live Premium grant renews on its own; false unless Premium.
    public var autoRenews: Bool
    /// Every store still billing the account, the reported grant's included; empty unless
    /// Premium. A comp that outlasts a subscription is reported over it.
    public var paidSources: [PlanSource]
    /// Whether a free account's Premium ended, whatever its grant's source; false unless free.
    public var hadPremium: Bool

    public init(
        kind: PlanKind, source: PlanSource? = nil, premiumEndsAt: Date? = nil, quotaBytes: Int64? = nil,
        recordingLimit: Int? = nil, autoRenews: Bool = false,
        paidSources: [PlanSource] = [], hadPremium: Bool = false
    ) {
        self.kind = kind
        self.source = source
        self.premiumEndsAt = premiumEndsAt
        self.quotaBytes = quotaBytes
        self.recordingLimit = kind == .free ? recordingLimit : nil
        self.autoRenews = autoRenews
        self.hadPremium = kind == .free && hadPremium
        let billed = Set(paidSources + [source].compactMap { $0 })
        self.paidSources = kind == .premium ? PlanSource.paid.filter(billed.contains) : []
    }

    public static let unknown = Plan(kind: .unknown)

    public static func from(_ row: Entitlement?, now: Date) -> Plan {
        guard let row else { return .unknown }
        let premium = PlanRules.isPremium(row, now: now)
        let source = row.premiumSource
        return Plan(
            kind: premium ? .premium : .free,
            source: premium ? source.flatMap(PlanSource.init(rawValue:)) : nil,
            premiumEndsAt: source == nil ? nil : row.premiumExpiresAt?.date,
            quotaBytes: premium ? row.premiumQuotaBytes : row.freeQuotaBytes,
            recordingLimit: Int(row.freeRecordingLimit),
            autoRenews: premium && row.autoRenews,
            paidSources: premium ? PlanRules.livePaidSources(row, now: now) : [],
            // The server keeps premium_source after a grant lapses, so a free row that names one lost it.
            hadPremium: source != nil)
    }

    /// The plan of a device with no account, judged from its stored purchase and the device clock. Never
    /// ``PlanKind/unknown``: without a purchase it is free, so the limit applies from the first recording.
    public static func forDevice(_ premium: DevicePremium?, now: Date) -> Plan {
        guard let premium, PlanRules.isPremium(premium, now: now) else {
            // The store reports a lapsed subscription as inactive with its past end date, and a
            // customer who never subscribed with neither.
            let hadPremium = premium.map { $0.active || $0.expiresAt != nil } ?? false
            return Plan(kind: .free, recordingLimit: BuiltInLimits.freeRecordings, hadPremium: hadPremium)
        }
        return Plan(kind: .premium, source: .apple, premiumEndsAt: premium.expiresAt)
    }
}

/// Reads and judges the plan, from an account's entitlements row or a device's purchase, so no caller
/// chooses between the two. Read it in the transaction that reads the recordings, then judge it at any
/// instant.
public struct StoredPlan: Sendable, Equatable {
    /// The account's stored row, nil until the first pull that carries it, and always nil on a device.
    public let entitlement: Entitlement?
    /// The device's purchase, always nil for an account.
    public let devicePremium: DevicePremium?
    /// Whether the inputs are a device's, which callers check to keep account-only features off.
    public let isDevice: Bool

    /// Read the plan's inputs from the store `db` belongs to: the device catalog's purchase, or the
    /// account's entitlements row.
    public static func read(_ db: Database) throws -> StoredPlan {
        let isDevice = try DeviceCatalog.isDeviceCatalog(db)
        return StoredPlan(
            entitlement: isDevice ? nil : try Entitlement.current(db),
            devicePremium: isDevice ? try DevicePremium.current(db) : nil, isDevice: isDevice)
    }

    /// Judge the plan at `now`, so a caller with an old read still turns free on time offline.
    public func plan(now: Date) -> Plan {
        isDevice ? Plan.forDevice(devicePremium, now: now) : Plan.from(entitlement, now: now)
    }

    /// Return the next instant ``plan(now:)`` would answer differently, or nil when none is ahead, so a
    /// caller sets one timer.
    public func nextChange(now: Date) -> Date? {
        isDevice
            ? PlanRules.nextChange(devicePremium: devicePremium, now: now) : PlanRules.nextChange(entitlement, now: now)
    }
}

extension Plan {
    /// Read the plan at `now` from the store's own inputs. Call it instead of choosing between
    /// ``from(_:now:)`` and ``forDevice(_:now:)`` at each call site.
    public static func read(_ db: Database, now: Date) throws -> Plan {
        try StoredPlan.read(db).plan(now: now)
    }
}

public enum PlanRules {
    /// How long past its reported expiry an auto-renewing grant still counts, for a device that
    /// has not pulled the renewal.
    public static let offlineLeeway: TimeInterval = 604_800

    /// The instant a grant stops counting, or nil when it never expires.
    private static func grantEnd(_ row: Entitlement) -> Date? {
        end(row.premiumExpiresAt, autoRenews: row.autoRenews)
    }

    private static func end(_ expiresAt: Timestamp?, autoRenews: Bool) -> Date? {
        expiresAt.map { $0.date.addingTimeInterval(autoRenews ? offlineLeeway : 0) }
    }

    /// The stores whose paid grant still counts at `now`, each judged as the reported grant is.
    static func livePaidSources(_ row: Entitlement, now: Date) -> [PlanSource] {
        row.paidGrants
            .filter { grant in end(grant.expiresAt, autoRenews: grant.autoRenews).map { $0 > now } ?? true }
            .compactMap { PlanSource(rawValue: $0.source) }
    }

    static func isPremium(_ row: Entitlement, now: Date) -> Bool {
        guard row.premiumSource != nil else { return false }
        guard let end = grantEnd(row) else { return true }
        return end > now
    }

    static func isPremium(_ premium: DevicePremium, now: Date) -> Bool {
        premium.active && (premium.expiresAt.map { $0 > now } ?? true)
    }

    /// The instant a device's Premium stops counting, or nil when none is ahead.
    public static func nextChange(devicePremium premium: DevicePremium?, now: Date) -> Date? {
        guard let premium, premium.active, let end = premium.expiresAt, end > now else { return nil }
        return end
    }

    /// The next instant ``Plan/from(_:now:)`` would answer differently for this row, or nil when none is
    /// ahead, so one timer replaces polling.
    public static func nextChange(_ row: Entitlement?, now: Date) -> Date? {
        guard let row, row.premiumSource != nil else { return nil }
        let ends = [grantEnd(row)] + row.paidGrants.map { end($0.expiresAt, autoRenews: $0.autoRenews) }
        return ends.compactMap { $0 }.filter { $0 > now }.min()
    }
}

extension Entitlement {
    /// The account's live row, nil until the first pull that carries it.
    public static func current(_ db: Database) throws -> Entitlement? {
        try Entitlement.filter(CodingKeys.deletedAt == nil).fetchOne(db)
    }
}
