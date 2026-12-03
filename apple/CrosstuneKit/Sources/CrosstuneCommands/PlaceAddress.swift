import Foundation

/// What a map service says about a place: the parts of an Apple Maps place object that place
/// naming reads. It decodes Apple Maps' own key names, so the API's place objects and the shared
/// cases read directly.
public struct PlaceAddress: Decodable, Equatable, Sendable {
    public var name: String?
    public var countryCode: String?
    public var country: String?
    /// The address as the country writes it, one line each, the country last.
    public var formattedAddressLines: [String]?
    /// The street with its house number, in the country's own order.
    public var fullThoroughfare: String?
    public var thoroughfare: String?
    public var subLocality: String?
    public var dependentLocalities: [String]?
    public var areasOfInterest: [String]?
    public var locality: String?
    /// The state or province code, as `NY`.
    public var administrativeAreaCode: String?
    public var postCode: String?

    public init(
        name: String? = nil, countryCode: String? = nil, country: String? = nil,
        formattedAddressLines: [String]? = nil, fullThoroughfare: String? = nil, thoroughfare: String? = nil,
        subLocality: String? = nil, dependentLocalities: [String]? = nil, areasOfInterest: [String]? = nil,
        locality: String? = nil, administrativeAreaCode: String? = nil, postCode: String? = nil
    ) {
        self.name = name
        self.countryCode = countryCode
        self.country = country
        self.formattedAddressLines = formattedAddressLines
        self.fullThoroughfare = fullThoroughfare
        self.thoroughfare = thoroughfare
        self.subLocality = subLocality
        self.dependentLocalities = dependentLocalities
        self.areasOfInterest = areasOfInterest
        self.locality = locality
        self.administrativeAreaCode = administrativeAreaCode
        self.postCode = postCode
    }

    private enum CodingKeys: String, CodingKey {
        case name, countryCode, country, formattedAddressLines, structuredAddress
    }

    private enum StructuredKeys: String, CodingKey {
        case fullThoroughfare, thoroughfare, subLocality, dependentLocalities, areasOfInterest, locality
        case administrativeAreaCode, postCode
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decodeIfPresent(String.self, forKey: .name),
            countryCode: try container.decodeIfPresent(String.self, forKey: .countryCode),
            country: try container.decodeIfPresent(String.self, forKey: .country),
            formattedAddressLines: try container.decodeIfPresent([String].self, forKey: .formattedAddressLines))
        guard container.contains(.structuredAddress) else { return }
        let address = try container.nestedContainer(keyedBy: StructuredKeys.self, forKey: .structuredAddress)
        fullThoroughfare = try address.decodeIfPresent(String.self, forKey: .fullThoroughfare)
        thoroughfare = try address.decodeIfPresent(String.self, forKey: .thoroughfare)
        subLocality = try address.decodeIfPresent(String.self, forKey: .subLocality)
        dependentLocalities = try address.decodeIfPresent([String].self, forKey: .dependentLocalities)
        areasOfInterest = try address.decodeIfPresent([String].self, forKey: .areasOfInterest)
        locality = try address.decodeIfPresent(String.self, forKey: .locality)
        administrativeAreaCode = try address.decodeIfPresent(String.self, forKey: .administrativeAreaCode)
        postCode = try address.decodeIfPresent(String.self, forKey: .postCode)
    }
}

/// The place at a point, by the name a recording stores for it, and its whole address.
public struct ReversedPlace: Hashable, Sendable {
    public var name: String
    /// The address line a saved location keeps, nil when there is none.
    public var address: String?

    public init(name: String, address: String? = nil) {
        self.name = name
        self.address = address
    }
}
