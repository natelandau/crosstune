#if DEBUG && os(iOS)
    import CrosstuneAuth
    import Foundation

    /// The lock of a sample or marketing launch, with settings of its own so a check never locks
    /// the real app. Debug builds only.
    public enum SampleAppLock {
        /// A lock that every check opens, or one that asks as the real app does with
        /// `-SampleOwnerCheck`. Nil when the launch shows no sample data.
        @MainActor public static func fromArguments(_ arguments: [String] = CommandLine.arguments) -> AppLock? {
            guard arguments.contains("-SampleShell") || arguments.contains("-MarketingShell") else { return nil }
            let defaults = UserDefaults(suiteName: "app.crosstune.sample") ?? .standard
            if arguments.contains("-SampleOwnerCheck") { return AppLock(defaults: defaults) }
            return AppLock(defaults: defaults, check: FixedDeviceOwnerCheck(answer: true), method: { .faceID })
        }
    }
#endif
