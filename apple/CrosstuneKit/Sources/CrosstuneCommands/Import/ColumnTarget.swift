import CrosstuneVocabulary

/// The value of a tune that a column of a table gives.
public enum ColumnTarget: Hashable, Sendable {
    case title
    case alternateTitles
    case status
    case key
    case modes
    case tuning(instrument: String)
    /// Tunings and capos that name their instruments.
    case tunings
    case genre
    case tuneType
    case timeSignature
    case partStructure
    case composerNames
    case learnedFromNames
    case learnedOn
    case notes
    case links
    case dontImport
    /// A tuning column whose instrument the person must choose.
    case chooseInstrument

    /// The name that a person sees, which also starts each note about a value that was not imported.
    public var label: String {
        switch self {
        case .title: "Title"
        case .alternateTitles: "Also Known As"
        case .status: "Status"
        case .key: "Key"
        case .modes: "Mode"
        case .tuning(let instrument): "\(Vocabulary.instrumentLabels[instrument] ?? instrument) Tuning"
        case .tunings: "Tunings"
        case .genre: "Genre"
        case .tuneType: "Type"
        case .timeSignature: "Time Signature"
        case .partStructure: "Parts"
        case .composerNames: "Composer"
        case .learnedFromNames: "Learned From"
        case .learnedOn: "Learned On"
        case .notes: "Notes"
        case .links: "Link"
        case .dontImport: "Don't Import"
        case .chooseInstrument: "Choose"
        }
    }

    /// Whether the column gives a value to the tunes.
    var isImported: Bool { self != .dontImport && self != .chooseInstrument }

    /// Whether several columns can have it.
    var canRepeat: Bool { self == .links || self == .tunings || !isImported }
}
