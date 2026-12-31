import Testing

@testable import CrosstuneVocabulary

@Test func labelDictionariesCoverExactlyTheContractsValues() {
    #expect(Set(Vocabulary.instrumentLabels.keys) == Set(Vocabulary.instruments))
    #expect(Set(Vocabulary.statusLabels.keys) == Set(Vocabulary.statuses))
    #expect(Set(Vocabulary.modeAbbreviations.keys) == Set(Vocabulary.modes))
    #expect(Set(Vocabulary.modeLabels.keys) == Set(Vocabulary.modes))
    #expect(Set(Vocabulary.providerLabels.keys) == Set(Vocabulary.providers))
    #expect(Set(Vocabulary.audioQualityNames.keys) == Set(Vocabulary.audioQualities))
    #expect(Set(Vocabulary.audioBitrates.keys) == Set(Vocabulary.audioQualities))
    #expect(Set(Vocabulary.standardTunings.keys).isSubset(of: Vocabulary.instruments))
}

@Test func namesAnInstrumentThisBuildDoesNotKnowByItsRawValue() {
    #expect(Vocabulary.instrumentName("hardanger", played: ["hardanger"]) == "hardanger")
}

@Test(
    arguments: [
        (["violin", "five_string_banjo"], true, false),
        (["violin", "tenor_banjo"], false, true),
        (["five_string_banjo", "tenor_banjo"], false, false),
        (["violin"], false, false),
        (["five_string_banjo", "cello_banjo"], true, false),
    ] as [(Set<String>, Bool, Bool)])
func aBanjoPlayedWithoutTheOtherTakesTheShortName(played: Set<String>, fiveStringIsShort: Bool, tenorIsShort: Bool) {
    for (banjo, isShort) in [("five_string_banjo", fiveStringIsShort), ("tenor_banjo", tenorIsShort)] {
        let takesFullName = Vocabulary.instrumentName(banjo, played: played) == Vocabulary.instrumentLabels[banjo]
        #expect(takesFullName != isShort, "\(banjo)")
    }
}

@Test func offersSuggestionsForEveryInstrumentAndEachStandardFirst() {
    #expect(Set(Vocabulary.tuningSuggestions.keys) == Set(Vocabulary.instruments))
    for (instrument, standard) in Vocabulary.standardTunings {
        #expect(Vocabulary.tuningSuggestions[instrument]?.first == standard)
    }
}

@Test func offersACapoOnlyOnFrettedInstruments() {
    #expect(Vocabulary.capoInstruments.isSubset(of: Vocabulary.instruments))
    #expect(Vocabulary.capoInstruments.contains("violin") == false)
    #expect(Vocabulary.capoInstruments.count == Vocabulary.instruments.count - 1)
}

@Test func offersEveryKeyOnceWithTheQuickKeysAmongThem() {
    #expect(Set(Vocabulary.allKeys).count == Vocabulary.allKeys.count)
    #expect(Set(Vocabulary.quickKeys).isSubset(of: Vocabulary.allKeys))
    #expect(Vocabulary.allKeys.contains("F#") && Vocabulary.allKeys.contains("Gb"))
}

@Test func offersAnOwnTimeSignatureOnlyForKnownTypes() {
    #expect(Set(Vocabulary.typeTimeSignatures.keys).isSubset(of: Vocabulary.tuneTypes))
    #expect(Set(Vocabulary.typeTimeSignatures.values).isSubset(of: Vocabulary.timeSignatures))
}
