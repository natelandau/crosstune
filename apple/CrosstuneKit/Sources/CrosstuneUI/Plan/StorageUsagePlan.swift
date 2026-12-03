import CrosstuneStore

extension StorageUsage {
    /// This usage with the plan's quota in place of the reported one, which can be from before the
    /// plan changed.
    nonisolated func measured(against plan: Plan) -> StorageUsage {
        StorageUsage(
            usedBytes: usedBytes, quotaBytes: plan.quotaBytes.map { Int($0) } ?? quotaBytes, maxFileBytes: maxFileBytes)
    }
}
