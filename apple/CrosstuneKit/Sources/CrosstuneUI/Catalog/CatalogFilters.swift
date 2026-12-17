import CrosstuneAnalytics
import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary
import CrosstuneWidgetData
import Foundation

/// A tune and the musician's own row for it: one entry in the catalog.
public struct CatalogEntry: Hashable, Sendable, Identifiable {
    public let tune: Tune
    public let userTune: UserTune
    /// Whether the tune has a live recording or link, or nil when it was not read. Only a catalog
    /// that filters on it reads it.
    public let hasAudio: Bool?

    public init(tune: Tune, userTune: UserTune, hasAudio: Bool? = nil) {
        self.tune = tune
        self.userTune = userTune
        self.hasAudio = hasAudio
    }

    public var id: String { userTune.id }
    public var isArchived: Bool { userTune.archivedAt != nil }
}

/// A catalog entry with the text a search reads already folded, so a keystroke folds only the
/// query rather than the whole catalog.
public struct SearchableEntry: Hashable, Sendable, Identifiable {
    public let entry: CatalogEntry
    /// The title, then each alternate title.
    let titles: [FoldedText]
    /// The titles, each composer, and each name the tune was learned from: where a query matches.
    let fields: [FoldedText]

    public init(_ entry: CatalogEntry) {
        self.entry = entry
        titles = ([entry.tune.title] + entry.tune.alternateTitles).map(FoldedText.init)
        fields = titles + (entry.tune.composerNames + entry.userTune.learnedFromNames).map(FoldedText.init)
    }

    public var id: String { entry.id }
}

/// A field the Missing filter can ask about: any facet, a field no facet filters on, or audio, a
/// live recording or link. The learned fields read the musician's own row; every other attribute
/// reads the tune. Raw values are the web client's, so both read the same stored filter.
public enum MissingAttribute: Hashable, Sendable, RawRepresentable {
    case facet(CatalogFacet)
    case partStructure
    case learnedOn
    case audio

    /// Every attribute in the order the sheet lists them.
    nonisolated public static let all: [MissingAttribute] =
        [
            .facet(.key), .facet(.mode), .facet(.tuneType), .facet(.genre), .facet(.timeSignature),
            .facet(.composer), .partStructure,
        ]
        + Vocabulary.instruments.map { .facet(.tuning($0)) } + [.facet(.learnedFrom), .learnedOn, .audio]

    public init?(rawValue: String) {
        guard let match = Self.all.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = match
    }

    public var rawValue: String {
        switch self {
        case .facet(let facet): facet.storageKey
        case .partStructure: "part_structure"
        case .learnedOn: "learned_on"
        case .audio: "audio"
        }
    }

    public var label: String {
        switch self {
        case .facet(let facet): facet.label
        case .partStructure: TuneFieldLabels.partStructure
        case .learnedOn: TuneFieldLabels.learnedOn
        case .audio: "Audio"
        }
    }

    /// The facet whose visibility gates this attribute: a tuning for an instrument the musician
    /// does not play is hidden, so it cannot narrow the list.
    var tuningFacet: CatalogFacet? {
        if case .facet(let facet) = self, facet.instrument != nil { return facet }
        return nil
    }

    /// Whether the entry holds something for this attribute, or nil when it was not read. An
    /// entry read without audio neither holds nor lacks it, so Missing Audio is never offered for
    /// it and never matches it.
    func isHeld(in entry: CatalogEntry) -> Bool? {
        let values: [String?]
        switch self {
        case .facet(let facet): values = facet.values(of: entry)
        case .partStructure: values = [entry.tune.partStructure]
        case .learnedOn: values = [entry.userTune.learnedOn]
        case .audio: return entry.hasAudio
        }
        return values.contains(where: CatalogSearch.hasText)
    }

    /// Whether the entry holds nothing for this attribute.
    func isMissing(in entry: CatalogEntry) -> Bool { isHeld(in: entry) == false }
}

