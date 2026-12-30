import CrosstuneCommands
import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// A field the bulk edit sheet sets across many tunes. A field whose value belongs to one tune
/// alone, such as a title or notes, is never here.
public enum EditField: Hashable, Sendable {
    case status
    case key
    case mode
    case tuning(String)
    case genre
    case tuneType
    case timeSignature
    case partStructure
    case composer
    case isCrooked
    case learnedFrom
    case learnedOn

    /// How a field is set: picked from a list, picked as a day, yes or no, or as a list of names.
    public enum Kind: Sendable {
        case choice
        case date
        case yesNo
        case names
    }

    /// Every field, in the order the sheet reads.
    public static let all: [EditField] =
        [.status, .key, .mode] + Vocabulary.instruments.map(EditField.tuning)
        + [.genre, .tuneType, .timeSignature, .partStructure, .composer, .isCrooked, .learnedFrom, .learnedOn]

    /// The field's name, as the tune form calls it.
    public func label(played: Set<String>) -> String {
        switch self {
        case .status: TuneFieldLabels.status
        case .key: TuneFieldLabels.key
        case .mode: TuneFieldLabels.partMode(0)
        case .tuning(let instrument): TuneFieldLabels.tuning(instrument, played: played)
        case .genre: TuneFieldLabels.genre
        case .tuneType: TuneFieldLabels.tuneType
        case .timeSignature: TuneFieldLabels.timeSignature
        case .partStructure: TuneFieldLabels.partStructure
        case .composer: TuneFieldLabels.composer
        case .isCrooked: TuneFieldLabels.isCrooked
        case .learnedFrom: TuneFieldLabels.learnedFrom
        case .learnedOn: TuneFieldLabels.learnedOn
        }
    }

    public var kind: Kind {
        switch self {
        case .isCrooked: .yesNo
        case .learnedOn: .date
        case .composer, .learnedFrom: .names
        default: .choice
        }
    }

    /// The instrument whose tuning this field sets, or nil for a column.
    public var instrument: String? {
        if case .tuning(let instrument) = self { return instrument }
        return nil
    }
}

/// One field's value on one tune: text for a text, choice, or date field, a flag for yes or no.
public enum EditValue: Hashable, Sendable {
    case text(String)
    case flag(Bool)
}

/// What the selected tunes hold in one field that holds one value. A list of names has no
/// summary: its row edits the names every tune shares, from ``BatchEdit/commonNames(_:)``, and
/// ``BulkEditForm/isMixed(_:)`` says when they differ.
public enum EditSummary: Hashable, Sendable {
    /// Every tune holds this value.
    case shared(EditValue)
    /// The tunes disagree.
    case mixed
    /// No tune holds a value.
    case empty
}

/// A field the musician has touched: a value to write, or clear to empty it on every tune.
public enum TouchedValue: Hashable, Sendable {
    case text(String)
    case flag(Bool)
    case clear
}

/// The bulk edit sheet's rules: what the selected tunes share, which fields it offers, when a
/// touch changes nothing, and the one write a save makes.
public enum BatchEdit {
    /// The value `entry` holds in `field`, or nil, also for a list of names. A value from a newer
    /// server that this build does not know reads as none, rather than being trusted as one of
    /// the known choices.
    static func value(_ entry: CatalogEntry, _ field: EditField) -> EditValue? {
        let tune = entry.tune
        let userTune = entry.userTune
        switch field {
        case .status:
            return Vocabulary.statusLabels[userTune.status] == nil ? nil : .text(userTune.status)
        case .key: return tune.key.map(EditValue.text)
        case .mode:
            let modes = tune.modes.filter(Vocabulary.modes.contains)
            return modes.isEmpty ? nil : .text(modes.joined(separator: ", "))
        case .tuning(let instrument):
            return tuningEntry(tune.tunings, instrument: instrument).tuning.map(EditValue.text)
        case .genre: return tune.genre.map(EditValue.text)
        case .tuneType: return tune.tuneType.map(EditValue.text)
        case .timeSignature:
            guard let signature = tune.timeSignature, Vocabulary.timeSignatures.contains(signature) else { return nil }
            return .text(signature)
        case .partStructure: return tune.partStructure.map(EditValue.text)
        case .composer, .learnedFrom: return nil
        case .isCrooked: return .flag(tune.isCrooked)
        case .learnedOn: return userTune.learnedOn.map(EditValue.text)
        }
    }

