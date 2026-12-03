#if DEBUG
    import CrosstuneStore
    import Foundation

    /// An entitlements row for the sample catalog, so each plan's screens show without an account.
    /// Debug builds only.
    public enum SamplePlan: String, Sendable {
        case free
        /// A web subscription, so the Plan sheet confirms rather than sells.
        case premium

        /// The plan named after `-SamplePlan` in the launch arguments, nil without one.
        public static func fromArguments(_ arguments: [String] = CommandLine.arguments) -> SamplePlan? {
            guard let flag = arguments.firstIndex(of: "-SamplePlan"), arguments.indices.contains(flag + 1) else {
                return nil
            }
            return SamplePlan(rawValue: arguments[flag + 1])
        }

        func entitlement(now: Date) -> Entitlement {
            switch self {
            case .free:
                Entitlement(id: "sample-entitlement", autoRenews: false, premiumQuotaBytes: 3_000_000_000)
            case .premium:
                Entitlement(
                    id: "sample-entitlement", premiumSource: "stripe",
                    premiumExpiresAt: Timestamp(now.addingTimeInterval(200 * 86_400)), autoRenews: true,
                    premiumQuotaBytes: 50_000_000_000)
            }
        }

        /// Stores the row, timed from `now`, as a pull would, with nothing queued.
        func store(in store: CrosstuneStore, now: Date) async throws {
            let row = entitlement(now: now)
            try await store.write { writer in try row.upsert(writer.db) }
        }
    }
#endif
