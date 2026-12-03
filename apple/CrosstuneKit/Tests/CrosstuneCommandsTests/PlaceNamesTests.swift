import CrosstuneCommands
import CrosstuneVocabulary
import Testing

/// The same cases as the API's `test_place_names.py`, so every platform names a place alike.
struct PlaceNamesTests {
    @Test func aUSPlaceUsesItsStateCode() {
        let name = PlaceNames.name(
            locality: "Galax", administrativeAreaCode: "VA", countryCode: "US", country: "United States",
            fallback: "Galax")
        #expect(name == "Galax, VA")
    }

    @Test func aPlaceOutsideTheUSUsesItsCountry() {
        let name = PlaceNames.name(
            locality: "Ennis", administrativeAreaCode: "CE", countryCode: "IE", country: "Ireland", fallback: "Ennis")
        #expect(name == "Ennis, Ireland")
    }

    @Test func aPlaceWithoutALocalityUsesItsName() {
        let name = PlaceNames.name(
            locality: nil, administrativeAreaCode: nil, countryCode: "US", country: nil, fallback: "Clifftop")
        #expect(name == "Clifftop")
    }

    @Test func aNameIsCutToTheLengthTheServerStores() {
        let long = String(repeating: "é", count: 150) + " " + String(repeating: "a", count: 100)
        let name = PlaceNames.name(
            locality: nil, administrativeAreaCode: nil, countryCode: nil, country: nil, fallback: long)
        #expect(name?.unicodeScalars.count == Vocabulary.Limits.Recording.placeName)
        let decomposed = String(repeating: "e\u{301}", count: 150)
        let cut = PlaceNames.name(
            locality: decomposed, administrativeAreaCode: nil, countryCode: "FR", country: "France", fallback: nil)
        #expect(cut?.unicodeScalars.count == Vocabulary.Limits.Recording.placeName)
        #expect(cut?.hasSuffix("e\u{301}") == true)
    }

    @Test func aCutNameNeverEndsInADanglingSeparator() {
        let locality = String(repeating: "a", count: Vocabulary.Limits.Recording.placeName - 1)
        let name = PlaceNames.name(
            locality: locality, administrativeAreaCode: "VA", countryCode: "US", country: nil, fallback: nil)
        #expect(name == locality)
    }

    @Test func aNameOfOnlySeparatorsIsNil() {
        #expect(
            PlaceNames.name(
                locality: nil, administrativeAreaCode: nil, countryCode: nil, country: nil, fallback: ", ,") == nil)
    }

    @Test func nothingUsableIsNil() {
        #expect(
            PlaceNames.name(
                locality: " ", administrativeAreaCode: nil, countryCode: nil, country: nil, fallback: "") == nil)
        #expect(
            PlaceNames.name(locality: nil, administrativeAreaCode: nil, countryCode: nil, country: nil, fallback: nil)
                == nil)
    }
}

/// The picked-name rule the API applies to web search suggestions in `places/names.py`.
struct PickedPlaceNamesTests {
    private func picked(
        _ name: String?, poi: Bool = false, street: String? = nil, locality: String?, area: String? = nil,
        code: String? = "US", country: String? = "United States"
    ) -> String? {
        PlaceNames.picked(
            name: name, isPointOfInterest: poi, street: street, locality: locality, administrativeAreaCode: area,
            countryCode: code, country: country)
    }

    @Test func aNamedPlaceKeepsItsNameAndAddress() {
        let name = picked("Jalopy Theatre", poi: true, street: "315 Columbia St", locality: "Brooklyn", area: "NY")
        #expect(name == "Jalopy Theatre, 315 Columbia St, Brooklyn, NY")
    }

    @Test func aStreetAddressKeepsTheAddress() {
        let name = picked("1038 Center St", street: "1038 Center St", locality: "Newton", area: "MA")
        #expect(name == "1038 Center St, Newton, MA")
    }

    @Test func aTownIsNamedByItsTown() {
        #expect(picked("New York", locality: "New York", area: "NY") == "New York, NY")
    }

    @Test func aPlaceOutsideTheUSNamesItsCountry() {
        let pub = picked(
            "The Cobblestone", poi: true, street: "77 King St N", locality: "Dublin", code: "IE", country: "Ireland")
        #expect(pub == "The Cobblestone, 77 King St N, Dublin, Ireland")
        let strand = picked(
            "1 Strand", street: "1 Strand", locality: "London", code: "GB", country: "United Kingdom")
        #expect(strand == "1 Strand, London, United Kingdom")
        #expect(picked("Ennis", locality: "Ennis", code: "IE", country: "Ireland") == "Ennis, Ireland")
    }

