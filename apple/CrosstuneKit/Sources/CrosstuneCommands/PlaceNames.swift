import CrosstuneVocabulary
import Foundation

/// A place's display name, by the same rules as the API's `places/names.py`, checked against
/// `fixtures/place-names`. A town is `locality, ST` in the US, `locality, Country` elsewhere, and
/// the place's own name when it has no locality. The locality is the town the mailing address
/// names. Cut to the length the server stores, since a longer name would never sync.
public enum PlaceNames {
    /// A fix within this many meters, or a file location with no accuracy, names a street.
    static let streetMaxAccuracyM = 50
    /// A fix within this many meters names a neighborhood; a looser one names the town.
    static let neighborhoodMaxAccuracyM = 500

    /// The place's town, or its own name when it has no locality.
    public static func name(_ place: PlaceAddress) -> String? {
        (town(place) ?? text(place.name)).flatMap(stored)
    }

    /// The name of the place a position falls in, as precisely as the position is known: a street
    /// address when precise, its neighborhood when loose, its town when looser still. Each tier
    /// falls back to the next when the place lacks what it needs.
    ///
    /// - Parameter accuracyM: The fix's horizontal accuracy in meters, nil for a file location.
    public static func automatic(_ place: PlaceAddress, accuracyM: Int?) -> String? {
        let tier: String?
        if accuracyM.map({ $0 <= streetMaxAccuracyM }) ?? true {
            tier = streetAddress(place)
        } else if let accuracyM, accuracyM <= neighborhoodMaxAccuracyM {
            tier = neighborhood(place)
        } else {
            tier = nil
        }
        if let tier { return stored(tier) }
        return name(place)
    }

    /// The address of a dropped pin, in the format a search result's address has: the formatted
    /// lines without the postal code, and without the country when the place is in the United
    /// States or the home country. Countries compare by code, since a device names them in its
    /// own language.
    public static func reverseAddress(_ place: PlaceAddress, homeCountryCode: String?) -> String? {
        guard let lines = place.formattedAddressLines else { return nil }
        var parts = displayParts(lines.compactMap(text).joined(separator: ", "))
        let country = parts.last.flatMap { isCountry($0, place) ? parts.removeLast() : nil }
        if let postCode = text(place.postCode) {
            // Some countries write the code before the town, others after it. The street line is
            // first and its house number can equal the code, so it keeps it.
            parts =
                parts.prefix(1)
                + parts.dropFirst().map { part in
                    var part = Substring(part)
                    if part.hasPrefix(postCode) { part = part.dropFirst(postCode.count) }
                    if part.hasSuffix(postCode) { part = part.dropLast(postCode.count) }
                    return part.trimmingCharacters(in: .whitespacesAndNewlines)
                }
        }
        let atHome =
            place.countryCode == "US" || (homeCountryCode.map { place.countryCode == $0.uppercased() } ?? false)
        guard let address = joined(parts + [atHome ? nil : country]) else { return nil }
        return capped(address, Vocabulary.Limits.Place.address)
    }

    /// The name a dropped pin takes: its street-tier name, else its address.
    public static func reverseName(_ place: PlaceAddress, address: String?) -> String? {
        automatic(place, accuracyM: nil) ?? address.flatMap(stored)
    }

    /// The name a search result stores once picked: a named place is `Name, street, town`, a street
    /// address `street, town`, and a town as ``name(_:)`` names it.
    public static func picked(_ place: PlaceAddress, isPointOfInterest: Bool) -> String? {
        let own = text(place.name)
        let street = street(place)
        let town = town(place)
        if let own, isVenue(own, isPointOfInterest: isPointOfInterest, street: street) {
            return joined([own, street, town]).flatMap(stored)
        }
        if let street { return joined([street, town]).flatMap(stored) }
        return name(place)
    }

