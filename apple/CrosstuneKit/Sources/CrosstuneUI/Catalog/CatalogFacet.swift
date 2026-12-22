import CrosstuneCommands
import CrosstuneStore
import CrosstuneVocabulary

/// Something the catalog filters on besides status and the archived setting: a tune's key,
/// type, mode, one instrument's tuning, genre, time signature, composer, or who the musician
/// learned it from.
public enum CatalogFacet: Hashable, Sendable {
    case key
    case tuneType
    case mode
    /// One instrument's tuning, so each instrument's tunings filter on their own.
    case tuning(String)
    case genre
    case timeSignature
    case composer
    /// Read from the musician's own row, not the tune.
    case learnedFrom

    /// Every facet in the order the filter sheet lists them.
    nonisolated public static let all: [CatalogFacet] =
        [.key, .tuneType, .mode] + Vocabulary.instruments.map(CatalogFacet.tuning)
        + [.genre, .timeSignature, .composer, .learnedFrom]

    /// The facets with their own control in the catalog's filter row, which never show as
    /// removable tokens. The filter sheet holds every facet.
    nonisolated public static let onScreen: [CatalogFacet] = [.key]

    /// Whether a set filter on this facet shows as a removable token.
    public var isToken: Bool { !Self.onScreen.contains(self) }

    /// The key the facet is stored under in the catalog filters, the web client's own.
    public var storageKey: String {
        switch self {
        case .key: "key"
        case .tuneType: "tune_type"
        case .mode: "mode"
        case .tuning(let instrument): "tuning:\(instrument)"
        case .genre: "genre"
        case .timeSignature: "time_signature"
        case .composer: "composer"
        case .learnedFrom: "learned_from"
        }
    }

    public func label(played: Set<String>) -> String {
        switch self {
        case .key: "Key"
        case .tuneType: "Type"
        case .mode: "Mode"
        case .tuning(let instrument): "\(Vocabulary.instrumentName(instrument, played: played)) Tuning"
        case .genre: "Genre"
        case .timeSignature: TuneFieldLabels.timeSignature
        case .composer: TuneFieldLabels.composer
        case .learnedFrom: TuneFieldLabels.learnedFrom
        }
    }

    /// The instrument a tuning facet belongs to.
    public var instrument: String? {
        if case .tuning(let instrument) = self { return instrument }
        return nil
    }

    /// Every value a tune holds for this facet: one mode per part, one instrument's tuning from
    /// the map, each composer, each name the user learned it from, or a column's one value.
    public func values(of entry: CatalogEntry) -> [String?] {
        let tune = entry.tune
        return switch self {
        case .key: [tune.key]
        case .tuneType: [tune.tuneType]
        case .mode: tune.modes
        case .tuning(let instrument): [tuningEntry(tune.tunings, instrument: instrument).tuning]
        case .genre: [tune.genre]
        case .timeSignature: [tune.timeSignature]
        case .composer: tune.composerNames
        case .learnedFrom: entry.userTune.learnedFromNames
        }
    }

    /// How one of this facet's values reads as a choice. No key reads in words, as the key
    /// chooser names its question mark.
    public func valueLabel(_ value: String) -> String {
        self == .key && value == CatalogFilters.noKey ? KeyChooser.unknownKey : value
    }

    /// A time signature capsule's name for its field, shorter than the field's own label.
    nonisolated public static let timeSignatureCapsule = "Time"

    /// How a set filter on this facet reads on its capsule. A tuning names its instrument, since
    /// two instruments can share a tuning's name; a composer or learned from names its field,
    /// since one person can be both; and a time signature names its field, since a value such as
    /// "other" says nothing alone.
    public func capsuleLabel(_ value: String, played: Set<String>) -> String {
        switch self {
        case .tuning(let instrument): "\(Vocabulary.instrumentName(instrument, played: played)): \(value)"
        case .composer, .learnedFrom: "\(label(played: played)): \(value)"
        case .timeSignature: "\(Self.timeSignatureCapsule): \(value)"
        default: valueLabel(value)
        }
    }
}