/// The catalog's filters: status, one value per facet, and whether archived tunes show. Stored
/// in the meta table under `catalog_filters` in the web client's shape, so both read the same.
public struct CatalogFilters: Hashable, Sendable {
    /// The stored value of a filter that narrows nothing.
    nonisolated public static let any = "all"
    /// The stored key filter for tunes with no key. It must never be a key a tune can hold, the
    /// way `all` is not.
    nonisolated public static let noKey = "none"
    public static let `default` = CatalogFilters()

    /// Nil shows every status.
    public var status: String?
    /// Each set facet's value. A facet missing here narrows nothing.
    public var facets: [CatalogFacet: String]
    public var archived: Bool
    /// Nil narrows nothing; otherwise only tunes holding nothing for the attribute show.
    public var missing: MissingAttribute?

    public init(
        status: String? = nil, facets: [CatalogFacet: String] = [:], archived: Bool = false,
        missing: MissingAttribute? = nil
    ) {
        self.status = status
        self.facets = facets
        self.archived = archived
        self.missing = missing
    }

    /// The filters a stored value holds, with every missing or malformed field read as its
    /// default. Only current facet keys are read, so a filter stored under a retired key reads as
    /// Any and the next write drops it. The retired `unheard` flag reads as Missing Audio when no
    /// other Missing attribute is set.
    public init(stored: JSONValue?) {
        guard case .object(let object) = stored ?? .null else {
            self.init()
            return
        }
        var status: String?
        if case .string(let value) = object["status"] ?? .null, Vocabulary.statuses.contains(value) {
            status = value
        }
        var facets: [CatalogFacet: String] = [:]
        for facet in CatalogFacet.all {
            if case .string(let value) = object[facet.storageKey] ?? .null, value != Self.any {
                facets[facet] = value
            }
        }
        var missing: MissingAttribute?
        if case .string(let value) = object["missing"] ?? .null { missing = MissingAttribute(rawValue: value) }
        if missing == nil, object["unheard"] == .bool(true) { missing = .audio }
        self.init(
            status: status, facets: facets, archived: object["archived"] == .bool(true), missing: missing)
    }

    /// The value to store: every field, with `all` for one that narrows nothing.
    public var stored: JSONValue {
        var object: JSONObject = [
            "status": .string(status ?? Self.any), "archived": .bool(archived),
            "missing": .string(missing?.rawValue ?? Self.any),
        ]
        for facet in CatalogFacet.all {
            object[facet.storageKey] = .string(facets[facet] ?? Self.any)
        }
        return .object(object)
    }

    public subscript(facet: CatalogFacet) -> String? {
        get { facets[facet] }
        set { facets[facet] = newValue }
    }

    /// Clears every facet not in `visible`. A facet the musician cannot see must not narrow the
    /// list, and every write forgets it, so turning an instrument back on later does not bring a
    /// stale filter back with it.
    public func clearingHidden(visible: [CatalogFacet]) -> CatalogFilters {
        var filters = self
        for facet in CatalogFacet.all where !visible.contains(facet) {
            filters[facet] = nil
        }
        if let facet = filters.missing?.tuningFacet, !visible.contains(facet) { filters.missing = nil }
        return filters
    }

    /// How many filters are set: the count on the Filters button and the gate on Reset.
    public var setCount: Int {
        (status != nil ? 1 : 0) + facets.count + (archived ? 1 : 0) + (missing != nil ? 1 : 0)
    }

    /// These filters with every one cleared.
    public var cleared: CatalogFilters { CatalogFilters() }
}

/// Matching, sorting, and counting the catalog, ignoring case and accents throughout. Matching
/// uses the shared fold, so every client matches the same tunes; sorting follows the reader's
/// locale.
public enum CatalogSearch {
    nonisolated static let folding: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    private static func order(_ first: String, _ second: String) -> ComparisonResult {
        first.compare(second, options: folding, locale: Locale.current)
    }

