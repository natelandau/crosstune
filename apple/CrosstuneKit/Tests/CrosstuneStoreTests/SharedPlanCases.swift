import CrosstuneStore
import CrosstuneTestSupport
import Foundation
import Testing

private struct Input: Decodable, Sendable {
    let row: JSONObject?
    let now: String
}

private struct WirePlan: Decodable, Equatable, Sendable {
    let kind: String
    let source: String?
    let premiumEndsAt: Date?
    let quotaBytes: Int64?
    let recordingLimit: Int?
    let autoRenews: Bool
    let paidSources: [String]
    let hadPremium: Bool

    enum CodingKeys: String, CodingKey {
        case kind
        case source
        case premiumEndsAt = "premium_ends_at"
        case quotaBytes = "quota_bytes"
        case recordingLimit = "recording_limit"
        case autoRenews = "auto_renews"
        case paidSources = "paid_sources"
        case hadPremium = "had_premium"
    }

    init(_ plan: Plan) {
        kind =
            switch plan.kind {
            case .unknown: "unknown"
            case .premium: "premium"
            case .free: "free"
            }
        source = plan.source?.rawValue
        premiumEndsAt = plan.premiumEndsAt
        quotaBytes = plan.quotaBytes
        recordingLimit = plan.recordingLimit
        autoRenews = plan.autoRenews
        paidSources = plan.paidSources.map(\.rawValue)
        hadPremium = plan.hadPremium
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(String.self, forKey: .kind)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        premiumEndsAt = try container.decodeIfPresent(String.self, forKey: .premiumEndsAt).map { text in
            guard let timestamp = Timestamp(iso: text) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .premiumEndsAt, in: container, debugDescription: "\(text) is not an ISO 8601 timestamp")
            }
            return timestamp.date
        }
        quotaBytes = try container.decodeIfPresent(Int64.self, forKey: .quotaBytes)
        recordingLimit = try container.decodeIfPresent(Int.self, forKey: .recordingLimit)
        autoRenews = try container.decode(Bool.self, forKey: .autoRenews)
        paidSources = try container.decode([String].self, forKey: .paidSources)
        hadPremium = try container.decode(Bool.self, forKey: .hadPremium)
    }
}

private struct Expected: Decodable, Sendable {
    let plan: WirePlan
    let nextChange: String?

    enum CodingKeys: String, CodingKey {
        case plan
        case nextChange = "next_change"
    }
}

/// Reads fixtures/plan, which the web client's plan rules also read.
@Suite struct SharedPlanCases {
    fileprivate static let cases: [SharedCase<Input, Expected>] = SharedCases.loadOrTrap(
        "plan", platform: .apple, minimum: 15)

    @Test(arguments: cases)
    fileprivate func judgesLikeTheSharedCase(sharedCase: SharedCase<Input, Expected>) throws {
        let input = sharedCase.input
        let expected = sharedCase.expected
        let row = try input.row.map(Entitlement.init(wire:))
        let now = try #require(Timestamp(iso: input.now), "now \(input.now)").date
        let nextChange = try expected.nextChange.map { try #require(Timestamp(iso: $0), "next_change \($0)").date }

        #expect(WirePlan(Plan.from(row, now: now)) == expected.plan)
        #expect(PlanRules.nextChange(row, now: now) == nextChange)
    }
}
