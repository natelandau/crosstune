import CrosstuneCommands
import CrosstuneVocabulary
import Testing

/// Town naming the shared cases in `fixtures/place-names` leave out: the code-point cut and a
/// name of separators.
struct PlaceNamesTests {
    @Test func aNameIsCutToTheLengthTheServerStores() {
        let long = String(repeating: "é", count: 150) + " " + String(repeating: "a", count: 100)
        let name = PlaceNames.name(PlaceAddress(name: long))
        #expect(name?.unicodeScalars.count == Vocabulary.Limits.Recording.placeName)
        let decomposed = String(repeating: "e\u{301}", count: 150)
        let cut = PlaceNames.name(PlaceAddress(countryCode: "FR", country: "France", locality: decomposed))
        #expect(cut?.unicodeScalars.count == Vocabulary.Limits.Recording.placeName)
        #expect(cut?.hasSuffix("e\u{301}") == true)
    }

    @Test func aNameOfOnlySeparatorsIsNil() {
        #expect(PlaceNames.name(PlaceAddress(name: ", ,")) == nil)
    }
}

/// The picked-name rule the API applies to web search suggestions in `places/names.py`.
struct PickedPlaceNamesTests {
    private static func place(
        _ name: String?, street: String? = nil, locality: String?, area: String? = nil, code: String? = "US",
        country: String? = "United States"
    ) -> PlaceAddress {
        PlaceAddress(
            name: name, countryCode: code, country: country, fullThoroughfare: street, locality: locality,
            administrativeAreaCode: area)
    }

    struct PickedCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let place: PlaceAddress
        var isPointOfInterest = false
        let expected: String?
    }

    @Test(arguments: [
        PickedCase(
            testDescription: "a named place keeps its name and address",
            place: place("Jalopy Theatre", street: "315 Columbia St", locality: "Brooklyn", area: "NY"),
            isPointOfInterest: true, expected: "Jalopy Theatre, 315 Columbia St, Brooklyn, NY"),
        PickedCase(
            testDescription: "a street address keeps the address",
            place: place("1038 Center St", street: "1038 Center St", locality: "Newton", area: "MA"),
            expected: "1038 Center St, Newton, MA"),
        PickedCase(
            testDescription: "a town is named by its town",
            place: place("New York", locality: "New York", area: "NY"), expected: "New York, NY"),
        PickedCase(
            testDescription: "a named place outside the US names its country",
            place: place(
                "The Cobblestone", street: "77 King St N", locality: "Dublin", code: "IE", country: "Ireland"),
            isPointOfInterest: true, expected: "The Cobblestone, 77 King St N, Dublin, Ireland"),
        PickedCase(
            testDescription: "a street address outside the US names its country",
            place: place("1 Strand", street: "1 Strand", locality: "London", code: "GB", country: "United Kingdom"),
            expected: "1 Strand, London, United Kingdom"),
        PickedCase(
            testDescription: "a town outside the US names its country",
            place: place("Ennis", locality: "Ennis", code: "IE", country: "Ireland"), expected: "Ennis, Ireland"),
        PickedCase(
            testDescription: "a name other than its street is a named place without a category",
            place: place("Newton Free Library", street: "1038 Center St", locality: "Newton", area: "MA"),
            expected: "Newton Free Library, 1038 Center St, Newton, MA"),
        PickedCase(
            testDescription: "an address named in other case is still an address",
            place: place("1038 CENTER ST", street: "1038 Center St", locality: "Newton", area: "MA"),
            expected: "1038 Center St, Newton, MA"),
        PickedCase(
            testDescription: "a named place without an address keeps its town",
            place: place("Jalopy Theatre", locality: "Brooklyn", area: "NY"),
            isPointOfInterest: true, expected: "Jalopy Theatre, Brooklyn, NY"),
        PickedCase(
            testDescription: "a named place with nothing else is its name",
            place: place("Clifftop", locality: nil, code: nil, country: nil),
            isPointOfInterest: true, expected: "Clifftop"),
        PickedCase(testDescription: "nothing usable is nil", place: place(nil, locality: nil), expected: nil),
        PickedCase(testDescription: "blank text is nil", place: place(" ", locality: ""), expected: nil),
    ])
    func namesAPickedPlace(_ picked: PickedCase) {
        #expect(PlaceNames.picked(picked.place, isPointOfInterest: picked.isPointOfInterest) == picked.expected)
    }

    struct SavedCase: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let place: PlaceAddress
        var isPointOfInterest = false
        let name: String?
        let address: String?
    }

    @Test(arguments: [
        SavedCase(
            testDescription: "a venue saves its own name with its address below",
            place: place("Jalopy Theatre", street: "315 Columbia St", locality: "Brooklyn", area: "NY"),
            isPointOfInterest: true, name: "Jalopy Theatre", address: "315 Columbia St, Brooklyn, NY"),
        SavedCase(
            testDescription: "a street address saves the address as its name",
            place: place("1038 Center St", street: "1038 Center St", locality: "Newton", area: "MA"),
            name: "1038 Center St, Newton, MA", address: nil),
        SavedCase(
            testDescription: "a town saves nothing", place: place("New York", locality: "New York", area: "NY"),
            name: nil, address: nil),
    ])
    func savesALocationForAPickedPlace(_ picked: SavedCase) {
        let saved = PlaceNames.savedLocation(picked.place, isPointOfInterest: picked.isPointOfInterest)
        #expect(saved?.name == picked.name)
        #expect(saved?.address == picked.address)
    }

    @Test func aLongNameIsCutWithoutADanglingSeparatorOrASplitCharacter() {
        let limit = Vocabulary.Limits.Recording.placeName
        let venue = String(repeating: "v", count: limit - 1)
        let cut = PlaceNames.picked(
            Self.place(venue, street: "315 Columbia St", locality: "Brooklyn", area: "NY"), isPointOfInterest: true)
        #expect(cut == venue)
        let decomposed = String(repeating: "a", count: limit - 1) + "e\u{301}"
        let whole = PlaceNames.picked(
            Self.place(decomposed, street: "315 Columbia St", locality: "Brooklyn", area: "NY"),
            isPointOfInterest: true)
        #expect(whole == String(repeating: "a", count: limit - 1))
    }
}