    /// Sorts ignoring case and accents, in the reader's locale.
    public static func precedes(_ first: String, _ second: String) -> Bool {
        order(first, second) == .orderedAscending
    }

    /// Every active tune with its active user row, sorted by title.
    public static func entries(tunes: [Tune], userTunes: [UserTune], withAudio: Set<String>? = nil)
        -> [CatalogEntry]
    {
        let tunesByID = Dictionary(
            tunes.filter { $0.deletedAt == nil }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return
            userTunes
            .filter { $0.deletedAt == nil }
            .compactMap { userTune in
                tunesByID[userTune.tuneID].map {
                    CatalogEntry(tune: $0, userTune: userTune, hasAudio: withAudio?.contains($0.id))
                }
            }
            .sorted(by: titleFirst)
    }

    /// Title A to Z, then id, so two same-named tunes keep one order.
    static func titleFirst(_ first: CatalogEntry, _ second: CatalogEntry) -> Bool {
        let titles = order(first.tune.title, second.tune.title)
        return titles == .orderedSame ? first.id < second.id : titles == .orderedAscending
    }

    /// True when the folded query names the entry's title or an alternate title.
    static func titleMatches(_ entry: SearchableEntry, _ query: FoldedText) -> Bool {
        titlesInclude(entry.titles, query)
    }

    /// The entries the filters and the query let through, in catalog order. The query matches
    /// anywhere in a title, an alternate title, the composer, or who it was learned from.
    public static func filter(_ entries: [CatalogEntry], by filters: CatalogFilters, query: String = "")
        -> [CatalogEntry]
    {
        matching(narrowed(entries.map(SearchableEntry.init), by: filters), query: query).map(\.entry)
    }

    /// The entries the filters let through, in catalog order.
    static func narrowed(_ entries: [SearchableEntry], by filters: CatalogFilters) -> [SearchableEntry] {
        let facets = filters.facets.map { facet, value in
            (facet, noKey: facet == .key && value == CatalogFilters.noKey, value: FoldedText(value))
        }
        return entries.filter { searchable in
            let entry = searchable.entry
            if !filters.archived, entry.isArchived { return false }
            if let status = filters.status, entry.userTune.status != status { return false }
            if let missing = filters.missing, !missing.isMissing(in: entry) { return false }
            for (facet, noKey, value) in facets {
                let values = facet.values(of: entry).map { FoldedText($0 ?? "") }
                if noKey {
                    guard values.allSatisfy(\.isEmpty) else { return false }
                } else {
                    guard values.contains(where: { !$0.isEmpty && sameText(value, $0) }) else { return false }
                }
            }
            return true
        }
    }

    /// The entries the query matches anywhere in a title, an alternate title, the composer, or
    /// who it was learned from, in the order given.
    static func matching(_ entries: [SearchableEntry], query: String) -> [SearchableEntry] {
        let needle = FoldedText(query)
        guard !needle.isEmpty else { return entries }
        return entries.filter { entry in entry.fields.contains { containsText($0, needle) } }
    }

    /// Whether a value holds anything the fold keeps; whitespace or combining marks alone are blank.
    static func hasText(_ value: String?) -> Bool {
        !foldText(value ?? "").isEmpty
    }

    /// Whether a facet can filter by a value. A value the fold calls the same as ``CatalogFilters/any``,
    /// or as ``CatalogFilters/noKey`` for the key, is not one: the stored filter would read it as
    /// Any or No key.
    public static func isFilterValue(_ value: String, for facet: CatalogFacet) -> Bool {
        let key = foldText(value)
        return !key.isEmpty && key != CatalogFilters.any && !(facet == .key && key == CatalogFilters.noKey)
    }

    /// Each facet's distinct values across every entry, archived included, sorted. Spellings
    /// that differ only by case or accents fold into one option, as matching folds them, shown the
    /// way the stats breakdowns show it, so a tapped stats row names an option the sheet offers.
    /// The key leads with ``CatalogFilters/noKey`` while some tunes have a key and some do not;
    /// with no keys at all it would narrow nothing.
    public static func facetValues(_ entries: [CatalogEntry]) -> [CatalogFacet: [String]] {
        var values: [CatalogFacet: [String]] = [:]
        for facet in CatalogFacet.all {
            let held = entries.flatMap { facet.values(of: $0) }.filter { value in
                value.map { isFilterValue($0, for: facet) } ?? false
            }
            values[facet] = groupByFold(held) { $0 }.map(\.shown).sorted(by: precedes)
        }
        if let keys = values[.key], !keys.isEmpty, entries.contains(where: { !hasText($0.tune.key) }) {
            values[.key] = [CatalogFilters.noKey] + keys
        }
        return values
    }

    /// The attributes some entry holds, in sheet order: asking for a missing one is only useful
    /// then.
    public static func missingChoices(_ entries: [CatalogEntry]) -> [MissingAttribute] {
        MissingAttribute.all.filter { attribute in entries.contains { attribute.isHeld(in: $0) == true } }
    }

    /// The facets worth offering: those with values, minus tunings for instruments the musician
    /// does not play.
    public static func visibleFacets(_ values: [CatalogFacet: [String]], instruments: Set<String>) -> [CatalogFacet] {
        CatalogFacet.all.filter { facet in
            guard !(values[facet] ?? []).isEmpty else { return false }
            return facet.instrument.map(instruments.contains) ?? true
        }
    }

    /// A facet's choices: the values the catalog holds, plus a set value none of them folds to,
    /// so a stale filter never reads as Any. No key keeps its place at the front.
    public static func choices(_ values: [String], set: String?) -> [String] {
        guard let set, !values.contains(where: { sameText($0, set) }) else { return values }
        return set == CatalogFilters.noKey ? [set] + values : values + [set]
    }

    /// The choice a set value selects: the value the fold calls the same, else the set value
    /// itself, which ``choices(_:set:)`` keeps as its own choice.
    public static func selected(_ values: [String], set: String?) -> String? {
        guard let set else { return nil }
        return values.first { sameText($0, set) } ?? set
    }

    /// "84 tunes", or "11 of 84 tunes" while narrowed: the one wording for a catalog count.
    public static func countLabel(visible: Int, total: Int) -> String {
        if visible != total { return "\(visible) of \(total) tunes" }
        return tunes(total)
    }

    /// "1 tune" or "3 tunes": a number of tunes in running text, such as a message or a row.
    public static func tunes(_ count: Int) -> String {
        ListLabels.tunes(count)
    }

    /// "1 Tune" or "3 Tunes": a number of tunes inside a control label.
    public static func tunesTitleCase(_ count: Int) -> String {
        ListLabels.tunesTitleCase(count)
    }
}

extension CatalogFilters {
    /// The kinds of filter set or changed since `before`, each once, in the order
    /// ``CatalogFilterKind`` lists them. A filter cleared is not one applied.
    func appliedKinds(since before: CatalogFilters) -> [CatalogFilterKind] {
        var kinds: Set<CatalogFilterKind> = []
        if let status, status != before.status { kinds.insert(.status) }
        for (facet, value) in facets where before.facets[facet] != value { kinds.insert(facet.filterKind) }
        if archived && !before.archived { kinds.insert(.archived) }
        if let missing, missing != before.missing { kinds.insert(.missing) }
        return CatalogFilterKind.allCases.filter(kinds.contains)
    }
}

extension CatalogFacet {
    /// The facet's kind, one for every instrument's tuning.
    var filterKind: CatalogFilterKind {
        switch self {
        case .key: .key
        case .tuneType: .tuneType
        case .mode: .mode
        case .tuning: .tuning
        case .genre: .genre
        case .timeSignature: .timeSignature
        case .composer: .composer
        case .learnedFrom: .learnedFrom
        }
    }
}
