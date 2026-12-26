import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// One field's filter: every recording, those with the field empty, or those holding a value.
public enum RecordingsFilterPick: Hashable, Sendable {
    case any
    case notSet
    case `is`(String)

    /// Whether a recording holding `values` passes. A value matches when the name rule calls it
    /// the same, so case and accents never split a filter.
    func matches(_ values: [String]) -> Bool {
        matcher()(values)
    }

    /// ``matches(_:)`` with the picked value folded once, for a pass over many recordings.
    func matcher() -> ([String]) -> Bool {
        switch self {
        case .any: return { _ in true }
        case .notSet: return { $0.isEmpty }
        case .is(let picked):
            let key = FoldedText(picked)
            return { values in values.contains { sameText(FoldedText($0), key) } }
        }
    }
}

// Stored in the web client's shape: `{"kind": "any" | "not_set" | "is", "value": "…"}`.
extension RecordingsFilterPick: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, value
    }

    /// Reads anything unreadable as Any, so a damaged setting never hides recordings.
    public init(from decoder: any Decoder) throws {
        let container = try? decoder.container(keyedBy: CodingKeys.self)
        let kind = try? container?.decode(String.self, forKey: .kind)
        let value = try? container?.decode(String.self, forKey: .value)
        switch kind {
        case "not_set": self = .notSet
        case "is" where !foldText(value ?? "").isEmpty: self = .is(value ?? "")
        default: self = .any
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .any: try container.encode("any", forKey: .kind)
        case .notSet: try container.encode("not_set", forKey: .kind)
        case .is(let value):
            try container.encode("is", forKey: .kind)
            try container.encode(value, forKey: .value)
        }
    }
}

/// The recording fields the Recordings list filters by.
public enum RecordingsFilterField: Hashable, Sendable {
    case source, players, key, location
    /// One instrument's tuning, so each instrument's tunings filter on their own.
    case tuning(String)

    /// The fields a musician who plays `instruments` filters by, in the sheet's order.
    public static func visible(instruments: Set<String>) -> [RecordingsFilterField] {
        [.source, .players, .key, .location] + Vocabulary.instruments.filter(instruments.contains).map(tuning)
    }

    /// The filter's label in the sheet.
    public func label(played: Set<String>) -> String {
        switch self {
        case .source: RecordingPageCopy.source
        case .players: RecordingPageCopy.players
        case .key: TuneFieldLabels.key
        case .location: RecordingPageCopy.location
        case .tuning(let instrument): TuneFieldLabels.tuning(instrument, played: played)
        }
    }

    /// How a set filter on this field reads on its capsule. A tuning reads as on the tune list's
    /// capsules, so the two lists name one alike.
    func capsuleLabel(_ value: String, played: Set<String>) -> String {
        if case .tuning(let instrument) = self {
            return CatalogFacet.tuning(instrument).capsuleLabel(value, played: played)
        }
        return "\(label(played: played)): \(value)"
    }

    /// How a screen reader speaks one of the field's values: a key's flat or sharp in words.
    func spoken(_ value: String) -> String {
        self == .key ? KeyModeText.spokenKey(value) : value
    }

    /// Who worded the field's values. A tuning counts as the app's, as on the tune list's
    /// capsules.
    var author: ChipTextAuthor {
        switch self {
        case .source, .players, .location: .person
        case .key, .tuning: .app
        }
    }

    /// Make the test of whether `pick` lets a recording through, by this field's values. Location's
    /// Not Set asks for coordinates, not a name: a recording with a point and no name is on a map.
    func matcher(_ pick: RecordingsFilterPick) -> (RecordingView) -> Bool {
        if self == .location, pick == .notSet { return { $0.recording.placeLat == nil } }
        let test = pick.matcher()
        return { view in test(values(of: view)) }
    }

    /// The values a recording holds for the field, a location by the name the app shows. Blank
    /// text holds none.
    func values(of view: RecordingView) -> [String] {
        let recording = view.recording
        let values =
            switch self {
            case .source: [recording.sourceName].compactMap(\.self)
            case .players: recording.playerNames
            case .key: [recording.key].compactMap(\.self)
            case .location: [view.shownPlace].compactMap(\.self)
            case .tuning(let instrument):
                [tuningEntry(recording.tunings, instrument: instrument).tuning].compactMap(\.self)
            }
        return values.filter { !foldText($0).isEmpty }
    }
}

