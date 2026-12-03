import CrosstuneCommands
import CrosstuneStore
import MapKit
import Synchronization
import Testing

@testable import CrosstuneUI

private let galax = Coordinate(lat: 36.66, lon: -80.92)
private let grayson = PlaceAddress(
    name: "113 E Grayson St", countryCode: "US", country: "United States",
    formattedAddressLines: ["113 E Grayson St", "Galax, VA  24333", "United States"],
    fullThoroughfare: "113 E Grayson St", locality: "Galax", administrativeAreaCode: "VA", postCode: "24333")

struct DevicePlaceLookupTests {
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
}
