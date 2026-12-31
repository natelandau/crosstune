#if os(iOS)
    import CrosstuneAnalytics
    import CrosstuneAuth
    import CrosstuneDesign
    import SwiftUI

    /// The App Lock page's rows: the switch, then how long the app waits before it locks. Each
    /// change takes effect once the owner check passes.
    struct AppLockSections: View {
        let lock: AppLock

        @Environment(\.analytics) private var analytics
        @Environment(\.scenePhase) private var scenePhase
        /// The value a control shows while its check is on screen, nil otherwise.
        @State private var requestedOn: Bool?
        @State private var requestedDelay: AppLockDelay?

        private var isChanging: Bool { requestedOn != nil || requestedDelay != nil }

        var body: some View {
            Section {
                Toggle(
                    AppLockText.require(lock.method),
                    isOn: Binding(get: { requestedOn ?? lock.isOn }, set: { change(to: $0) })
                )
                .disabled(lock.method == nil || isChanging)
            } header: {
                SettingsHelp(AppLockText.help(lock.method))
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { lock.refreshMethod() }
            }
            Section {
                Picker(
                    AppLockText.requireAfter,
                    selection: Binding(get: { requestedDelay ?? lock.delay }, set: { change(to: $0) })
                ) {
                    ForEach(AppLockDelay.allCases, id: \.self) { Text(AppLockText.delay($0)).tag($0) }
                }
                .disabled(!lock.isOn || isChanging)
            } header: {
                SettingsHelp(AppLockText.requireAfterHelp)
            }
        }

        private func change(to isOn: Bool) {
            guard !isChanging, isOn != lock.isOn else { return }
            requestedOn = isOn
            apply { await lock.setOn(isOn) }
        }

        private func change(to delay: AppLockDelay) {
            guard !isChanging, delay != lock.delay else { return }
            requestedDelay = delay
            apply { await lock.setDelay(delay) }
        }

        private func apply(_ change: @escaping () async -> Bool) {
            Task {
                if await change() {
                    analytics.send(.settingChanged(.appLock(AppLockChoice(lock.activeDelay))))
                }
                requestedOn = nil
                requestedDelay = nil
            }
        }
    }
#endif