/// The Recordings list's filters, kept on this device under `MetaKey.recordingsFilters`.
public struct RecordingsFilters: Hashable, Sendable, Codable {
    public var source: RecordingsFilterPick
    public var players: RecordingsFilterPick
    public var key: RecordingsFilterPick
    public var location: RecordingsFilterPick
    /// Each set tuning filter by instrument. An instrument missing here is at Any.
    private var tunings: [String: RecordingsFilterPick]

    /// No filter set.
    public static let none = RecordingsFilters(source: .any, players: .any, key: .any)

    /// Every field a filter can be set on, whatever the musician plays.
    private static let allFields = RecordingsFilterField.visible(instruments: Set(Vocabulary.instruments))

    public init(
        source: RecordingsFilterPick, players: RecordingsFilterPick, key: RecordingsFilterPick,
        location: RecordingsFilterPick = .any, tunings: [String: RecordingsFilterPick] = [:]
    ) {
        self.source = source
        self.players = players
        self.key = key
        self.location = location
        self.tunings = tunings.filter { $0.value != .any }
    }

    /// Reads a missing or unreadable field as Any.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: StorageKey.self)
        func pick(_ field: RecordingsFilterField) -> RecordingsFilterPick {
            (try? container.decode(RecordingsFilterPick.self, forKey: StorageKey(field))) ?? .any
        }
        self = .none
        for field in Self.allFields { self[field] = pick(field) }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: StorageKey.self)
        for field in Self.allFields { try container.encode(self[field], forKey: StorageKey(field)) }
    }

    /// The name each field is stored under.
    private struct StorageKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }

        init(_ field: RecordingsFilterField) {
            stringValue =
                switch field {
                case .source: "source"
                case .players: "players"
                case .key: "key"
                case .location: "location"
                case .tuning(let instrument): "tuning:\(instrument)"
                }
        }

        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public subscript(field: RecordingsFilterField) -> RecordingsFilterPick {
        get {
            switch field {
            case .source: source
            case .players: players
            case .key: key
            case .location: location
            case .tuning(let instrument): tunings[instrument] ?? .any
            }
        }
        set {
            switch field {
            case .source: source = newValue
            case .players: players = newValue
            case .key: key = newValue
            case .location: location = newValue
            case .tuning(let instrument): tunings[instrument] = newValue == .any ? nil : newValue
            }
        }
    }

    /// Sets every tuning filter for an instrument not in `instruments` back to Any. A filter the
    /// musician cannot see must not narrow the list, and every write forgets it, so turning an
    /// instrument back on later does not bring a stale filter back with it.
    func clearingHidden(instruments: Set<String>) -> RecordingsFilters {
        var filters = self
        filters.tunings = tunings.filter { instruments.contains($0.key) }
        return filters
    }

    /// The set fields, in the sheet's order.
    private var setFields: [RecordingsFilterField] {
        Self.allFields.filter { self[$0] != .any }
    }

    /// How many filters are set: the count on the Filters control and the gate on Reset.
    public var setCount: Int { setFields.count }

    /// Whether the recording passes every set filter. A players filter keeps a recording that
    /// lists the name anywhere.
    public func matches(_ view: RecordingView) -> Bool {
        matcher()(view)
    }

    /// ``matches(_:)`` with each picked value folded once, for a pass over many recordings. A
    /// field left at Any is never read.
    func matcher() -> (RecordingView) -> Bool {
        let tests = setFields.map { $0.matcher(self[$0]) }
        return { view in tests.allSatisfy { $0(view) } }
    }

    /// Whether a recording with every filtered field empty passes, as a capture never saved does.
    var passesEmpty: Bool {
        setFields.allSatisfy { self[$0].matches([]) }
    }

    /// The set filters as capsules, in the sheet's order.
    func tokens(played: Set<String>) -> [RecordingsFilterToken] {
        setFields.compactMap { field in
            switch self[field] {
            case .any: nil
            case .notSet:
                RecordingsFilterToken(
                    field: field, label: field.capsuleLabel(TuneFieldLabels.notSet, played: played),
                    spokenLabel: field.capsuleLabel(TuneFieldLabels.notSet, played: played), author: .app)
            case .is(let value):
                RecordingsFilterToken(
                    field: field, label: field.capsuleLabel(value, played: played),
                    spokenLabel: field.capsuleLabel(field.spoken(value), played: played), author: field.author)
            }
        }
    }
}

