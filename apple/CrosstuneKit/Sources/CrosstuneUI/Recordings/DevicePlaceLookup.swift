import CrosstuneCommands
import CrosstuneStore
import Foundation
import MapKit
import os

extension PlaceAddress {
    /// What `item` says about its place, by the names Apple Maps' server API uses.
    // Only the deprecated placemark carries the US state code the name rule needs, and the
    // street on its own; nothing that replaces it does.
    @diagnose(DeprecatedDeclaration, as: ignored)
    init(_ item: MKMapItem) {
        let placemark = item.placemark
        self.init(
            name: item.name, countryCode: placemark.isoCountryCode, country: placemark.country,
            formattedAddressLines: item.address?.fullAddress.split(whereSeparator: \.isNewline).map(String.init),
            // The postal street is the street line in the country's own order, as the API's
            // `fullThoroughfare` is.
            fullThoroughfare: placemark.postalAddress?.street.replacing("\n", with: ", "),
            thoroughfare: placemark.thoroughfare, subLocality: placemark.subLocality,
            areasOfInterest: placemark.areasOfInterest, locality: placemark.locality,
            administrativeAreaCode: placemark.administrativeArea, postCode: placemark.postalCode)
    }
}

/// Names points on this device with Apple Maps, as the API names them, so naming a place needs
/// neither an account nor the server.
public actor DevicePlaceLookup {
    /// The place at a point, nil where there is none. Throws when the lookup cannot be made.
    public typealias Geocode = @Sendable (Coordinate) async throws -> PlaceAddress?

    /// The lookup could not be made: no network, or Apple Maps asked the app to slow down.
    public struct Unavailable: Error, CustomStringConvertible {
        public let description: String
    }

    private static let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "place-lookup")

    /// The one lookup the whole app shares, so its requests go one at a time.
    public static let shared = DevicePlaceLookup()

    /// Apple Maps on this device, answering in English as the API does.
    public static let mapKit: Geocode = { point in try await mapKitPlace(at: point) }

    private let geocode: Geocode
    private let homeCountryCode: @Sendable () -> String?
    /// The request before the newest, which the next one waits for.
    private var previous: Task<Void, Never>?

    /// - Parameter homeCountryCode: The country an address leaves out, as a two-letter code.
    public init(
        geocode: @escaping Geocode = DevicePlaceLookup.mapKit,
        homeCountryCode: @escaping @Sendable () -> String? = { Locale.current.region?.identifier }
    ) {
        self.geocode = geocode
        self.homeCountryCode = homeCountryCode
    }

    /// The name and address a dropped pin at `point` takes, or nil when there is no place there
    /// or the lookup fails.
    public func reversePlace(at point: Coordinate) async -> ReversedPlace? {
        let place: PlaceAddress?
        do {
            place = try await oneAtATime(point)
        } catch is CancellationError {
            return nil
        } catch {
            Self.logger.info("A dropped pin was left unnamed: \(error)")
            return nil
        }
        guard let place else { return nil }
        let address = PlaceNames.reverseAddress(place, homeCountryCode: homeCountryCode())
        return PlaceNames.reverseName(place, address: address).map { ReversedPlace(name: $0, address: address) }
    }

    /// The name a recording made at `point` takes, as precisely as its fix allows, or nil when
    /// there is no place there.
    ///
    /// - Parameter accuracyM: The fix's horizontal accuracy in meters, nil for a file location.
    /// - Throws: ``Unavailable`` when the lookup cannot be made now.
    public func recordingName(at point: Coordinate, accuracyM: Int?) async throws -> String? {
        try await oneAtATime(point).flatMap { PlaceNames.automatic($0, accuracyM: accuracyM) }
    }

    /// Looks `point` up once every earlier request has finished. A caller that is cancelled while
    /// it waits sends nothing, so a pin dragged across the map asks only for where it stops.
    private func oneAtATime(_ point: Coordinate) async throws -> PlaceAddress? {
        try Task.checkCancellation()
        let waitFor = previous
        let geocode = geocode
        let request = Task {
            await waitFor?.value
            try Task.checkCancellation()
            return try await geocode(point)
        }
        previous = Task { _ = try? await request.value }
        do {
            return try await withTaskCancellationHandler {
                try await request.value
            } onCancel: {
                request.cancel()
            }
        } catch let error as MKError where error.code == .placemarkNotFound {
            return nil
        } catch let error as CancellationError {
            throw error
        } catch {
            throw Unavailable(description: "Apple Maps could not name \(point.lat),\(point.lon): \(error)")
        }
    }

    @MainActor
    private static func mapKitPlace(at point: Coordinate) async throws -> PlaceAddress? {
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: point.lat, longitude: point.lon))
        else { return nil }
        request.preferredLocale = Locale(identifier: "en_US")
        return try await request.mapItems.first.map(PlaceAddress.init)
    }
}
