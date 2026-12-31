import Foundation
import Observation

/// How long the person can be away from the app before it locks.
public enum AppLockDelay: String, CaseIterable, Sendable {
    case immediately
    case fifteenMinutes
    case thirtyMinutes
    case oneHour

    public var duration: Duration {
        switch self {
        case .immediately: .zero
        case .fifteenMinutes: .seconds(15 * 60)
        case .thirtyMinutes: .seconds(30 * 60)
        case .oneHour: .seconds(60 * 60)
        }
    }
}

/// Decides when the app is locked behind the device owner check, and holds the setting that turns
/// the lock on. Keep one for the app, so one unlock opens every window.
@MainActor @Observable public final class AppLock {
    public nonisolated static let onStorageKey = "crosstune.appLock"
    public nonisolated static let delayStorageKey = "crosstune.appLockDelay"

    /// How this device proves its owner, read again each time the app comes back. Nil with no passcode.
    public private(set) var method: DeviceOwnerMethod?
    public private(set) var delay: AppLockDelay
    public private(set) var isLocked = false
    /// Whether the last check ended without opening the app, so the person has to ask for the next.
    public private(set) var offersUnlock = false
    @ObservationIgnored private var isChecking = false
    private var isStoredOn: Bool

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let check: any DeviceOwnerCheck
    @ObservationIgnored private let readMethod: @MainActor () -> DeviceOwnerMethod?
    @ObservationIgnored private let now: () -> ContinuousClock.Instant
    @ObservationIgnored private let unlockReason: String
    @ObservationIgnored private let changeReason: String

    /// When the app went to the background, on a clock that runs while the device sleeps and that
    /// a change to the date does not move.
    @ObservationIgnored private var leftAt: ContinuousClock.Instant?
    /// Whether the next activation asks by itself. Only a launch or the background allows it, since
    /// the system prompt makes the app inactive and active again, and would otherwise reopen itself.
    @ObservationIgnored private var asksWhenActive = true
    @ObservationIgnored private var isActive = false

    /// - Parameters:
    ///   - unlockReason: Shown in the system prompt that opens the app.
    ///   - changeReason: Shown in the system prompt that changes the setting.
    public init(
        defaults: UserDefaults = .standard,
        check: any DeviceOwnerCheck = LocalAuthenticationCheck(),
        method: @escaping @MainActor () -> DeviceOwnerMethod? = { DeviceOwnerMethod.current() },
        now: @escaping () -> ContinuousClock.Instant = { .now },
        unlockReason: String, changeReason: String
    ) {
        self.defaults = defaults
        self.check = check
        readMethod = method
        self.now = now
        self.unlockReason = unlockReason
        self.changeReason = changeReason
        self.method = method()
        isStoredOn = defaults.bool(forKey: Self.onStorageKey)
        delay = Self.storedDelay(in: defaults)
        isLocked = isOn
    }

    /// Whether the lock is on. A device with no passcode has nothing to unlock with, so it is off there.
    public var isOn: Bool { isStoredOn && method != nil }

    public nonisolated static func storedDelay(in defaults: UserDefaults) -> AppLockDelay {
        defaults.string(forKey: delayStorageKey).flatMap(AppLockDelay.init(rawValue:)) ?? .fifteenMinutes
    }

    /// Turns the lock on or off once the owner check passes. Returns whether it did.
    public func setOn(_ on: Bool) async -> Bool {
        guard await confirmChange() else { return false }
        isStoredOn = on
        defaults.set(on, forKey: Self.onStorageKey)
        return true
    }

    /// Changes the time away once the owner check passes. Returns whether it did.
    public func setDelay(_ delay: AppLockDelay) async -> Bool {
        guard await confirmChange() else { return false }
        self.delay = delay
        defaults.set(delay.rawValue, forKey: Self.delayStorageKey)
        return true
    }

    private func confirmChange() async -> Bool {
        guard method != nil else { return false }
        return await check.confirm(reason: changeReason)
    }

    /// Call it when every window is in the background.
    public func leftForeground() {
        isActive = false
        asksWhenActive = true
        offersUnlock = false
        if leftAt == nil { leftAt = now() }
    }

    /// Call it before the first window comes back on screen, so a locked app never shows content.
    public func returned() {
        method = readMethod()
        guard let leftAt else { return }
        self.leftAt = nil
        if isOn, now() - leftAt >= delay.duration { isLocked = true }
    }

    /// Call it when a window becomes active. Asks once for a locked app, however many windows call.
    public func becameActive() async {
        isActive = true
        method = readMethod()
        await askIfAllowed()
    }

    /// Asks for the owner check and opens the app when it passes.
    public func unlock() async {
        guard isLocked, !isChecking else { return }
        guard method != nil else {
            isLocked = false
            return
        }
        isChecking = true
        offersUnlock = false
        let passed = await check.confirm(reason: unlockReason)
        isChecking = false
        if passed {
            isLocked = false
        } else {
            // The person left during the check and is already back, so the next check is still owed.
            offersUnlock = !asksWhenActive
            await askIfAllowed()
        }
    }

    private func askIfAllowed() async {
        guard isActive, asksWhenActive, !isChecking else { return }
        asksWhenActive = false
        await unlock()
    }
}
