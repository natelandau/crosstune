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

    @Test func aCutNameNeverEndsInADanglingSeparator() {
        let locality = String(repeating: "a", count: Vocabulary.Limits.Recording.placeName - 1)
        let name = PlaceNames.name(PlaceAddress(countryCode: "US", locality: locality, administrativeAreaCode: "VA"))
        #expect(name == locality)
    }

    @Test func aNameOfOnlySeparatorsIsNil() {
        #expect(PlaceNames.name(PlaceAddress(name: ", ,")) == nil)
    }

    @Test func nothingUsableIsNil() {
        #expect(PlaceNames.name(PlaceAddress(name: "", locality: " ")) == nil)
        #expect(PlaceNames.name(PlaceAddress()) == nil)
    }
}

/// The picked-name rule the API applies to web search suggestions in `places/names.py`.
struct PickedPlaceNamesTests {
    private func place(
        _ name: String?, street: String? = nil, locality: String?, area: String? = nil, code: String? = "US",
        country: String? = "United States"
    ) -> PlaceAddress {
        PlaceAddress(
            name: name, countryCode: code, country: country, fullThoroughfare: street, locality: locality,
            administrativeAreaCode: area)
    }

    private func picked(
        _ name: String?, poi: Bool = false, street: String? = nil, locality: String?, area: String? = nil,
        code: String? = "US", country: String? = "United States"
    ) -> String? {
        PlaceNames.picked(
            place(name, street: street, locality: locality, area: area, code: code, country: country),
            isPointOfInterest: poi)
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
        let eastern = PlaceAddress(
            name: "200 Eastern Pkwy", countryCode: "US", country: "United States",
            formattedAddressLines: ["200 Eastern Pkwy", "Brooklyn, NY  11238", "United States"],
            fullThoroughfare: "200 Eastern Pkwy", subLocality: "Brooklyn", locality: "New York",
            administrativeAreaCode: "NY")
        #expect(PlaceNames.picked(eastern, isPointOfInterest: false) == "200 Eastern Pkwy, Brooklyn, NY")
        let boosters = PlaceAddress(
            name: "Brooklyn Boosters Club", countryCode: "US", country: "United States",
            formattedAddressLines: ["646 E Patapsco Ave", "Brooklyn, MD  21225", "United States"],
            fullThoroughfare: "646 E Patapsco Ave", subLocality: "Brooklyn", locality: "Baltimore",
            administrativeAreaCode: "MD")
        #expect(
            PlaceNames.picked(boosters, isPointOfInterest: true)
                == "Brooklyn Boosters Club, 646 E Patapsco Ave, Brooklyn, MD")
    }

    @Test func aNeighborhoodTheMailingAddressSkipsIsNotTheTown() {
        let larkin = PlaceAddress(
            name: "200 Larkin St", countryCode: "US", country: "United States",
            formattedAddressLines: ["200 Larkin St", "San Francisco, CA  94102", "United States"],
            fullThoroughfare: "200 Larkin St", subLocality: "Tenderloin", locality: "San Francisco",
            administrativeAreaCode: "CA")
        #expect(PlaceNames.picked(larkin, isPointOfInterest: false) == "200 Larkin St, San Francisco, CA")
        let unknown = PlaceAddress(
            countryCode: "US", country: "United States", subLocality: "Brooklyn", locality: "New York",
            administrativeAreaCode: "NY")
        #expect(PlaceNames.name(unknown) == "New York, NY")
    }

    @Test func aVenueSavesItsOwnNameWithItsAddressBelow() {
        let saved = PlaceNames.savedLocation(
            place("Jalopy Theatre", street: "315 Columbia St", locality: "Brooklyn", area: "NY"),
            isPointOfInterest: true)
        #expect(saved?.name == "Jalopy Theatre")
        #expect(saved?.address == "315 Columbia St, Brooklyn, NY")
    }

    @Test func aStreetAddressSavesTheAddressAsItsName() {
        let saved = PlaceNames.savedLocation(
            place("1038 Center St", street: "1038 Center St", locality: "Newton", area: "MA"), isPointOfInterest: false)
        #expect(saved?.name == "1038 Center St, Newton, MA")
        #expect(saved?.address == nil)
    }

    @Test func aTownSavesNothing() {
        #expect(
            PlaceNames.savedLocation(place("New York", locality: "New York", area: "NY"), isPointOfInterest: false)
                == nil)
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
