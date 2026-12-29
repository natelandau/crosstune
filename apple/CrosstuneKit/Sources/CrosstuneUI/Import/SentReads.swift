import CrosstuneSync
import Foundation
import Observation

/// The photos and texts that were sent to AI and have no answer yet.
///
/// A read is paid for once it is sent, so its answer must not be lost while the app is in the
/// background. This holds background time for as long as any read is out, and lets nothing new go out
/// before the app returns.
@MainActor
@Observable
final class SentReads {
    private var ids: Set<UUID> = []
    /// Takes background time from the system. A test counts the holds.
    @ObservationIgnored var holdBackgroundTime: BackgroundTimeHolder = DeviceBackgroundTime.holder
    /// Runs when the app returns from the background, before anything that waited for it goes on.
    @ObservationIgnored var appWillGoOn: () -> Void = {}
    @ObservationIgnored private var hold: (any BackgroundTimeHold)?
    @ObservationIgnored private var isInBackground = false
    /// How often the app has returned from the background.
    @ObservationIgnored private(set) var returnCount = 0
    /// The sends that wait until the app returns.
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []

    var isEmpty: Bool { ids.isEmpty }

    /// Asks `isAllowed` right before the read with this ID is sent, and counts the read as out after a
    /// yes. A read that a busy API told to wait asks again, and is not out until then.
    func send(_ id: UUID, ifAllowed isAllowed: () async -> Bool) async -> Bool {
        didEnd(id)
        guard await isAllowed() else { return false }
        ids.insert(id)
        if hold == nil { hold = holdBackgroundTime("Read an import with AI") }
        return true
    }

    /// Call it on every path once a read has its answer, failed, or was not sent.
    func didEnd(_ id: UUID) {
        ids.remove(id)
        if ids.isEmpty { endHold() }
    }

    /// Lets every read go, once the import that waits for them is over.
    func drop() {
        ids = []
        endHold()
        resumeWaiters()
    }

    /// Says whether the app has gone to the background or has returned from it.
    func appDidMove(toBackground isInBackground: Bool) {
        guard isInBackground != self.isInBackground else { return }
        self.isInBackground = isInBackground
        guard !isInBackground else { return }
        returnCount += 1
        // The time of the hold can have run out, which ends it for good.
        if hold != nil {
            endHold()
            hold = holdBackgroundTime("Read an import with AI")
        }
        appWillGoOn()
        resumeWaiters()
    }

    /// Returns once the app is not in the background, or once the reads are dropped, and says whether
    /// it had to wait.
    func waitForReturn() async -> Bool {
        guard isInBackground else { return false }
        await withCheckedContinuation { waiters.append($0) }
        return true
    }

    private func endHold() {
        hold?.end()
        hold = nil
    }

    private func resumeWaiters() {
        let waiting = waiters
        waiters = []
        for waiter in waiting { waiter.resume() }
    }
}