    /// What the tunes share in every field that holds one value.
    public static func summarize(_ entries: [CatalogEntry]) -> [EditField: EditSummary] {
        var summaries: [EditField: EditSummary] = [:]
        for field in EditField.all where field.kind != .names {
            let values = entries.map { value($0, field) }
            let first = values.first ?? nil
            if !values.allSatisfy({ $0 == first }) {
                summaries[field] = .mixed
            } else {
                summaries[field] = first.map(EditSummary.shared) ?? .empty
            }
        }
        return summaries
    }

    /// The names `entry` holds in a list of names, or nil for any other field.
    static func names(_ entry: CatalogEntry, _ field: EditField) -> [String]? {
        switch field {
        case .composer: entry.tune.composerNames
        case .learnedFrom: entry.userTune.learnedFromNames
        default: nil
        }
    }

    /// The names every list holds, compared as names, in the first list's order and spelling. Call
    /// it for the names a batch edit can remove from every selected tune.
    public static func commonNames(_ lists: [[String]]) -> [String] {
        guard let first = lists.first else { return [] }
        return first.filter { name in lists.dropFirst().allSatisfy { holds($0, name) } }
    }

    /// The names `edited` adds to and removes from `shared`, or nil when it adds and removes none,
    /// so an edit that ends where it began writes nothing. Compared by exact spelling, so a name
    /// respelled in another case is removed and added again rather than lost.
    static func nameChange(from shared: [String], to edited: [String]) -> NameListChange? {
        let change = NameListChange(
            add: edited.filter { !shared.contains($0) }, remove: shared.filter { !edited.contains($0) })
        return change.add.isEmpty && change.remove.isEmpty ? nil : change
    }

    private static func holds(_ names: [String], _ name: String) -> Bool {
        names.contains { sameText($0, name) }
    }

    /// Every field, less a tuning for an instrument the musician does not play and no selected
    /// tune has a tuning for. A capo alone does not count.
    public static func visibleFields(_ entries: [CatalogEntry], instruments: Set<String>) -> [EditField] {
        EditField.all.filter { field in
            guard let instrument = field.instrument else { return true }
            return instruments.contains(instrument)
                || entries.contains { tuningEntry($0.tune.tunings, instrument: instrument).tuning != nil }
        }
    }

    /// True when saving `value` would leave every tune as it is. Compares the raw text, not the
    /// trimmed text a save writes, so a space typed mid-word does not snap the row back to
    /// untouched.
    public static func isUnchanged(_ summary: EditSummary, _ value: TouchedValue) -> Bool {
        switch value {
        case .clear, .text(""): summary == .empty
        case .text(let text): summary == .shared(.text(text))
        case .flag(let flag): summary == .shared(.flag(flag))
        }
    }

