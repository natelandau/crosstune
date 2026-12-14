import CrosstuneStore
import CrosstuneTestSupport
import CrosstuneVocabulary
import Testing

@testable import CrosstuneUI

struct PropertyMenusTests {
    /// A known old-time breakdown in 2/4 and AABB, crooked, for banjo in Open G with a capo at 2.
    private static var stored: TuneFormValues {
        var values = TuneFormValues()
        values.status = "known"
        values.tunings["five_string_banjo"] = TuningValues(tuning: "Open G (gDGBD)", capo: 2)
        values.tuneType = "Breakdown"
        values.timeSignature = "2/4"
        values.genre = "Old-time"
        values.key = "D"
        values.modes = ["major", "mixolydian"]
        values.partStructure = "AABB"
        values.isCrooked = true
        return values
    }

    /// A tune in 5/4, a time signature the menu does not list.
    private static var unlistedTimeSignature: TuneFormValues {
        let tune = Tune(id: "tune_odd", createdAt: noon, title: "Odd", timeSignature: "5/4")
        return TuneFormValues(tune: tune, userTune: UserTune(createdAt: noon, tuneID: tune.id, status: "known"))
    }

    /// A tune whose stored time signature is empty, which reads as none.
    private static var emptyTimeSignature: TuneFormValues {
        let tune = Tune(id: "tune_empty", createdAt: noon, title: "Empty", timeSignature: "")
        return TuneFormValues(tune: tune, userTune: UserTune(createdAt: noon, tuneID: tune.id, status: "known"))
    }

    private static func with(_ change: (inout TuneFormValues) -> Void) -> TuneFormValues {
        var values = stored
        change(&values)
        return values
    }

    /// A pick saves its value and changes no other field; the tuning and the capo each keep the
    /// other.
    @Test(
        arguments: [
            (PropertyPick.status("learning"), with { $0.status = "learning" }),
            (
                .tuning(instrument: "five_string_banjo", "Double C (gCGCD)"),
                with { $0.tunings["five_string_banjo"] = TuningValues(tuning: "Double C (gCGCD)", capo: 2) }
            ),
            (
                .tuning(instrument: "five_string_banjo", nil),
                with { $0.tunings["five_string_banjo"] = TuningValues(tuning: "", capo: 2) }
            ),
            (
                .capo(instrument: "five_string_banjo", 5),
                with { $0.tunings["five_string_banjo"] = TuningValues(tuning: "Open G (gDGBD)", capo: 5) }
            ),
            (
                .capo(instrument: "five_string_banjo", nil),
                with { $0.tunings["five_string_banjo"] = TuningValues(tuning: "Open G (gDGBD)") }
            ),
            (
                .tuning(instrument: "violin", "Cross A (AEAE)"),
                with { $0.tunings["violin"] = TuningValues(tuning: "Cross A (AEAE)") }
            ),
            (.tuneType("Waltz"), with { $0.tuneType = "Waltz" }),
            (.tuneType(nil), with { $0.tuneType = "" }),
            (.timeSignature("6/8"), with { $0.timeSignature = "6/8" }),
            (.timeSignature(nil), with { $0.timeSignature = "" }),
            (.genre("Irish"), with { $0.genre = "Irish" }),
            (.genre(nil), with { $0.genre = "" }),
            (.partMode(part: 1, "dorian"), with { $0.modes = ["major", "dorian"] }),
            (.partMode(part: 2, "minor"), with { $0.modes = ["major", "mixolydian", "minor"] }),
            (.partMode(part: 1, nil), with { $0.modes = ["major"] }),
            (.partStructure("ABC"), with { $0.partStructure = "ABC" }),
            (.partStructure(nil), with { $0.partStructure = "" }),
            (.crooked(false), with { $0.isCrooked = false }),
        ] as [(PropertyPick, TuneFormValues)])
    func aPickSavesItsValue(_ pick: PropertyPick, _ saved: TuneFormValues) throws {
        let patch = try #require(pick.patch(over: Self.stored))
        var values = Self.stored
        patch(&values)
        #expect(values == saved)
    }

    /// The item holding the stored value is checked, and picking it again writes nothing; picking
    /// any other item changes what is saved. None is checked while the field is empty; a stored
    /// value the menu does not list checks nothing.
    @Test(
        arguments: [
            (PropertyPick.status("known"), stored, true),
            (.tuning(instrument: "five_string_banjo", "Open G (gDGBD)"), stored, true),
            (.tuning(instrument: "five_string_banjo", nil), stored, false),
            (.tuning(instrument: "violin", nil), stored, true),
            (
                .tuning(instrument: "violin", "Standard (GDAE)"),
                with { $0.tunings["violin"] = TuningValues(tuning: "GDAE") }, false
            ),
            (.capo(instrument: "five_string_banjo", 2), stored, true),
            (.capo(instrument: "five_string_banjo", nil), stored, false),
            (.capo(instrument: "guitar", nil), stored, true),
            (.tuneType("Breakdown"), stored, true),
            (.tuneType(nil), with { $0.tuneType = "" }, true),
            (.timeSignature("2/4"), stored, true),
            (.timeSignature(nil), stored, false),
            (.timeSignature(nil), unlistedTimeSignature, false),
            (.timeSignature("4/4"), unlistedTimeSignature, false),
            (.timeSignature(nil), emptyTimeSignature, true),
            (.genre("Old-time"), stored, true),
            (.genre("Old-time"), with { $0.genre = "Klezmer" }, false),
            (.genre(nil), with { $0.genre = "" }, true),
            (.partMode(part: 1, "mixolydian"), stored, true),
            (.partMode(part: 2, nil), stored, true),
            (.partMode(part: 1, nil), stored, false),
            (.partStructure("AABB"), stored, true),
            (.partStructure(nil), stored, false),
            (.crooked(true), stored, true),
        ] as [(PropertyPick, TuneFormValues, Bool)])
    func theStoredValueIsCheckedAndARepickWritesNothing(
        _ pick: PropertyPick, _ values: TuneFormValues, _ checked: Bool
    ) {
        #expect(pick.isCurrent(in: values) == checked)
        #expect((pick.patch(over: values) == nil) == checked)
        var picked = values
        pick.patch(over: values)?(&picked)
        let saved = picked.changedFields(from: values, storedTunings: values.tuningsMap(stored: [:]))
        #expect(saved.isEmpty == checked)
    }

