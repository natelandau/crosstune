import CrosstuneVocabulary
import Foundation

/// A place's display name, by the same rules as the API's `places/names.py`. A town is
/// `locality, ST` in the US, `locality, Country` elsewhere, and the result's own name when it has
/// no locality. The locality is the town the mailing address names. Cut to the length the server
/// stores, since a longer name would never sync.
public enum PlaceNames {
    public static func name(
        locality: String?, subLocality: String? = nil, formattedAddress: String? = nil, administrativeAreaCode: String?,
        countryCode: String?, country: String?, fallback: String?
    ) -> String? {
        let town = town(
            locality: mailingTown(locality: locality, subLocality: subLocality, formattedAddress: formattedAddress),
            administrativeAreaCode: administrativeAreaCode, countryCode: countryCode, country: country)
        return (town ?? text(fallback)).flatMap(stored)
    }

    /// The name a search result stores once picked: a named place is `Name, street, town`, a street
    /// address `street, town`, and a town as ``name(locality:administrativeAreaCode:countryCode:country:fallback:)``
    /// names it.
    public static func picked(
        name: String?, isPointOfInterest: Bool, street: String?, locality: String?, subLocality: String? = nil,
        formattedAddress: String? = nil, administrativeAreaCode: String?, countryCode: String?, country: String?
    ) -> String? {
        let own = text(name)
        let street = text(street)
        let town = town(
            locality: mailingTown(locality: locality, subLocality: subLocality, formattedAddress: formattedAddress),
            administrativeAreaCode: administrativeAreaCode, countryCode: countryCode, country: country)
        if let own, isVenue(own, isPointOfInterest: isPointOfInterest, street: street) {
            return stored(joined(own, street, town))
        }
        if let street { return stored(joined(street, town)) }
        return Self.name(
            locality: locality, subLocality: subLocality, formattedAddress: formattedAddress,
            administrativeAreaCode: administrativeAreaCode, countryCode: countryCode, country: country, fallback: name)
    }

    /// The saved location a picked search result or nearby venue makes: a venue keeps its own name
    /// with `street, town` as the address, and a street address is named `street, town` with no
    /// address. A town makes none, nil.
    public static func savedLocation(
        name: String?, isPointOfInterest: Bool, street: String?, locality: String?, subLocality: String? = nil,
        formattedAddress: String? = nil, administrativeAreaCode: String?, countryCode: String?, country: String?
    ) -> (name: String, address: String?)? {
        let own = text(name)
        let street = text(street)
        let town = town(
            locality: mailingTown(locality: locality, subLocality: subLocality, formattedAddress: formattedAddress),
            administrativeAreaCode: administrativeAreaCode, countryCode: countryCode, country: country)
        if let own, isVenue(own, isPointOfInterest: isPointOfInterest, street: street) {
            guard let saved = capped(own, Vocabulary.Limits.Place.name) else { return nil }
            let line = street.map { joined($0, town) } ?? town
            return (saved, line.flatMap { capped($0, Vocabulary.Limits.Place.address) })
        }
        guard let street, let saved = capped(joined(street, town), Vocabulary.Limits.Place.name) else { return nil }
        return (saved, nil)
    }

    /// Whether a result named `own` is a venue rather than a street address: it has a category, or
    /// a name other than its street.
    private static func isVenue(_ own: String, isPointOfInterest: Bool, street: String?) -> Bool {
        isPointOfInterest || street.map { own.caseInsensitiveCompare($0) != .orderedSame } == true
    }

    /// The sub-locality when the formatted address names it, else the locality. Apple Maps sets every
    /// New York City borough's locality to New York and puts the borough, the town on its mail, in
    /// the sub-locality. Elsewhere a sub-locality is a neighborhood the address leaves out. The
    /// placemark's postal city is no help: it says New York for Brooklyn too.
    private static func mailingTown(locality: String?, subLocality: String?, formattedAddress: String?) -> String? {
        guard let sub = text(subLocality), let address = formattedAddress else { return locality }
        let parts = address.split(whereSeparator: { $0 == "," || $0.isNewline })
        let named = parts.contains {
            $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(sub) == .orderedSame
        }
        return named ? sub : locality
    }

    /// `locality, ST` in the US, `locality, Country` elsewhere, nil without a locality.
    private static func town(
        locality: String?, administrativeAreaCode: String?, countryCode: String?, country: String?
    ) -> String? {
        guard let locality = text(locality) else { return nil }
        let qualifier = countryCode == "US" ? text(administrativeAreaCode) : text(country)
        return qualifier.map { "\(locality), \($0)" } ?? locality
    }

    private static func joined(_ parts: String?...) -> String {
        parts.compactMap(\.self).joined(separator: ", ")
    }

    /// `name` cut to the stored length, without the separator a cut can leave dangling. Nil when
    /// nothing else is left.
    private static func stored(_ name: String) -> String? {
        capped(name, Vocabulary.Limits.Recording.placeName)
    }

    /// `text` cut to `limit` code points, without the separator a cut can leave dangling. Nil when
    /// nothing else is left.
    private static func capped(_ text: String, _ limit: Int) -> String? {
        var capped = Substring(text.cappedCodePoints(limit))
        while let last = capped.last, last == "," || last.isWhitespace { capped.removeLast() }
        return capped.isEmpty ? nil : String(capped)
    }

    private static func text(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