    /// The write for the touched fields and the edited lists of names. A value outside its field's
    /// vocabulary is skipped, so it never reaches the outbox, and status is never cleared. A list
    /// of names writes only the names its edit added and removed, so a name only some tunes hold
    /// stays as it is.
    public static func patch(
        _ touched: [EditField: TouchedValue], names: [EditField: NameListChange] = [:]
    ) -> BulkPatch {
        var patch = BulkPatch()
        patch.tune.composerNames = names[.composer]
        patch.userTune.learnedFromNames = names[.learnedFrom]
        for field in EditField.all {
            guard let raw = touched[field] else { continue }
            let text: String?
            let flag: Bool?
            switch raw {
            case .text(let value):
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                text = trimmed.isEmpty ? nil : trimmed
                flag = nil
            case .flag(let value):
                text = nil
                flag = value
            case .clear:
                text = nil
                flag = nil
            }
            switch field {
            case .status:
                if let text, Vocabulary.statuses.contains(text) { patch.userTune.status = .value(text) }
            case .learnedOn: patch.userTune.learnedOn = .value(text)
            case .mode:
                if let text {
                    if Vocabulary.modes.contains(text) { patch.tune.modes = .value([text]) }
                } else {
                    patch.tune.modes = .value([])
                }
            case .timeSignature:
                if text.map(Vocabulary.timeSignatures.contains) ?? true { patch.tune.timeSignature = .value(text) }
            case .isCrooked:
                if let flag { patch.tune.isCrooked = .value(flag) }
            case .key: patch.tune.key = .value(text)
            case .genre: patch.tune.genre = .value(text)
            case .tuneType: patch.tune.tuneType = .value(text)
            case .partStructure: patch.tune.partStructure = .value(text)
            case .composer, .learnedFrom: continue  // Written from `names`.
            case .tuning(let instrument): patch.tunings[instrument] = .value(text)
            }
        }
        return patch
    }
}

/// The bulk edit sheet's state: what the selected tunes share and what the musician has
/// touched. Only a touched field is written.
public struct BulkEditForm: Equatable, Sendable {
    public static let mixed = "Mixed"
    /// A choice row's empty choice, which empties the field on every tune.
    public static let clear = "Clear"
    /// A yes or no row's empty choice, which leaves every tune as it is.
    public static let keep = "Keep"
    public static let yes = "Yes"
    public static let no = "No"
    public static let footnote = "Only fields you change are saved."

    public let summaries: [EditField: EditSummary]
    /// The names every selected tune holds, per list of names, as the sheet opened on them. An
    /// edit compares against these, never against names read later, so a name that became
    /// common elsewhere while the sheet was open is not removed.
    public private(set) var commonNames: [EditField: [String]]
    /// Each selected tune's names, per list of names, as the sheet opened on them.
    private var tuneNames: [EditField: [[String]]]
    /// The fields offered, in order.
    public let fields: [EditField]
    /// The instruments the musician plays, which decide how a tuning field names its instrument.
    public let instruments: Set<String>
    public private(set) var touched: [EditField: TouchedValue] = [:]
    /// Each list of names as edited, held only while it differs from the common names.
    public private(set) var editedNames: [EditField: [String]] = [:]

    public init(entries: [CatalogEntry], instruments: Set<String>) {
        summaries = BatchEdit.summarize(entries)
        tuneNames = Dictionary(
            uniqueKeysWithValues: EditField.all.filter { $0.kind == .names }.map { field in
                (field, entries.compactMap { BatchEdit.names($0, field) })
            })
        commonNames = tuneNames.mapValues(BatchEdit.commonNames)
        self.instruments = instruments
        fields = BatchEdit.visibleFields(entries, instruments: instruments)
    }

    public func summary(_ field: EditField) -> EditSummary {
        summaries[field] ?? .empty
    }

    /// Sets a field, or leaves it untouched when `value` is nil or would change no tune.
    public mutating func touch(_ field: EditField, _ value: TouchedValue?) {
        if let value, !BatchEdit.isUnchanged(summary(field), value) {
            touched[field] = value
        } else {
            touched[field] = nil
        }
    }

    /// A list of names' row: the names as edited, else the names every tune shares.
    public func names(_ field: EditField) -> [String] {
        editedNames[field] ?? commonNames[field] ?? []
    }

    /// Sets a list of names, or leaves it untouched when the names add and remove none.
    public mutating func setNames(_ names: [String], for field: EditField) {
        let changes = BatchEdit.nameChange(from: commonNames[field] ?? [], to: names) != nil
        editedNames[field] = changes ? names : nil
    }

