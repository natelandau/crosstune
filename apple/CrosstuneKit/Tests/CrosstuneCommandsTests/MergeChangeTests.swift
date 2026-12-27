import CrosstuneCommands
import CrosstuneStore
import Testing

private struct MergeCase: Decodable, CustomTestStringConvertible, Sendable {
    enum Target: String, Decodable, Sendable {
        case catalog, list
    }

    let name: String
    let into: Target
    let before: ImportCaseTune
    let row: ImportCaseTune
    let after: ImportCaseTune

    var testDescription: String { name }
}

/// The values of a catalog tune that a merge can touch.
private struct CatalogValues: Equatable {
    var title: String
    var alternateTitles: [String]
    var key: String?
    var modes: [String]
    var tunings: JSONObject
    var status: String
    var genre: String?
    var tuneType: String?
    var timeSignature: String?
    var partStructure: String?
    var composerNames: [String]
    var learnedFromNames: [String]
    var learnedOn: String?
    var notes: String?
    var isArchived: Bool
    var links: [String]

    init(_ fixture: ImportCaseTune) {
        let entry = fixture.catalogTune
        title = entry.tune.title
        alternateTitles = entry.tune.alternateTitles
        key = entry.tune.key
        modes = entry.tune.modes
        tunings = entry.tune.tunings
        status = entry.userTune.status
        genre = entry.tune.genre
        tuneType = entry.tune.tuneType
        timeSignature = entry.tune.timeSignature
        partStructure = entry.tune.partStructure
        composerNames = entry.tune.composerNames
        learnedFromNames = entry.userTune.learnedFromNames
        learnedOn = entry.userTune.learnedOn
        notes = entry.userTune.notes
        isArchived = entry.isArchived
        links = fixture.links ?? []
    }

    mutating func apply(_ change: MergeChange, to tune: Tune) {
        let patch = change.tunePatch(for: tune)
        title = patch.title.resolved(from: title)
        alternateTitles = patch.alternateTitles.resolved(from: alternateTitles)
        key = patch.key.resolved(from: key)
        modes = patch.modes.resolved(from: modes)
        tunings = patch.tunings.resolved(from: tunings)
        genre = patch.genre.resolved(from: genre)
        tuneType = patch.tuneType.resolved(from: tuneType)
        timeSignature = patch.timeSignature.resolved(from: timeSignature)
        partStructure = patch.partStructure.resolved(from: partStructure)
        composerNames = patch.composerNames.resolved(from: composerNames)
        let userPatch = change.userTunePatch
        status = userPatch.status.resolved(from: status)
        learnedFromNames = userPatch.learnedFromNames.resolved(from: learnedFromNames)
        learnedOn = userPatch.learnedOn.resolved(from: learnedOn)
        notes = userPatch.notes.resolved(from: notes)
        if change.unarchives { isArchived = false }
        links += change.added.links.map(\.url)
    }
}

struct MergeChangeTests {
    @Test(arguments: importCases("merge.json") as [MergeCase])
    fileprivate func mergesTheSharedRow(_ fixture: MergeCase) {
        let row = fixture.row.foundTune
        switch fixture.into {
        case .catalog:
            let existing = fixture.before.catalogTune
            var values = CatalogValues(fixture.before)
            values.apply(mergeAdds(to: existing, linkURLs: fixture.before.links ?? [], from: row), to: existing.tune)
            #expect(values == CatalogValues(fixture.after))
        case .list:
            var earlier = fixture.before.foundTune
            earlier.apply(mergeAdds(to: earlier, from: row))
            #expect(earlier == fixture.after.foundTune)
        }
    }

    /// A newer server can store a tuning or a capo in a shape, or beside a field, that this build does not know.
    @Test func whatThisBuildCannotReadInATuningStays() {
        let tunings: JSONObject = [
            "violin": .object(["tuning": .object(["strings": .string("AEAE")])]),
            "guitar": .object(["strings": .integer(6)]),
            "mandolin": .object(["tuning": .object(["strings": .string("GDAE")])]),
            "bouzouki": .object(["capo": .string("2nd fret")]),
        ]
        let tune = Tune(title: "Lost Girl", tunings: tunings)
        let existing = CatalogTune(tune: tune, userTune: UserTune(tuneID: tune.id, status: "known"))
        let row = FoundTune(
            title: "Lost Girl", tunings: ["violin": "Cross G (GDGD)", "guitar": "DADGAD"],
            capos: ["guitar": 2, "mandolin": 2, "bouzouki": 2])

        let change = mergeAdds(to: existing, linkURLs: [], from: row)
        var expected = tunings
        expected["guitar"] = .object(["strings": .integer(6), "tuning": .string("DADGAD"), "capo": .integer(2)])
        #expect(change.tunePatch(for: tune).tunings.resolved(from: tunings) == expected)
    }
}
