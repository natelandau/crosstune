import CrosstuneCommands
import CrosstuneStore
import CrosstuneTestSupport
import MapKit
import Synchronization
import Testing

@testable import CrosstuneUI

private let galax = Coordinate(lat: 36.66, lon: -80.92)
private let grayson = PlaceAddress(
    name: "113 E Grayson St", countryCode: "US", country: "United States",
    formattedAddressLines: ["113 E Grayson St", "Galax, VA  24333", "United States"],
    fullThoroughfare: "113 E Grayson St", locality: "Galax", administrativeAreaCode: "VA", postCode: "24333")

@Suite(.timeLimit(.minutes(1))) struct DevicePlaceLookupTests {
    @Test func pinIsNamedWithTheStreetTier() async {
        let lookup = DevicePlaceLookup(geocode: { _ in grayson }, homeCountryCode: { nil })

        let place = await lookup.reversePlace(at: galax)

        #expect(place == ReversedPlace(name: "113 E Grayson St, Galax, VA", address: "113 E Grayson St, Galax, VA"))
    }

    @Test func noPlaceGivesNil() async throws {
        let lookup = DevicePlaceLookup(geocode: { _ in nil }, homeCountryCode: { nil })

        #expect(await lookup.reversePlace(at: galax) == nil)
        #expect(try await lookup.recordingName(at: galax, accuracyM: 10) == nil)
    }

    @Test func throttleThrowsUnavailable() async {
        let lookup = DevicePlaceLookup(geocode: { _ in throw MKError(.loadingThrottled) }, homeCountryCode: { nil })

        await #expect(throws: DevicePlaceLookup.Unavailable.self) {
            try await lookup.recordingName(at: galax, accuracyM: 10)
        }
        #expect(await lookup.reversePlace(at: galax) == nil)
    }

    @Test func homeCountryComesFromTheDeviceRegion() async {
        let berlin = PlaceAddress(
            countryCode: "DE", country: "Allemagne",
            formattedAddressLines: ["Hauptstrasse 5", "10115 Berlin", "Allemagne"],
            fullThoroughfare: "Hauptstrasse 5", locality: "Berlin", postCode: "10115")
        let home = DevicePlaceLookup(geocode: { _ in berlin }, homeCountryCode: { "de" })
        let abroad = DevicePlaceLookup(geocode: { _ in berlin }, homeCountryCode: { "FR" })

        #expect(await home.reversePlace(at: galax)?.address == "Hauptstrasse 5, Berlin")
        #expect(await abroad.reversePlace(at: galax)?.address == "Hauptstrasse 5, Berlin, Allemagne")
    }

    @Test func sendsOneRequestAtATime() async {
        let running = Mutex((now: 0, most: 0))
        let lookup = DevicePlaceLookup(
            geocode: { _ in
                running.withLock {
                    $0.now += 1
                    $0.most = max($0.most, $0.now)
                }
                try await Task.sleep(for: .milliseconds(20))
                running.withLock { $0.now -= 1 }
                return grayson
            }, homeCountryCode: { nil })

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 { group.addTask { _ = await lookup.reversePlace(at: galax) } }
        }

        #expect(running.withLock { $0.most } == 1)
    }

    @Test func cancelledRequestNeverReachesAppleMaps() async throws {
        let asked = Mutex<[Coordinate]>([])
        let gate = Mutex<CheckedContinuation<Void, Never>?>(nil)
        let lookup = DevicePlaceLookup(
            geocode: { point in
                let isFirst = asked.withLock { asked in
                    asked.append(point)
                    return asked.count == 1
                }
                if isFirst { await withCheckedContinuation { held in gate.withLock { $0 = held } } }
                return grayson
            }, homeCountryCode: { nil })
        let later = Coordinate(lat: 40, lon: -74)

        let first = Task { await lookup.reversePlace(at: galax) }
        try await eventually { gate.withLock { $0 != nil } }
        let stale = Task { await lookup.reversePlace(at: later) }
        stale.cancel()
        gate.withLock { $0?.resume() }
        _ = await first.value
        #expect(await stale.value == nil)
        _ = await lookup.reversePlace(at: galax)

        #expect(asked.withLock { $0 } == [galax, galax])
    }
}
