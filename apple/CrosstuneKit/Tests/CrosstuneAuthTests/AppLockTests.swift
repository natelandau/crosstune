import CrosstuneTestSupport
import Foundation
import Testing

@testable import CrosstuneAuth

@MainActor
@Suite struct AppLockTests {
    /// Answers owner checks in turn, holding each one while `isHeld`.
    @MainActor final class ScriptedCheck: DeviceOwnerCheck {
        private var answers: [Bool]
        private(set) var calls = 0
        var isHeld = false
        private var held: CheckedContinuation<Void, Never>?

        init(_ answers: [Bool]) { self.answers = answers }

        func confirm(reason: String) async -> Bool {
            calls += 1
            if isHeld { await withCheckedContinuation { held = $0 } }
            return answers.isEmpty ? false : answers.removeFirst()
        }

        func release() {
            isHeld = false
            held?.resume()
            held = nil
        }
    }

    @MainActor final class Device {
        var method: DeviceOwnerMethod? = .faceID
        var now = ContinuousClock.now
    }

    private let suite = TemporaryDefaults("AppLockTests")
    private let device = Device()

    private func lock(_ check: ScriptedCheck = ScriptedCheck([])) -> AppLock {
        AppLock(
            defaults: suite.defaults, check: check, method: { [device] in device.method },
            now: { [device] in device.now }, unlockReason: "unlock", changeReason: "change")
    }

    /// A lock that is on and that the person has just opened, whose later checks give `answers`.
    private func openedLock(delay: AppLockDelay = .immediately, then answers: [Bool] = []) async -> (
        AppLock, ScriptedCheck
    ) {
        let check = ScriptedCheck([true, true] + answers)
        let lock = lock(check)
        _ = await lock.setOn(true)
        _ = await lock.setDelay(delay)
        return (lock, check)
    }

    @Test func offByDefaultWithFifteenMinutes() {
        let lock = lock()
        #expect(!lock.isOn)
        #expect(lock.delay == .fifteenMinutes)
        #expect(!lock.isLocked)
    }

    @Test(
        arguments: [
            (.immediately, 0, true), (.fifteenMinutes, 899, false), (.fifteenMinutes, 900, true),
            (.thirtyMinutes, 1799, false), (.thirtyMinutes, 1800, true), (.oneHour, 3599, false),
            (.oneHour, 3600, true),
        ] as [(AppLockDelay, Int, Bool)])
    func locksOnceTheTimeAwayReachesTheDelay(delay: AppLockDelay, secondsAway: Int, locks: Bool) async {
        let (lock, _) = await openedLock(delay: delay)
        lock.leftForeground()
        device.now += .seconds(secondsAway)
        lock.returned()
        #expect(lock.isLocked == locks)
    }

    @Test func aNewProcessStartsLockedWhileTheLockIsOn() async {
        _ = await openedLock(delay: .oneHour)
        #expect(lock().isLocked)
    }

    /// A launch before the device's first unlock cannot read the stored settings.
    @Test func aSettingUnreadableAtLaunchLocksOnceItCanBeRead() async {
        let launchedEarly = lock(ScriptedCheck([true]))
        #expect(!launchedEarly.isLocked)
        _ = await openedLock(delay: .oneHour)
        launchedEarly.returned()
        #expect(launchedEarly.isLocked)
        #expect(launchedEarly.delay == .oneHour)
        await launchedEarly.becameActive()
        #expect(!launchedEarly.isLocked)
    }

    @Test func theAppNeverLocksWhileTheLockIsOff() {
        let lock = lock()
        lock.leftForeground()
        device.now += .seconds(7200)
        lock.returned()
        #expect(!lock.isLocked)
    }

    /// The Face ID prompt and Control Center make the app inactive without the background.
    @Test func inactiveWithoutTheBackgroundIsNotTimeAway() async {
        let (lock, _) = await openedLock()
        lock.returned()
        #expect(!lock.isLocked)
    }

    @Test func aCanceledCheckAsksAgainOnlyAfterTheBackground() async {
        let (lock, check) = await openedLock(then: [false, true])
        let settled = check.calls
        lock.leftForeground()
        lock.returned()
        await lock.becameActive()
        await lock.becameActive()
        #expect(check.calls == settled + 1)
        #expect(lock.isLocked)

        lock.leftForeground()
        lock.returned()
        await lock.becameActive()
        #expect(check.calls == settled + 2)
        #expect(!lock.isLocked)
    }

    /// The system can report the check it canceled only after the person is back.
    @Test func leavingDuringACheckAsksAgainOnReturn() async throws {
        let (lock, check) = await openedLock(then: [false, true])
        let settled = check.calls
        lock.leftForeground()
        lock.returned()
        check.isHeld = true
        let first = Task { await lock.becameActive() }
        try await eventually { check.calls > settled }

        lock.leftForeground()
        lock.returned()
        await lock.becameActive()
        check.release()
        await first.value

        #expect(check.calls == settled + 2)
        #expect(!lock.isLocked)
    }

    @Test func windowsActiveTogetherAskOnce() async throws {
        let (lock, check) = await openedLock(then: [false, true])
        let settled = check.calls
        lock.leftForeground()
        lock.returned()
        check.isHeld = true
        let first = Task { await lock.becameActive() }
        try await eventually { check.calls > settled }
        await lock.becameActive()
        check.release()
        await first.value
        #expect(check.calls == settled + 1)
    }

    /// Unlock shows only once a check has ended without opening the app, never while one is due.
    @Test func unlockIsOfferedOnlyAfterACheckFails() async {
        let (lock, _) = await openedLock(then: [false, true])
        lock.leftForeground()
        lock.returned()
        #expect(!lock.offersUnlock)
        await lock.becameActive()
        #expect(lock.offersUnlock)

        lock.leftForeground()
        lock.returned()
        #expect(!lock.offersUnlock)
        await lock.becameActive()
        #expect(!lock.isLocked)
        #expect(!lock.offersUnlock)
    }

    @Test func aRemovedPasscodeOpensTheAppAndTurnsTheLockOff() async {
        let (lock, check) = await openedLock()
        let settled = check.calls
        lock.leftForeground()
        lock.returned()
        #expect(lock.isLocked)
        device.method = nil
        await lock.becameActive()
        #expect(!lock.isLocked)
        #expect(!lock.isOn)
        #expect(check.calls == settled)
    }

    @Test func aRefusedCheckLeavesTheSettingUnchanged() async {
        let lock = lock(ScriptedCheck([false, false]))
        #expect(await lock.setOn(true) == false)
        #expect(await lock.setDelay(.oneHour) == false)
        let reopened = self.lock()
        #expect(!reopened.isOn)
        #expect(reopened.delay == .fifteenMinutes)
    }

    @Test func aPassedCheckStoresTheSetting() async {
        let (lock, _) = await openedLock(delay: .oneHour)
        #expect(lock.isOn)
        let reopened = self.lock()
        #expect(reopened.isOn)
        #expect(reopened.delay == .oneHour)
    }

    @Test func aDeviceWithNoPasscodeCannotTurnTheLockOn() async {
        device.method = nil
        let check = ScriptedCheck([true])
        let lock = lock(check)
        #expect(await lock.setOn(true) == false)
        #expect(!lock.isOn)
        #expect(check.calls == 0)
    }
}