    @Test func aNameOtherThanItsStreetIsANamedPlaceWithoutACategory() {
        let name = picked("Newton Free Library", street: "1038 Center St", locality: "Newton", area: "MA")
        #expect(name == "Newton Free Library, 1038 Center St, Newton, MA")
    }

    @Test func anAddressNamedInOtherCaseIsStillAnAddress() {
        let name = picked("1038 CENTER ST", street: "1038 Center St", locality: "Newton", area: "MA")
        #expect(name == "1038 Center St, Newton, MA")
    }

    @Test func aNamedPlaceWithoutAnAddressKeepsItsTown() {
        let name = picked("Jalopy Theatre", poi: true, locality: "Brooklyn", area: "NY")
        #expect(name == "Jalopy Theatre, Brooklyn, NY")
    }

    @Test func aNamedPlaceWithNothingElseIsItsName() {
        #expect(picked("Clifftop", poi: true, locality: nil, code: nil, country: nil) == "Clifftop")
    }

    @Test func nothingUsableIsNil() {
        #expect(picked(nil, locality: nil) == nil)
        #expect(picked(" ", locality: "") == nil)
    }

    @Test func aPlaceIsNamedByItsMailingAddressTown() {
        // Apple Maps puts every borough's locality at New York and the borough the mail names in
        // its sub-locality.
        let eastern = PlaceNames.picked(
            name: "200 Eastern Pkwy", isPointOfInterest: false, street: "200 Eastern Pkwy", locality: "New York",
            subLocality: "Brooklyn",
            formattedAddress: "200 Eastern Pkwy, Brooklyn, NY  11238, United States", administrativeAreaCode: "NY",
            countryCode: "US",
            country: "United States")
        #expect(eastern == "200 Eastern Pkwy, Brooklyn, NY")
        let boosters = PlaceNames.picked(
            name: "Brooklyn Boosters Club", isPointOfInterest: true, street: "646 E Patapsco Ave",
            locality: "Baltimore", subLocality: "Brooklyn",
            formattedAddress: "646 E Patapsco Ave, Brooklyn, MD  21225, United States", administrativeAreaCode: "MD",
            countryCode: "US", country: "United States")
        #expect(boosters == "Brooklyn Boosters Club, 646 E Patapsco Ave, Brooklyn, MD")
    }

    @Test func aNeighborhoodTheMailingAddressSkipsIsNotTheTown() {
        let name = PlaceNames.picked(
            name: "200 Larkin St", isPointOfInterest: false, street: "200 Larkin St", locality: "San Francisco",
            subLocality: "Tenderloin",
            formattedAddress: "200 Larkin St, San Francisco, CA  94102, United States", administrativeAreaCode: "CA",
            countryCode: "US",
            country: "United States")
        #expect(name == "200 Larkin St, San Francisco, CA")
        let unknown = PlaceNames.name(
            locality: "New York", subLocality: "Brooklyn", formattedAddress: nil, administrativeAreaCode: "NY",
            countryCode: "US", country: "United States", fallback: nil)
        #expect(unknown == "New York, NY")
    }

    @Test func aVenueSavesItsOwnNameWithItsAddressBelow() {
        let saved = PlaceNames.savedLocation(
            name: "Jalopy Theatre", isPointOfInterest: true, street: "315 Columbia St", locality: "Brooklyn",
            administrativeAreaCode: "NY", countryCode: "US", country: "United States")
        #expect(saved?.name == "Jalopy Theatre")
        #expect(saved?.address == "315 Columbia St, Brooklyn, NY")
    }

    @Test func aStreetAddressSavesTheAddressAsItsName() {
        let saved = PlaceNames.savedLocation(
            name: "1038 Center St", isPointOfInterest: false, street: "1038 Center St", locality: "Newton",
            administrativeAreaCode: "MA", countryCode: "US", country: "United States")
        #expect(saved?.name == "1038 Center St, Newton, MA")
        #expect(saved?.address == nil)
    }

    @Test func aTownSavesNothing() {
        #expect(
            PlaceNames.savedLocation(
                name: "New York", isPointOfInterest: false, street: nil, locality: "New York",
                administrativeAreaCode: "NY", countryCode: "US", country: "United States") == nil)
    }

    @Test func aLongNameIsCutWithoutADanglingSeparatorOrASplitCharacter() {
        let limit = Vocabulary.Limits.Recording.placeName
        let venue = String(repeating: "v", count: limit - 1)
        let cut = picked(venue, poi: true, street: "315 Columbia St", locality: "Brooklyn", area: "NY")
        #expect(cut == venue)
        let decomposed = String(repeating: "a", count: limit - 1) + "e\u{301}"
        let whole = picked(decomposed, poi: true, street: "315 Columbia St", locality: "Brooklyn", area: "NY")
        #expect(whole == String(repeating: "a", count: limit - 1))
    }
}
