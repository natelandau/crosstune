import CrosstuneStore
import Foundation
import Observation

/// The signed-in account's plan and the recordings it plays, kept current as the store changes and
/// as the clock passes the entitlements row's next turning point. One per store, so another
/// account's plan never carries over.
@MainActor
@Observable
public final class PlanModel {
    public private(set) var plan: Plan = .unknown
    /// The recordings ``plan`` plays, judged with it, so the two never disagree.
    public private(set) var playing: PlayingRecordings = .unknown
    /// How many recordings the free plan plays, as the account's row says, whatever its plan is now.
    public var freeRecordingLimit: Int {
        Int(inputs.value?.entitlement?.freeRecordingLimit ?? Entitlement.defaultFreeRecordingLimit)
    }
    /// Whether the first read of the store has been judged, so unknown is not claimed before it has.
    public private(set) var isLoaded = false
    /// The recordings and scans the server refused for the free plan, which wait on this device.
    public var localOnlyRows: Set<String> { holds.value }

    /// What the plan is judged from, read in one transaction so a limit never meets recordings from
    /// another moment.
    private struct Inputs: Equatable, Sendable {
        /// The stored row, nil until the first pull that carries it.
        let entitlement: Entitlement?
        /// The device's purchase, read only for the device store.
        let devicePremium: DevicePremium?
        let recordings: [RecordingLimitRow]
    }

    private let isDevice: Bool
    private let inputs: LiveQuery<Inputs?>
    private let holds: LiveQuery<Set<String>>
    private let now: @MainActor () -> Date
    private let sleep: @MainActor (TimeInterval) async throws -> Void
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    private let notifications: NotificationCenter
    @ObservationIgnored private var clockObserver: (any NSObjectProtocol)?

    /// - Parameter notifications: Where the system says its clock was set.
    public init(
        store: CrosstuneStore,
        now: @escaping @MainActor () -> Date = Date.init,
        sleep: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        notifications: NotificationCenter = .default
    ) {
        let isDevice = store.isDevice
        self.isDevice = isDevice
        self.now = now
        self.sleep = sleep
        self.notifications = notifications
        let inputs = LiveQuery<Inputs?>(store, initial: nil) { db in
            Inputs(
                entitlement: isDevice ? nil : try Entitlement.current(db),
                devicePremium: isDevice ? try DevicePremium.current(db) : nil,
                recordings: try RecordingLimitRow.fetchAllRecordings(db))
        }
        self.inputs = inputs
        holds = LiveQuery<Set<String>>(store, initial: []) { db in try StoreWriter.localOnlyRows(in: db) }
        following = Task { [weak self] in
            for await _ in Observations({ @MainActor in inputs.value }) {
                self?.judge()
            }
        }
        // The timer sleeps for an interval, so a clock set by hand or by the network would leave
        // it waking at the wrong instant.
        clockObserver = notifications.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: nil) {
            [weak self] _ in
            Task { @MainActor in self?.judge() }
        }
    }

    isolated deinit {
        following?.cancel()
        timer?.cancel()
        if let clockObserver { notifications.removeObserver(clockObserver) }
    }

    /// Judges the plan again from the clock, for when time may have passed unseen, such as while
    /// the app was in the background.
    public func judgeAgain() {
        judge()
    }

    /// Judges the plan now and sets one timer for the next instant the answer changes, replacing
    /// any timer set for an older row. Before the first read there is nothing to judge.
    private func judge() {
        timer?.cancel()
        timer = nil
        guard let inputs = inputs.value else { return }
        let instant = now()
        let judged =
            isDevice ? Plan.forDevice(inputs.devicePremium, now: instant) : Plan.from(inputs.entitlement, now: instant)
        plan = judged
        playing = PlayingRecordings.from(
            rows: inputs.recordings, limit: judged.recordingLimit, countsUnaccepted: isDevice)
        isLoaded = true
        let nextChange =
            isDevice
            ? PlanRules.nextChange(devicePremium: inputs.devicePremium, now: instant)
            : PlanRules.nextChange(inputs.entitlement, now: instant)
        guard let next = nextChange else { return }
        timer = Task { [weak self, sleep] in
            do {
                try await sleep(next.timeIntervalSince(instant))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.judge()
        }
    }
}

@MainActor
extension PlanModel? {
    /// The recordings that play. Until a plan model is around the plan is unknown, which plays all.
    var playing: PlayingRecordings { self?.playing ?? .unknown }

    /// How many recordings the free plan plays.
    var freeRecordingLimit: Int { self?.freeRecordingLimit ?? Int(Entitlement.defaultFreeRecordingLimit) }
}
