import CrosstuneStore
import CrosstuneVocabulary

/// What a merge changes: it fills empty values and adds links, and never changes a filled value.
public struct MergeChange: Equatable, Sendable {
    /// Only the values that the merge adds. The title is always empty, since a merge keeps the
    /// title that the tune has.
    public var added: FoundTune
    /// Whether the merge brings the tune back from the archive.
    public var unarchives: Bool
}

extension MergeChange {
    /// The edit that makes this change to the catalog tune it was worked out for.
    public func tunePatch(for tune: Tune) -> TunePatch {
        var tunings = tune.tunings
        for (instrument, tuning) in added.tunings {
            // Set in the entry as it is, so a capo and any field this build does not know stay
            var entry: JSONObject = if case .object(let stored) = tunings[instrument] { stored } else { [:] }
            entry["tuning"] = .string(tuning)
            tunings[instrument] = .object(entry)
        }
        return TunePatch(
            alternateTitles: patch(added.alternateTitles), genre: patch(added.genre), key: patch(added.key),
            tuneType: patch(added.tuneType), modes: patch(added.modes), composerNames: patch(added.composerNames),
            tunings: added.tunings.isEmpty ? .keep : .value(tunings), partStructure: patch(added.partStructure),
            timeSignature: patch(added.timeSignature))
    }

    /// The edit that makes this change to the musician's own row, except bringing it back from the
    /// archive.
    public var userTunePatch: UserTunePatch {
        UserTunePatch(
            learnedFromNames: patch(added.learnedFromNames), learnedOn: patch(added.learnedOn),
            notes: patch(added.notes))
    }
}

private func patch(_ added: String?) -> Patch<String?> { added.map { .value($0) } ?? .keep }
private func patch(_ added: [String]) -> Patch<[String]> { added.isEmpty ? .keep : .value(added) }

/// The text, or nil when it is only whitespace, which counts as no value.
func filled(_ text: String?) -> String? {
    text.flatMap { trimmedText($0).isEmpty ? nil : $0 }
}

extension FoundTune {
    /// Makes the change of a merge into this tune.
    public mutating func apply(_ change: MergeChange) {
        let added = change.added
        func fill(_ value: inout String?, _ addedValue: String?) {
            if let addedValue { value = addedValue }
        }
        func fill(_ values: inout [String], _ addedValues: [String]) {
            if !addedValues.isEmpty { values = addedValues }
        }
        fill(&alternateTitles, added.alternateTitles)
        fill(&key, added.key)
        fill(&modes, added.modes)
        tunings.merge(added.tunings) { _, tuning in tuning }
        fill(&looseTuning, added.looseTuning)
        fill(&status, added.status)
        fill(&genre, added.genre)
        fill(&tuneType, added.tuneType)
        fill(&timeSignature, added.timeSignature)
        fill(&partStructure, added.partStructure)
        fill(&composerNames, added.composerNames)
        fill(&learnedFromNames, added.learnedFromNames)
        fill(&learnedOn, added.learnedOn)
        fill(&notes, added.notes)
        fill(&performer, added.performer)
        links += added.links
        notImported += added.notImported
    }

    /// The values of a catalog tune that a merge compares with those of a row.
    fileprivate init(_ entry: CatalogTune, linkURLs: [String]) {
        let (tune, userTune) = (entry.tune, entry.userTune)
        self.init(
            title: tune.title, alternateTitles: tune.alternateTitles, key: tune.key, modes: tune.modes,
            tunings: tune.tunings.keys.reduce(into: [:]) { tunings, instrument in
                tunings[instrument] = tuningEntry(tune.tunings, instrument: instrument).tuning
            },
            status: userTune.status, genre: tune.genre, tuneType: tune.tuneType, timeSignature: tune.timeSignature,
            partStructure: tune.partStructure, composerNames: tune.composerNames,
            learnedFromNames: userTune.learnedFromNames, learnedOn: userTune.learnedOn, notes: userTune.notes,
            links: linkURLs.map { FoundLink(url: $0) })
    }
}