    /// A list of names' row as a binding target, for `$form[names: field]`.
    subscript(names field: EditField) -> [String] {
        get { names(field) }
        set { setNames(newValue, for: field) }
    }

    /// Adds the name still typed in `editor` to the field's names. Call it as the sheet saves, so
    /// a name typed but never added is not lost.
    @MainActor
    mutating func commitPending(_ editor: NameListEditorModel, for field: EditField) {
        var edited = names(field)
        editor.commitPending(names: &edited)
        setNames(edited, for: field)
    }

    /// Takes a Change Everywhere made in either list of names into both lists and the names they
    /// compare against, since the tunes already hold the new spelling. An unsaved edit of the
    /// other list keeps the rename on save, and a list changed only by the rename is untouched.
    mutating func renamedEverywhere(_ rename: NameRename) {
        tuneNames = tuneNames.mapValues { $0.map(rename.applied) }
        commonNames = commonNames.mapValues(rename.applied)
        for (field, names) in editedNames { setNames(rename.applied(to: names), for: field) }
    }

    /// How many more names `names`, a list of names as edited, can take before the fullest
    /// selected tune's list holds the most a list can, so no tune drops a name a save adds.
    func room(_ field: EditField, editing names: [String]) -> Int {
        let change = BatchEdit.nameChange(from: commonNames[field] ?? [], to: names)
        let fullest =
            (tuneNames[field] ?? []).map { list in
                (change.map { Names.applying($0, to: list) } ?? list).count
            }.max() ?? names.count
        return NameListEditorModel.maxNames - fullest
    }

    /// Whether a dismissal would lose work: an edit, or a name typed in one of `editors` that a
    /// save would add.
    @MainActor
    func holdsWork(_ editors: BulkNameEditors) -> Bool {
        isEdited
            || EditField.all.contains { field in
                editors.editor(field)?.addsPendingName(to: names(field)) ?? false
            }
    }

    /// Whether anything would be written, which is what makes Save live.
    public var isEdited: Bool { !touched.isEmpty || !editedNames.isEmpty }

    /// The save's write.
    public var patch: BulkPatch {
        var changes: [EditField: NameListChange] = [:]
        for (field, names) in editedNames {
            changes[field] = BatchEdit.nameChange(from: commonNames[field] ?? [], to: names)
        }
        return BatchEdit.patch(touched, names: changes)
    }

    /// The row's value: the touched one, else the one every tune shares, else nil.
    public func value(_ field: EditField) -> EditValue? {
        switch touched[field] {
        case .text(let text): return text.isEmpty ? nil : .text(text)
        case .flag(let flag): return .flag(flag)
        case .clear: return nil
        case nil:
            if case .shared(let value) = summary(field) { return value }
            return nil
        }
    }

    /// The row's value as text, empty when it has none.
    public func text(_ field: EditField) -> String {
        if case .text(let text) = value(field) { return text }
        return ""
    }

    /// Whether the row still represents tunes that disagree. A list of names is mixed while the row
    /// shows no name and the edit leaves one on some tune.
    public func isMixed(_ field: EditField) -> Bool {
        guard field.kind == .names else { return touched[field] == nil && summary(field) == .mixed }
        guard names(field).isEmpty else { return false }
        let removed = NameListChange(remove: commonNames[field] ?? [])
        return (tuneNames[field] ?? []).contains { !Names.applying(removed, to: $0).isEmpty }
    }

    /// What the row says when it holds no value: Mixed for tunes that disagree, else Not set.
    public func placeholder(_ field: EditField) -> String {
        isMixed(field) ? Self.mixed : TuneFieldLabels.notSet
    }

    /// What the row shows: its value, Not set, or Mixed.
    public func shown(_ field: EditField) -> String {
        switch value(field) {
        case .text(let text): field == .status ? StatusStyle.label(text) : text
        case .flag(let flag): flag ? Self.yes : Self.no
        case nil: placeholder(field)
        }
    }
}