    /// The tuning menu offers a capo on an instrument that takes one, and on any instrument
    /// holding a capo, so it can be cleared.
    @Test(
        arguments: [
            ("five_string_banjo", stored, true),
            ("guitar", stored, true),
            ("violin", stored, false),
            ("violin", with { $0.tunings["violin"] = TuningValues(tuning: "AEAE", capo: 2) }, true),
        ] as [(String, TuneFormValues, Bool)])
    func theTuningMenuOffersACapo(_ instrument: String, _ values: TuneFormValues, _ offered: Bool) {
        #expect(PropertyMenuItems.offersCapo(instrument, values) == offered)
    }

    /// The Capo submenu offers every fret on an instrument that takes a capo, and only None on
    /// one that takes none, so a pick there never deletes the stored capo.
    @Test(
        arguments: [
            (
                "guitar",
                [PropertyPick.capo(instrument: "guitar", nil)]
                    + Vocabulary.capoFrets.map { .capo(instrument: "guitar", $0) }
            ),
            ("violin", [.capo(instrument: "violin", nil)]),
        ] as [(String, [PropertyPick])])
    func theCapoMenuOffersFretsOnlyWhereACapoFits(_ instrument: String, _ picks: [PropertyPick]) {
        #expect(PropertyMenuItems.capoChoices(instrument).map(\.pick) == picks)
    }

    /// A Details row opens its button's menu: a capo opens its instrument's tuning menu, and a
    /// row no button holds opens its editor.
    @Test(
        arguments: [
            (AttributeID.status, PropertyMenuKind?.some(.status)),
            (.tuning("guitar"), .tuning("guitar")),
            (.capo("guitar"), .tuning("guitar")),
            (.tuneType, .tuneType),
            (.partStructure, .partStructure),
            (.isCrooked, .crooked),
            (.timeSignature, .timeSignature),
            (.genre, .genre),
            (.partMode(1), .partMode(1)),
            (.key, nil),
            (.learnedOn, nil),
            (.composer, nil),
            (.alternateTitles, nil),
        ] as [(AttributeID, PropertyMenuKind?)])
    func aDetailsRowOpensItsButtonsMenu(_ id: AttributeID, _ kind: PropertyMenuKind?) {
        #expect(PropertyMenuKind(row: id) == kind)
    }

    /// Each menu picks only its own field, starting with None.
    @Test(
        arguments: [
            (
                PropertyMenuKind.tuneType,
                [PropertyPick.tuneType(nil), .tuneType("Reel"), .tuneType("Jig")]
            ),
            (.partStructure, [.partStructure(nil)] + Vocabulary.partStructures.map { .partStructure($0) }),
            (.timeSignature, [.timeSignature(nil)] + Vocabulary.timeSignatures.map { .timeSignature($0) }),
            (.genre, [.genre(nil)] + Vocabulary.genres.map { .genre($0) }),
            (.partMode(2), [.partMode(part: 2, nil)] + Vocabulary.modes.map { .partMode(part: 2, $0) }),
        ] as [(PropertyMenuKind, [PropertyPick])])
    func eachMenuPicksOnlyItsOwnField(_ kind: PropertyMenuKind, _ picks: [PropertyPick]) {
        let choices = PropertyMenuItems.choices(kind, types: ["Reel", "Jig"])
        #expect(choices.map(\.pick) == picks)
        #expect(choices.first?.label == PropertyMenuCopy.none)
    }

    /// Every item of a menu has its own identity, even a type named like the clearing None.
    @Test(
        arguments: [
            (PropertyMenuKind.tuneType, [PropertyMenuCopy.none, "Reel"]),
            (.status, []),
            (.tuning("guitar"), []),
            (.partStructure, []),
            (.timeSignature, []),
            (.genre, []),
            (.partMode(1), []),
        ] as [(PropertyMenuKind, [String])])
    func eachMenuItemIsDistinct(_ kind: PropertyMenuKind, _ types: [String]) {
        let choices = PropertyMenuItems.choices(kind, types: types)
        #expect(Set(choices.map(\.id)).count == choices.count)
    }
}
