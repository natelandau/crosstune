import CrosstuneAuth
import Foundation

extension AppLock {
    /// A lock whose system prompts use the app's words.
    public convenience init(
        defaults: UserDefaults = .standard, check: any DeviceOwnerCheck = LocalAuthenticationCheck(),
        method: @escaping @MainActor () -> DeviceOwnerMethod? = { DeviceOwnerMethod.current() }
    ) {
        self.init(
            defaults: defaults, check: check, method: method, unlockReason: AppLockText.unlockReason,
            changeReason: AppLockText.changeReason)
    }
}