/// What merging `tune` into a catalog tune changes. `linkURLs` holds the addresses of the links
/// that the catalog tune has.
public func mergeAdds(to existing: CatalogTune, linkURLs: [String], from tune: FoundTune) -> MergeChange {
    var added = addedValues(to: FoundTune(existing, linkURLs: linkURLs), from: tune)
    added.tunings = added.tunings.filter { !holdsUnreadableTuning(existing.tune.tunings[$0.key]) }
    // Only a row has these, and a catalog tune always has a status
    added.looseTuning = nil
    added.performer = nil
    added.notImported = []
    added.status = nil
    return MergeChange(added: added, unarchives: existing.isArchived)
}

/// What merging `tune` into an earlier tune of the same review changes.
public func mergeAdds(to earlier: FoundTune, from tune: FoundTune) -> MergeChange {
    MergeChange(added: addedValues(to: earlier, from: tune), unarchives: false)
}

/// Whether a stored entry holds a tuning in a shape that this build does not know. It is a value
/// that the musician has, so a merge keeps it.
private func holdsUnreadableTuning(_ entry: JSONValue?) -> Bool {
    switch entry {
    case nil, .null: false
    case .object(let fields):
        switch fields["tuning"] {
        case nil, .null, .string: false
        default: true
        }
    default: true
    }
}

private func addedValues(to existing: FoundTune, from tune: FoundTune) -> FoundTune {
    func value(_ existing: String?, _ found: String?) -> String? { filled(existing) == nil ? filled(found) : nil }
    func values(_ existing: [String], _ found: [String]) -> [String] { existing.isEmpty ? found : [] }

    let title = FoldedText(existing.title)
    let (key, modes) = addedKeyAndModes(to: existing, from: tune)
    return FoundTune(
        title: "",
        alternateTitles: values(existing.alternateTitles, tune.alternateTitles.filter { FoldedText($0) != title }),
        key: key, modes: modes,
        tunings: tune.tunings.filter { value(existing.tunings[$0.key], $0.value) != nil },
        looseTuning: value(existing.looseTuning, tune.looseTuning),
        status: value(existing.status, tune.status), genre: value(existing.genre, tune.genre),
        tuneType: value(existing.tuneType, tune.tuneType),
        timeSignature: value(existing.timeSignature, tune.timeSignature),
        partStructure: value(existing.partStructure, tune.partStructure),
        composerNames: values(existing.composerNames, tune.composerNames),
        learnedFromNames: values(existing.learnedFromNames, tune.learnedFromNames),
        learnedOn: value(existing.learnedOn, tune.learnedOn), notes: value(existing.notes, tune.notes),
        performer: value(existing.performer, tune.performer), links: addedLinks(to: existing.links, from: tune.links),
        notImported: tune.notImported)
}

/// A key and its mode belong together, so one is filled alone only when the other is the same.
private func addedKeyAndModes(to existing: FoundTune, from tune: FoundTune) -> (key: String?, modes: [String]) {
    let foundKey = filled(tune.key)
    switch (filled(existing.key), existing.modes.isEmpty) {
    case (nil, true): return (foundKey, tune.modes)
    case (let key?, true): return (nil, key == foundKey ? tune.modes : [])
    case (nil, false): return (existing.modes == tune.modes ? foundKey : nil, [])
    case (_?, false): return (nil, [])
    }
}

private func addedLinks(to existing: [FoundLink], from links: [FoundLink]) -> [FoundLink] {
    guard !links.isEmpty else { return [] }
    var seen = Set(existing.map { LinkIdentity($0.url) })
    return links.filter { seen.insert(LinkIdentity($0.url)).inserted }
}

/// What two links share when they are the same.
private enum LinkIdentity: Hashable {
    case item(DetectedItem)
    /// Held as bytes, since `==` on `String` calls canonically equivalent addresses equal.
    case address([UInt8])

    struct DetectedItem: Hashable {
        let provider: String
        let providerRef: String
    }

    init(_ url: String) {
        let detected = detectProvider(url)
        if let providerRef = detected.providerRef {
            self = .item(DetectedItem(provider: detected.provider, providerRef: providerRef))
            return
        }
        let scalars = url.unicodeScalars
        let scheme = ["http://", "https://"].first { scalars.hasWord($0, at: scalars.startIndex) }
        self = .address(scheme.map { Array("https://".utf8) + url.utf8.dropFirst($0.utf8.count) } ?? Array(url.utf8))
    }
}
