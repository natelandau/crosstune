import CrosstuneCommands
import CrosstuneStore
import Foundation
import GRDB
import os

/// Names the places of recordings whose location this device set, on this device, one at a time,
/// while the store is open. A recording waits in the store's queue until it is named, found to
/// have no place, or given a place by hand, so a name the device could not look up offline is
/// looked up later.
@MainActor
public final class RecordingPlaceNamer {
    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "place-namer")

    private let store: CrosstuneStore
    private let lookup: DevicePlaceLookup
    private let retryAfter: Duration
    private let sleep: @Sendable (Duration) async throws -> Void
    /// Recordings whose last lookup could not be made. A pass tries them last, so one place that
    /// keeps failing never holds back the rest.
    private var failed: Set<String> = []

    /// - Parameters:
    ///   - retryAfter: How long to wait after a lookup could not be made before trying again,
    ///     unless the queue changes first.
    ///   - sleep: Waits out `retryAfter`.
    public init(
        store: CrosstuneStore, lookup: DevicePlaceLookup = .shared, retryAfter: Duration = .seconds(60),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.store = store
        self.lookup = lookup
        self.retryAfter = retryAfter
        self.sleep = sleep
    }

    /// Names queued places until the calling task is cancelled.
    public func run() async {
        let (wakes, wake) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let changes = ValueObservation.tracking { try StoreWriter.placesToName(in: $0) }.removeDuplicates()
            .values(in: store.database)
        let watcher = Task {
            do {
                for try await _ in changes { wake.yield() }
            } catch {
                Self.logger.error("Watching the places to name stopped: \(error)")
            }
        }
        var retry: Task<Void, Never>?
        defer {
            watcher.cancel()
            retry?.cancel()
        }
        for await _ in wakes {
            retry?.cancel()
            retry = nil
            guard await namePass() else {
                let sleep = sleep
                let retryAfter = retryAfter
                retry = Task {
                    guard (try? await sleep(retryAfter)) != nil else { return }
                    wake.yield()
                }
                continue
            }
        }
    }

    /// Names every queued place in turn. Returns false when a lookup could not be made, which
    /// leaves that place and the rest queued.
    private func namePass() async -> Bool {
        let commands = Commands(store: store)
        var current: PlaceToName?
        do {
            let queued = try await store.read({ db in try StoreWriter.placesToName(in: db) })
            let ordered =
                queued.filter { !failed.contains($0.recordingID) } + queued.filter { failed.contains($0.recordingID) }
            for entry in ordered {
                guard !Task.isCancelled else { return true }
                current = entry
                if let name = try await lookup.recordingName(at: entry.place, accuracyM: entry.place.accuracyM) {
                    try await commands.namePlace(entry, name: name)
                } else {
                    try await commands.dropPlaceToName(entry)
                }
                failed.remove(entry.recordingID)
            }
        } catch is DevicePlaceLookup.Unavailable {
            if let current { failed.insert(current.recordingID) }
            return false
        } catch is CancellationError {
            return true
        } catch {
            Self.logger.error("Naming a recording's place failed: \(error)")
        }
        return true
    }
}
