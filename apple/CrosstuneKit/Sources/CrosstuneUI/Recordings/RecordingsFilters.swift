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

/// The recording fields the Recordings list filters by, in the sheet's order.
public enum RecordingsFilterField: String, CaseIterable, Hashable, Sendable, CodingKey {
    case source, players, key

    /// The filter's label in the sheet and on its capsule.
    public var label: String {
        switch self {
        case .source: RecordingPageCopy.source
        case .players: RecordingPageCopy.players
        case .key: TuneFieldLabels.key
        }
    }

    /// How a screen reader speaks one of the field's values: a key's flat or sharp in words.
    func spoken(_ value: String) -> String {
        self == .key ? KeyModeText.spokenKey(value) : value
    }

    /// The values a recording holds for the field. Blank text holds none.
    func values(of recording: Recording) -> [String] {
        let values =
            switch self {
            case .source: [recording.sourceName].compactMap(\.self)
            case .players: recording.playerNames
            case .key: [recording.key].compactMap(\.self)
            }
        return values.filter { !foldText($0).isEmpty }
    }
}

/// The Recordings list's filters, kept on this device under `MetaKey.recordingsFilters`.
public struct RecordingsFilters: Hashable, Sendable, Codable {
    public var source: RecordingsFilterPick
    public var players: RecordingsFilterPick
    public var key: RecordingsFilterPick

    /// No filter set.
    public static let none = RecordingsFilters(source: .any, players: .any, key: .any)

    public init(source: RecordingsFilterPick, players: RecordingsFilterPick, key: RecordingsFilterPick) {
        self.source = source
        self.players = players
        self.key = key
    }

    /// Reads a missing or unreadable field as Any.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: RecordingsFilterField.self)
        func pick(_ field: RecordingsFilterField) -> RecordingsFilterPick {
            (try? container.decode(RecordingsFilterPick.self, forKey: field)) ?? .any
        }
        self.init(source: pick(.source), players: pick(.players), key: pick(.key))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: RecordingsFilterField.self)
        for field in RecordingsFilterField.allCases { try container.encode(self[field], forKey: field) }
    }

    public subscript(field: RecordingsFilterField) -> RecordingsFilterPick {
        get {
            switch field {
            case .source: source
            case .players: players
            case .key: key
            }
        }
        set {
            switch field {
            case .source: source = newValue
            case .players: players = newValue
            case .key: key = newValue
            }
        }
    }

    /// How many filters are set: the count on the Filters control and the gate on Reset.
    public var setCount: Int {
        RecordingsFilterField.allCases.filter { self[$0] != .any }.count
    }

    /// Whether the recording passes every set filter. A players filter keeps a recording that
    /// lists the name anywhere.
    public func matches(_ recording: Recording) -> Bool {
        matcher()(recording)
    }

    /// ``matches(_:)`` with each picked value folded once, for a pass over many recordings. A
    /// field left at Any is never read.
    func matcher() -> (Recording) -> Bool {
        let tests = RecordingsFilterField.allCases.filter { self[$0] != .any }.map { ($0, self[$0].matcher()) }
        return { recording in tests.allSatisfy { field, test in test(field.values(of: recording)) } }
    }

    /// Whether a recording with every filtered field empty passes, as a capture never saved does.
    var passesEmpty: Bool {
        RecordingsFilterField.allCases.allSatisfy { self[$0].matches([]) }
    }

    /// The set filters as capsules, in the sheet's order.
    var tokens: [RecordingsFilterToken] {
        RecordingsFilterField.allCases.compactMap { field in
            switch self[field] {
            case .any: nil
            case .notSet:
                RecordingsFilterToken(
                    field: field, label: "\(field.label): \(TuneFieldLabels.notSet)",
                    spokenLabel: "\(field.label): \(TuneFieldLabels.notSet)", author: .app)
            case .is(let value):
                RecordingsFilterToken(
                    field: field, label: "\(field.label): \(value)",
                    spokenLabel: "\(field.label): \(field.spoken(value))", author: field == .key ? .app : .person)
            }
        }
    }
}

/// A set filter's removable capsule.
struct RecordingsFilterToken: Hashable {
    let field: RecordingsFilterField
    /// The capsule text, which names the field: "Key: Bb", "Source: Not Set".
    let label: String
    /// The text a screen reader speaks: "Key: B flat".
    let spokenLabel: String
    /// A source or a player is the person's words, held to fewer lines at large text sizes.
    let author: ChipTextAuthor
}

/// The values each filter offers, from the recordings it narrows.
public struct RecordingFilterChoices: Hashable, Sendable {
    public var sources: [String]
    public var players: [String]
    /// In the key chooser's order, a key this build does not know last.
    public var keys: [String]

    public static let none = RecordingFilterChoices(sources: [], players: [], keys: [])

    public init(sources: [String], players: [String], keys: [String]) {
        self.sources = sources
        self.players = players
        self.keys = keys
    }

    /// One spelling per value the fold calls the same, the one most recordings hold. Sources and
    /// players A to Z, keys in the key chooser's order.
    public init(_ recordings: [Recording]) {
        func distinct(_ field: RecordingsFilterField) -> [String] {
            groupByFold(recordings.flatMap(field.values(of:))) { $0 }.map(\.shown)
        }
        let keyRank = { (key: String) in Vocabulary.allKeys.firstIndex(of: key) ?? Vocabulary.allKeys.count }
        self.init(
            sources: distinct(.source).sorted(by: isAlphabeticallyBefore),
            players: distinct(.players).sorted(by: isAlphabeticallyBefore),
            keys: distinct(.key).sorted { a, b in
                keyRank(a) != keyRank(b) ? keyRank(a) < keyRank(b) : isAlphabeticallyBefore(a, b)
            })
    }

    public subscript(field: RecordingsFilterField) -> [String] {
        switch field {
        case .source: sources
        case .players: players
        case .key: keys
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
