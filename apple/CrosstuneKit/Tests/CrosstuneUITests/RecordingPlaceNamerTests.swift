import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import MapKit
import Synchronization
import Testing

@testable import CrosstuneUI

private let fix = Coordinate(lat: 36.66, lon: -80.92, accuracyM: 14)
private let grayson = PlaceAddress(
    name: "113 E Grayson St", countryCode: "US", country: "United States",
    formattedAddressLines: ["113 E Grayson St", "Galax, VA  24333", "United States"],
    fullThoroughfare: "113 E Grayson St", locality: "Galax", administrativeAreaCode: "VA", postCode: "24333")

/// A wait the test ends by hand, so a retry never depends on how long a runner takes.
private final class HeldSleep: Sendable {
    private let waiting = Mutex<[CheckedContinuation<Void, any Error>]>([])

    var count: Int { waiting.withLock { $0.count } }

    func sleep(_: Duration) async throws {
        try await withCheckedThrowingContinuation { continuation in waiting.withLock { $0.append(continuation) } }
    }

    func release() {
        let all = waiting.withLock { held in
            defer { held = [] }
            return held
        }
        for continuation in all { continuation.resume() }
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1))) struct RecordingPlaceNamerTests {
    private let root = TemporaryRoot()

    private func capture(_ store: CrosstuneStore, _ ids: [String]) async throws {
        let commands = Commands(store: store)
        for id in ids {
            try await commands.beginCapture(id, fileName: "\(id).aac", tuneID: nil, recordedAt: noon)
            try await commands.finishCapture(id, fileName: "\(id).m4a", bytes: 1, durationMs: 1, coordinate: fix)
        }
    }

    private func queue(_ store: CrosstuneStore) async throws -> [PlaceToName] {
        try await store.meta(.placesToName, as: [PlaceToName].self) ?? []
    }

    private func name(_ store: CrosstuneStore, _ id: String) async throws -> String? {
        try await store.read { db in try Recording.fetchOne(db, key: id)?.placeName }
    }

    @Test func namesQueuedRecordingsOneAtATime() async throws {
        let store = try root.open()
        try await capture(store, ["r1", "r2"])
        let running = Mutex((now: 0, most: 0))
        let lookup = DevicePlaceLookup(
            geocode: { _ in
                running.withLock {
                    $0.now += 1
                    $0.most = max($0.most, $0.now)
                }
                defer { running.withLock { $0.now -= 1 } }
                try await Task.sleep(for: .milliseconds(5))
                return grayson
            }, homeCountryCode: { nil })
        let task = Task { await RecordingPlaceNamer(store: store, lookup: lookup).run() }
        defer { task.cancel() }

        try await eventually { try await queue(store).isEmpty }

        #expect(try await name(store, "r1") == "113 E Grayson St, Galax, VA")
        #expect(try await name(store, "r2") == "113 E Grayson St, Galax, VA")
        #expect(running.withLock { $0.most } == 1)
    }

    @Test func throttledLookupKeepsTheQueue() async throws {
        let store = try root.open()
        try await capture(store, ["r1", "r2"])
        let calls = Mutex(0)
        let lookup = DevicePlaceLookup(
            geocode: { _ in
                let call = calls.withLock { count in
                    count += 1
                    return count
                }
                if call == 1 { throw MKError(.loadingThrottled) }
                return grayson
            }, homeCountryCode: { nil })
        let sleep = HeldSleep()
        let namer = RecordingPlaceNamer(store: store, lookup: lookup, retryAfter: .seconds(60), sleep: sleep.sleep)
        let task = Task { await namer.run() }
        defer { task.cancel() }

        try await eventually { sleep.count == 1 }

        #expect(calls.withLock { $0 } == 1)
        #expect(try await queue(store).map(\.recordingID) == ["r1", "r2"])

        sleep.release()
        try await eventually { try await queue(store).isEmpty }
        #expect(try await name(store, "r1") == "113 E Grayson St, Galax, VA")
    }

    @Test func noPlaceLeavesTheQueue() async throws {
        let store = try root.open()
        try await capture(store, ["r1"])
        let lookup = DevicePlaceLookup(geocode: { _ in nil }, homeCountryCode: { nil })
        let task = Task { await RecordingPlaceNamer(store: store, lookup: lookup).run() }
        defer { task.cancel() }

        try await eventually { try await queue(store).isEmpty }

        #expect(try await name(store, "r1") == nil)
    }

    @Test func failingPlaceDoesNotHoldBackTheRest() async throws {
        let store = try root.open()
        try await capture(store, ["r1"])
        let elsewhere = Coordinate(lat: 40, lon: -74, accuracyM: 14)
        try await Commands(store: store).beginCapture("r2", fileName: "r2.aac", tuneID: nil, recordedAt: noon)
        try await Commands(store: store).finishCapture(
            "r2", fileName: "r2.m4a", bytes: 1, durationMs: 1, coordinate: elsewhere)
        let lookup = DevicePlaceLookup(
            geocode: { point in
                if point.lat == fix.lat { throw MKError(.serverFailure) }
                return grayson
            }, homeCountryCode: { nil })
        let sleep = HeldSleep()
        let namer = RecordingPlaceNamer(store: store, lookup: lookup, sleep: sleep.sleep)
        let task = Task { await namer.run() }
        defer { task.cancel() }

        try await eventually { sleep.count == 1 }
        sleep.release()

        try await eventually { try await name(store, "r2") != nil }
        #expect(try await queue(store).map(\.recordingID) == ["r1"])
    }
}