/// A set filter's removable capsule.
struct RecordingsFilterToken: Hashable {
    let field: RecordingsFilterField
    /// The capsule text, which names the field or a tuning's instrument: "Key: Bb",
    /// "Violin: Not Set".
    let label: String
    /// The text a screen reader speaks: "Key: B flat".
    let spokenLabel: String
    /// A source, a player, or a location is the person's words, held to fewer lines at large text sizes.
    let author: ChipTextAuthor
}

/// The values each filter offers, from the recordings it narrows.
public struct RecordingFilterChoices: Hashable, Sendable {
    public var sources: [String]
    public var players: [String]
    /// In the key chooser's order, a key this build does not know last.
    public var keys: [String]
    /// Each location by the name the app shows.
    public var locations: [String]
    /// Each instrument's tunings, by instrument.
    public var tunings: [String: [String]]

    public static let none = RecordingFilterChoices(sources: [], players: [], keys: [], locations: [], tunings: [:])

    public init(
        sources: [String], players: [String], keys: [String], locations: [String], tunings: [String: [String]]
    ) {
        self.sources = sources
        self.players = players
        self.keys = keys
        self.locations = locations
        self.tunings = tunings
    }

    /// One spelling per value the fold calls the same, the one most recordings hold. Sources,
    /// players, locations, and tunings A to Z, keys in the key chooser's order.
    public init(_ views: [RecordingView]) {
        func distinct(_ field: RecordingsFilterField) -> [String] {
            groupByFold(views.flatMap(field.values(of:))) { $0 }.map(\.shown)
        }
        let keyRank = { (key: String) in Vocabulary.allKeys.firstIndex(of: key) ?? Vocabulary.allKeys.count }
        self.init(
            sources: distinct(.source).sorted(by: isAlphabeticallyBefore),
            players: distinct(.players).sorted(by: isAlphabeticallyBefore),
            keys: distinct(.key).sorted { a, b in
                keyRank(a) != keyRank(b) ? keyRank(a) < keyRank(b) : isAlphabeticallyBefore(a, b)
            },
            locations: distinct(.location).sorted(by: isAlphabeticallyBefore),
            tunings: Dictionary(
                uniqueKeysWithValues: Vocabulary.instruments.map {
                    ($0, distinct(.tuning($0)).sorted(by: isAlphabeticallyBefore))
                }))
    }

    public subscript(field: RecordingsFilterField) -> [String] {
        switch field {
        case .source: sources
        case .players: players
        case .key: keys
        case .location: locations
        case .tuning(let instrument): tunings[instrument] ?? []
        }
    }

    /// A filter's choices, Any, the values, then Not Set, and the choice `pick` selects. A picked
    /// value no recording holds any more keeps a choice of its own, so the pick never reads as Any
    /// while the list stays narrowed.
    public func options(
        for field: RecordingsFilterField, picked pick: RecordingsFilterPick
    ) -> (options: [RecordingsFilterPick], selected: RecordingsFilterPick) {
        var values = self[field]
        var selected = pick
        if case .is(let picked) = pick, let match = CatalogSearch.selected(values, set: picked) {
            // Not `CatalogSearch.choices`, which moves a stale "none" to the front for No Key.
            if !values.contains(match) { values.append(match) }
            selected = .is(match)
        }
        return ([.any] + values.map(RecordingsFilterPick.is) + [.notSet], selected)
    }

    /// How a screen reader speaks a choice of `field`.
    public static func spokenLabel(_ pick: RecordingsFilterPick, field: RecordingsFilterField) -> String {
        if case .is(let value) = pick { return field.spoken(value) }
        return label(pick)
    }

    /// How a choice reads in the sheet.
    public static func label(_ pick: RecordingsFilterPick) -> String {
        switch pick {
        case .any: CatalogFilterSheet.any
        case .notSet: TuneFieldLabels.notSet
        case .is(let value): value
        }
    }
}
