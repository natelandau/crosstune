import CrosstuneDesign
import CrosstuneStore
import CrosstuneVocabulary
import Foundation

/// An attribute the tune page shows, named so an edit lands on the right one.
public enum AttributeID: Hashable, Sendable {
    case status
    case key
    /// One part's own mode, by the part's place among the tune's modes: 1 is the B part.
    case partMode(Int)
    /// One instrument's tuning name.
    case tuning(String)
    /// One instrument's capo fret.
    case capo(String)
    case tuneType
    case timeSignature
    case partStructure
    case isCrooked
    case genre
    case composer
    case alternateTitles
    case learnedFrom
    case learnedOn
}

extension AttributeID {
    init(_ kind: TuningRow.Kind) {
        switch kind {
        case .tuning(let instrument): self = .tuning(instrument)
        case .capo(let instrument): self = .capo(instrument)
        }
    }

    /// The field's label on the tune form: its row's label and its editor's title.
    func label(played: Set<String>) -> String {
        switch self {
        case .status: TuneFieldLabels.status
        case .key: TuneFieldLabels.key
        case .partMode(let part): TuneFieldLabels.partMode(part)
        case .tuning(let instrument): TuneFieldLabels.tuning(instrument, played: played)
        case .capo(let instrument): TuneFieldLabels.capo(instrument, played: played)
        case .tuneType: TuneFieldLabels.tuneType
        case .timeSignature: TuneFieldLabels.timeSignature
        case .partStructure: TuneFieldLabels.partStructure
        case .isCrooked: TuneFieldLabels.isCrooked
        case .genre: TuneFieldLabels.genre
        case .composer: TuneFieldLabels.composer
        case .alternateTitles: TuneFieldLabels.alternateTitles
        case .learnedFrom: TuneFieldLabels.learnedFrom
        case .learnedOn: TuneFieldLabels.learnedOn
        }
    }

    /// The write that adds the field at once, for a field with no editor, or nil for a field
    /// whose editor Add Detail… opens. Crooked is only ever on or off, so adding it turns it on.
    var addingWrite: AttributePatch? {
        if case .isCrooked = self { { $0.isCrooked = true } } else { nil }
    }
}

/// One attribute row.
public struct AttributeRow: Hashable, Sendable, Identifiable {
    public let id: AttributeID
    public let label: String
    /// Nil when the tune holds no value, so the row can offer to add one.
    public let text: String?
    /// The names of a list of names, such as Composer, which the row shows as capsules. Nil for
    /// any other attribute.
    public var names: [String]? = nil
    /// The value as a screen reader should say it, where it differs from `text`.
    public var spokenText: String? = nil
    /// A key, shown as its pill in place of `text`.
    public var keyPill: KeyModeText? = nil
}

extension AttributeRow {
    /// The row as an attribute row button draws it.
    var columnRow: AttributeColumnRow<AttributeID> {
        AttributeColumnRow(id: id, label: label, text: text, names: names, spokenText: spokenText, keyPill: keyPill)
    }
}

/// Every attribute of a tune in its usual order, for the parts of the tune page that show them.
public enum AttributeRows {
    public static func rows(_ detail: TuneDetail, locale: Locale = .current) -> [AttributeRow] {
        let tune = detail.tune
        let userTune = detail.userTune
        func row(_ id: AttributeID, _ text: String?) -> AttributeRow {
            AttributeRow(
                id: id, label: id.label(played: detail.instruments), text: text?.isEmpty == false ? text : nil)
        }
        func names(_ id: AttributeID, _ names: [String]) -> AttributeRow {
            AttributeRow(
                id: id, label: id.label(played: detail.instruments),
                text: names.isEmpty ? nil : names.joined(separator: ", "), names: names)
        }
        let tunings = detail.tuningInstruments.flatMap { instrument in
            TuningDetailRows.rows(tune.tunings, instrument: instrument, played: detail.instruments)
                .map { AttributeRow(id: AttributeID($0.kind), label: $0.label, text: $0.text) }
        }
        let keyText = KeyModeText.row(key: tune.key, modes: tune.modes)
        var keyRow = row(.key, keyText?.text)
        keyRow.spokenText = keyText?.spoken
        keyRow.keyPill = keyText?.pill
        let partModes = partModeRows(tune.modes).map {
            row(.partMode($0.part), $0.mode)
        }
        // The order Details and Add Detail… show, as on the web client.
        return [
            row(.status, StatusStyle.label(userTune.status)),
            row(.tuneType, tune.tuneType),
            row(.partStructure, tune.partStructure),
            row(.isCrooked, tune.isCrooked ? TuneFieldLabels.isCrooked : nil),
            keyRow,
            row(.alternateTitles, detail.alternateTitles),
        ] + tunings + [row(.timeSignature, tune.timeSignature)] + partModes + [
            row(.genre, tune.genre),
            names(.composer, tune.composerNames),
            names(.learnedFrom, userTune.learnedFromNames),
            row(
                .learnedOn,
                userTune.learnedOn.flatMap { $0.isEmpty ? nil : TuneDetail.learnedOn($0, locale: locale) }),
        ]
    }

    /// A row for each part after the first that holds a mode, then an empty one for the next part
    /// while the tune has its own mode and room for another. A part's mode sits after the modes of
    /// the parts before it, so only the next part can be added. A mode this build does not know is
    /// left out first, as the editor's form leaves it out, so each row's part is the one its
    /// editor changes.
    private static func partModeRows(_ stored: [String]) -> [(part: Int, mode: String?)] {
        let modes = stored.filter(Vocabulary.modes.contains)
        guard !modes.isEmpty else { return [] }
        let set = modes.indices.dropFirst().map { (part: $0, mode: Optional(modes[$0])) }
        // Stored modes this build does not know take part places too.
        let next = stored.count < Vocabulary.Limits.Tune.modes ? [(part: modes.count, mode: String?.none)] : []
        return set + next
    }
}
