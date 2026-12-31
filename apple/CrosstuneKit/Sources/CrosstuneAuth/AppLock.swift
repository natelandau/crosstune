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
    nonisolated static let onStorageKey = "crosstune.appLock"
    nonisolated static let delayStorageKey = "crosstune.appLockDelay"

    /// How this device proves its owner, nil with no passcode. Read as needed while the lock is on,
    /// since each read asks the system. While it is off, call ``refreshMethod()`` before showing it.
    public private(set) var method: DeviceOwnerMethod?
    public private(set) var delay: AppLockDelay
    public private(set) var isLocked = false
    private var isChecking = false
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
    private var asksWhenActive = true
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
        let storedDelay = Self.storedActiveDelay(in: defaults)
        isStoredOn = storedDelay != nil
        self.method = storedDelay == nil ? nil : method()
        delay = Self.storedDelay(in: defaults)
        isLocked = isOn
    }

    /// Whether the lock is on. A device with no passcode has nothing to unlock with, so it is off there.
    public var isOn: Bool { isStoredOn && method != nil }

    /// How long the app waits before it locks, or nil while the lock is off.
    public var activeDelay: AppLockDelay? { isOn ? delay : nil }

    /// Whether the last check ended without opening the app, so the person has to ask for the next.
    public var offersUnlock: Bool { isLocked && !isChecking && !asksWhenActive }

    /// The chosen time as this device stores it, nil while the switch is off.
    public nonisolated static func storedActiveDelay(in defaults: UserDefaults) -> AppLockDelay? {
        defaults.bool(forKey: onStorageKey) ? storedDelay(in: defaults) : nil
    }

    private nonisolated static func storedDelay(in defaults: UserDefaults) -> AppLockDelay {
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

    /// Reads the method again. Call it when a screen that names it shows, since the person can add
    /// or remove a passcode while the app is away.
    public func refreshMethod() {
        let current = readMethod()
        if method != current { method = current }
    }

    /// Takes up a lock that is stored on but was not read at launch. The system can launch the app
    /// before the device's first unlock, when the stored settings cannot be read yet.
    private func readStoredLockIfOff() {
        guard !isStoredOn, let storedDelay = Self.storedActiveDelay(in: defaults) else { return }
        isStoredOn = true
        delay = storedDelay
        refreshMethod()
        isLocked = isOn
    }

    private func confirmChange() async -> Bool {
        refreshMethod()
        guard method != nil else { return false }
        return await check.confirm(reason: changeReason)
    }

    /// Call it when every window is in the background.
    public func leftForeground() {
        isActive = false
        asksWhenActive = true
        if leftAt == nil { leftAt = now() }
    }

    /// Call it before the first window comes back on screen, so a locked app never shows content.
    public func returned() {
        readStoredLockIfOff()
        if isStoredOn { refreshMethod() }
        guard let leftAt else { return }
        self.leftAt = nil
        if isOn, now() - leftAt >= delay.duration { isLocked = true }
    }

    /// Call it when the app becomes active. Asks once for a locked app, however often it is called.
    public func becameActive() async {
        isActive = true
        readStoredLockIfOff()
        if isStoredOn { refreshMethod() }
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
        let passed = await check.confirm(reason: unlockReason)
        isChecking = false
        if passed {
            isLocked = false
        } else {
            // The person left during the check and is already back, so the next check is still owed.
            await askIfAllowed()
        }
    }

    private func askIfAllowed() async {
        guard isActive, asksWhenActive, !isChecking else { return }
        asksWhenActive = false
        await unlock()
    }
}