    /// The saved location a picked search result or nearby venue makes: a venue keeps its own name
    /// with `street, town` as the address, and a street address is named `street, town` with no
    /// address. A town makes none, nil.
    public static func savedLocation(
        _ place: PlaceAddress, isPointOfInterest: Bool
    ) -> (name: String, address: String?)? {
        let own = text(place.name)
        let street = street(place)
        let town = town(place)
        if let own, isVenue(own, isPointOfInterest: isPointOfInterest, street: street) {
            guard let saved = capped(own, Vocabulary.Limits.Place.name) else { return nil }
            return (saved, joined([street, town]).flatMap { capped($0, Vocabulary.Limits.Place.address) })
        }
        guard let street, let line = joined([street, town]), let saved = capped(line, Vocabulary.Limits.Place.name)
        else { return nil }
        return (saved, nil)
    }

    /// Whether a result named `own` is a venue rather than a street address: it has a category, or
    /// a name other than its street.
    private static func isVenue(_ own: String, isPointOfInterest: Bool, street: String?) -> Bool {
        isPointOfInterest || street.map { own.caseInsensitiveCompare($0) != .orderedSame } == true
    }

    private static func street(_ place: PlaceAddress) -> String? {
        text(place.fullThoroughfare) ?? text(place.thoroughfare)
    }

    /// The `street, town` line, or nil when the place has no street.
    private static func streetAddress(_ place: PlaceAddress) -> String? {
        street(place).flatMap { joined([$0, town(place)]) }
    }

    /// The neighborhood with its town, or nil when it adds nothing. A candidate equal to the
    /// mailing town is the town, not a neighborhood.
    private static func neighborhood(_ place: PlaceAddress) -> String? {
        guard let mailing = mailingTown(place), let town = town(place) else { return nil }
        let candidates = [
            place.dependentLocalities?.first.flatMap(text), text(place.subLocality),
            place.areasOfInterest?.first.flatMap(text),
        ]
        guard
            let neighborhood = candidates.compactMap(\.self).first(where: {
                $0.caseInsensitiveCompare(mailing) != .orderedSame
            })
        else { return nil }
        return joined([neighborhood, town])
    }

    /// The town the mailing address names: the sub-locality when one comma-separated part of the
    /// address equals it, else the locality. Apple Maps sets every New York City borough's
    /// locality to New York and puts the borough, the town on its mail, in the sub-locality.
    /// Elsewhere a sub-locality is a neighborhood the address leaves out.
    private static func mailingTown(_ place: PlaceAddress) -> String? {
        let locality = text(place.locality)
        guard let sub = text(place.subLocality), let lines = place.formattedAddressLines else { return locality }
        let named = lines.contains { line in
            line.split(separator: ",").contains {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(sub) == .orderedSame
            }
        }
        return named ? sub : locality
    }

    /// `locality, ST` in the US, `locality, Country` elsewhere, nil without a locality.
    private static func town(_ place: PlaceAddress) -> String? {
        guard let locality = mailingTown(place) else { return nil }
        let qualifier = place.countryCode == "US" ? text(place.administrativeAreaCode) : text(place.country)
        return qualifier.map { "\(locality), \($0)" } ?? locality
    }

    // A US state and ZIP code, as `NY 10010`, which an address keeps as its state code.
    private nonisolated(unsafe) static let stateAndZIP = #/^([A-Z]{2})\s+\d{5}(?:-\d{4})?$/#

    /// A display line's comma-separated parts, a US `ST 12345` cut to its state code.
    private static func displayParts(_ line: String) -> [String] {
        line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { part in part.wholeMatch(of: stateAndZIP).map { String($0.output.1) } ?? part }
    }

    /// Whether a display line's last part is its country rather than a street that ends it. A
    /// country name never holds a digit; a street without one is told apart by the structured
    /// address.
    private static func isCountry(_ part: String, _ place: PlaceAddress) -> Bool {
        guard !part.contains(where: \.isWholeNumber) else { return false }
        return [place.fullThoroughfare, place.thoroughfare].compactMap(text)
            .allSatisfy { $0.caseInsensitiveCompare(part) != .orderedSame }
    }

    private static func joined(_ parts: [String?]) -> String? {
        let kept = parts.compactMap(\.self).filter { !$0.isEmpty }
        return kept.isEmpty ? nil : kept.joined(separator: ", ")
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
